using Sockets
import HTTP
include("scenarios/socks_fixture.jl")

const FULL_SPECS = JSON3.read(read(joinpath(@__DIR__, "fullmatrix.json"), String), Vector{Dict{String,Any}})
const FULL_NAMES = Symbol.(getindex.(FULL_SPECS, "id"))
const FULL_FAMILIES = vcat(collect(SUBSTITUTION_FAMILIES), getindex.(FULL_SPECS, "family"))
const FULL_REQUIREMENTS = vcat(collect(SUBSTITUTION_REQUIREMENTS), getindex.(FULL_SPECS, "requirement"))
const FULL_PARAMETERS = vcat(collect(SUBSTITUTION_PARAMETERS), getindex.(FULL_SPECS, "parameter"))
const FULL_BASELINE = vcat(SUBSTITUTION_BASELINE, getindex.(FULL_SPECS, "before"))
const FULL_VALUES = vcat(SUBSTITUTION_VALUES, getindex.(FULL_SPECS, "after"))
const FULL_EXPECTED = [Int(row == column || (row == 12 && column == 1)) for row in eachindex(FULL_PARAMETERS), column in eachindex(FULL_PARAMETERS)]
const FULL_KEYS = string.("fullmatrix-", FULL_NAMES)

function fullmemory(scope; files=Dict(), baseurl="memory:///")
    filesystem = FileSystem(isolate(scope, Symbol("std:fs")); baseurl)
    mount(filesystem, "memory:", MemoryFileSystem(; files))
    filesystem
end

function fulllocal(scope, directory, name, generation)
    path = mkpath(joinpath(directory, "$name-$generation"))
    filesystem = FileSystem(isolate(scope, Symbol("std:fs")); baseurl=path)
    mount(filesystem, "file:", LocalFileSystem())
    filesystem
end

fullnetwork(scope) = isolate(isolate(scope, "std:http"), "std:server")

fullprobe(::Val{:text}, scope, generation, directory) = () -> Cordis.decodetext(UInt8[0x60 + generation, 0xff])

function fullprobe(::Val{:project}, scope, generation, directory)
    path = mkpath(joinpath(directory, "project-$generation"))
    child = mkpath(joinpath(path, "nested"))
    write(joinpath(path, "Project.toml"), "name = \"Probe$generation\"\n")
    () -> Any[Cordis.projectdata(path)["name"], Cordis.findproject(child) == realpath(path)]
end

function fullprobe(::Val{:filesystem}, scope, generation, directory)
    filesystem = fullmemory(scope; files=Dict("sample" => "fallback"))
    prefix = "memory:///branch$generation/"
    mount(filesystem, prefix, MemoryFileSystem(files=Dict("sample" => "branch$generation")))
    () -> read(filesystem, prefix * "sample", String)
end

function fullprobe(::Val{:local}, scope, generation, directory)
    filesystem = fulllocal(scope, directory, "local", generation)
    write(filesystem, "sample", "lo$(generation)cal"; mode=0o640)
    () -> Any[read(slice(file(filesystem, "sample"), 0, 3), String), Int(stat(filesystem, "sample").mode)]
end

function fullprobe(::Val{:watch}, scope, generation, directory)
    filesystem = fullmemory(scope)
    watcher = fswatch(filesystem, ".")
    events = String[]
    count = Ref(0)
    on(watcher, :change, location -> push!(events, string(location)))
    function observe()
        empty!(events)
        count[] += 1
        write(filesystem, "sample$generation", string(count[]))
        @test timedwait(() -> !isempty(events), 5; pollint=0.002) === :ok
        Any[length(events), endswith(only(events), "sample1"), endswith(only(events), "sample2")]
    end
    observe
end

function fullprobe(::Val{:glob}, scope, generation, directory)
    filter = createfilter(["src/file$generation.jl"])
    () -> [filter(path, false) for path in ("src/file1.jl", "src/file2.jl")]
end

function fullprobe(::Val{:atomic}, scope, generation, directory)
    filesystem = fulllocal(scope, directory, "atomic", generation)
    write(filesystem, "sample", "old")
    function observe()
        write(filesystem, "sample", "atomic$generation"; atomic=true)
        Any[read(filesystem, "sample", String), all(entry -> !startswith(entry.name, ".cordis-"), readdir(filesystem))]
    end
    observe
end

function fullprobe(::Val{:reload}, scope, generation, directory)
    old = ModuleGraph()
    following = ModuleGraph()
    old.edges["a"] = Set(["shared"])
    old.edges["b"] = Set(["shared"])
    old.edges["c"] = Set(["other"])
    following.edges = Dict(key => copy(value) for (key, value) in old.edges)
    changed = (["shared"], ["other"])[generation]
    () -> sort(length.(reloadunits(old, following, ["a", "b", "c"], changed)))
end

function fullprobe(::Val{:supervision}, scope, generation, directory)
    function observe()
        state, _ = supervisorevent(SupervisorState(), :start; now=1.0)
        following, actions = supervisorevent(state, :close; body=(1, 0), autorestart=generation == 2)
        Any[following.restarts, string(only(actions))]
    end
    observe
end

function fullprobe(::Val{:packages}, scope, generation, directory)
    project = Dict("deps" => Dict("Alpha" => "00000000-0000-0000-0000-000000000001", "Beta" => "00000000-0000-0000-0000-000000000002"))
    changes = Dict("Alpha" => nothing, "Gamma$generation" => "00000000-0000-0000-0000-000000000003")
    () -> Any[sort(collect(keys(changespec(project, changes)["deps"]))), haskey(project["deps"], "Alpha")]
end

function fullprobe(::Val{:messages}, scope, generation, directory)
    function observe()
        response = HTTPResponse(200 + generation, "message$generation"; headers=Dict("X-Probe" => string(generation)))
        try
            Any[response.status, String(response), response.headers["x-probe"]]
        finally
            close(response)
        end
    end
    observe
end

function fullprobe(::Val{:http}, scope, generation, directory)
    client = HTTPClient(fullnetwork(scope))
    () -> httpget(client, "data:text/plain,http$generation"; responseType=:text)
end

function fullprobe(::Val{:websocket}, scope, generation, directory)
    network = fullnetwork(scope)
    client = HTTPClient(network)
    server = HTTPServer(network)
    echo(server; path="/echo")
    function observe()
        socket = websocket(client, publicurl(server) * "/echo")
        text = try
            Cordis.send(socket, "socket$generation")
            Cordis.receive(socket)
        finally
            close(socket)
        end
        Any[text, !isopen(socket)]
    end
    observe
end

function fullprobe(::Val{:socks}, scope, generation, directory)
    client = HTTPClient(fullnetwork(scope))
    socks(client)
    scheme = ("socks4a", "socks5h")[generation]
    () -> _sockshttpfixture() do proxyport, originport
        proxy = "$scheme://u%20ser:p%3Ass@127.0.0.1:$proxyport"
        httpget(client, "http://unresolved.cordis.invalid:$originport/probe"; proxyAgent=proxy, noProxy=String[], responseType=:text)
    end
end

function fullprobe(::Val{:server}, scope, generation, directory)
    server = HTTPServer(fullnetwork(scope); listen=false)
    route(server, "get", "/probe") do request, response, next
        text!(response, "server$generation")
        nothing
    end
    function observe()
        response = dispatchrequest(server, "GET", "/probe")
        Any[response.status, String(response)]
    end
    observe
end

fullprobe(::Val{:proxy}, scope, generation, directory) = () -> string(proxyurl("https://example.com/branch$generation/", "/file?q=1"))

function fullprobe(::Val{:sse}, scope, generation, directory)
    function observe()
        event = only(feed!(EventStreamParser(), "id: $generation\nevent: update\ndata: event$generation\n\n"))
        [event.event, event.data, event.id]
    end
    observe
end

fullprobe(::Val{:mime}, scope, generation, directory) = () -> Cordis.mimetype(("probe.txt", "probe.png")[generation])

function fullprobe(::Val{:static}, scope, generation, directory)
    filesystem = fullmemory(scope; files=Dict("site" => Dict("probe.txt" => "static$generation")))
    server = HTTPServer(fullnetwork(scope); listen=false)
    staticfiles(server, filesystem; root="memory:///site/")
    function observe()
        response = dispatchrequest(server, "GET", "/probe.txt")
        Any[response.status, String(response)]
    end
    observe
end

function fullcomponent(index, generation, fixture, starts, cleanups)
    Component(name=FULL_KEYS[index]) do scope
        starts[index] += 1
        probe = fullprobe(Val(FULL_NAMES[index]), scope, generation, fixture.directory)
        provide(scope, FULL_KEYS[index], probe)
        () -> (cleanups[index] += 1; nothing)
    end
end

function fullsubstitute!(index, fixture, components, fibers, additional, starts, cleanups)
    index <= length(SUBSTITUTION_NAMES) && return substituteparameter!(Val(SUBSTITUTION_NAMES[index]), index, fixture, components, fibers)
    extra = index - length(SUBSTITUTION_NAMES)
    replace!(fixture.context, additional[extra], fullcomponent(extra, 2, fixture, starts, cleanups))
end

function fullperturbation(index; coupled=false)
    substitutionfixture() do fixture, components, fibers
        starts, cleanups = zeros(Int, length(FULL_NAMES)), zeros(Int, length(FULL_NAMES))
        additional = map(index -> fullcomponent(index, 1, fixture, starts, cleanups), eachindex(FULL_NAMES))
        extra = map(component -> use(fixture.context, component), additional)
        foreach(wait, extra)
        participants = vcat(collect(fibers), extra)
        observe() = vcat(substitutionobservation(fixture), [rawservice(fixture.context, key)() for key in FULL_KEYS])
        before = observe()
        keys = vcat(collect(SUBSTITUTION_KEYS), FULL_KEYS)
        bindings = map(key -> resolvebinding(fixture.context, key), keys)
        identities = map(fiber -> Cordis.lifecycle(fiber).uid, participants)
        environmentbefore = copy(ENV)
        coupled ? substituteparameter!(Val(:coupled), index, fixture, components, fibers) : fullsubstitute!(index, fixture, components, fibers, additional, starts, cleanups)
        foreach(wait, participants)
        after = observe()
        changed = map(!isequal, after, before)
        expected = deepcopy(FULL_BASELINE)
        expected[index] = FULL_VALUES[index]
        index == 1 && (expected[12] = 8)
        coupled && (expected[5] = [11, 11, 2])
        expectedchanged = Bool.(FULL_EXPECTED[:, index])
        restarted = expectedchanged .& !(index in (8, 9, 10))
        bindingrows = vcat(collect(SUBSTITUTION_KEY_ROWS), collect(length(SUBSTITUTION_NAMES)+1:length(FULL_PARAMETERS)))
        bindingidentity = [binding === resolvebinding(fixture.context, key) for (binding, key) in zip(bindings, keys)]
        fiberidentity = [Cordis.lifecycle(fiber).uid === uid for (fiber, uid) in zip(participants, identities)]
        allstarts = vcat(fixture.starts, starts)
        allcleanup = vcat(fixture.cleanups, cleanups)
        active = all(fiber -> Cordis.lifecycle(fiber).state === :active, participants)
        environmentunchanged = isequal(copy(ENV), environmentbefore)
        mismatch = effectmismatch(changed, expectedchanged)
        @test before == FULL_BASELINE
        @test after == expected
        @test mismatch == (coupled ? (; unexpected=[5], missing=Int[]) : (; unexpected=Int[], missing=Int[]))
        @test allstarts == 1 .+ restarted
        @test allcleanup == Int.(restarted)
        @test bindingidentity == [row == 0 || !restarted[row] for row in bindingrows]
        @test all(fiberidentity) && active && environmentunchanged
        wait(dispose(fixture.context))
        cleanupafter = vcat(fixture.cleanups, cleanups)
        disposed = all(fiber -> Cordis.lifecycle(fiber).state === :disposed, participants)
        released = cleanupafter == allstarts && fixture.childcleanups == fixture.childstarts && all(cli -> isempty(cli.commands) && isempty(cli.aliases), fixture.commands) && all(handle -> !handle.active, fixture.timers) && disposed
        @test released
        (; parameter=FULL_PARAMETERS[index], before, after, changed, starts=allstarts, cleanup=allcleanup,
            binding_identity_preserved=bindingidentity, fiber_identity_preserved=fiberidentity, active, environment_unchanged=environmentunchanged,
            mismatch, cleanup_after_disposal=cleanupafter, resources_released=released)
    end
end

function fullmatrixreport()
    perturbations = map(fullperturbation, eachindex(FULL_PARAMETERS))
    matrix = [Int(perturbations[column].changed[row]) for row in eachindex(FULL_REQUIREMENTS), column in eachindex(FULL_PARAMETERS)]
    @test matrix == FULL_EXPECTED
    negative = fullperturbation(1; coupled=true)
    features = String.(getproperty.(SUBSTITUTION_FEATURES, :name))
    @test Set(FULL_FAMILIES) == Set(features)
    featurematrix = [maximum(matrix[findall(==(row), FULL_FAMILIES), findall(==(column), FULL_FAMILIES)]) for row in features, column in features]
    (; requirements=FULL_REQUIREMENTS, parameters=FULL_PARAMETERS, requirement_features=FULL_FAMILIES, parameter_features=FULL_FAMILIES,
        observation_matrix=[collect(row) for row in eachrow(matrix)], expected_matrix=[collect(row) for row in eachrow(FULL_EXPECTED)],
        declared_coupling=[(; requirement="Declared consumer", parameter="Service implementation")],
        feature_names=features, feature_matrix=[collect(row) for row in eachrow(featurematrix)],
        perturbations, negative_control=(; id="full-matrix-undeclared-cli-effect", detected=true, negative...),
        scope="Representative contract perturbations across every feature family in one composed runtime; not substitution of every library module or universal independence")
end
