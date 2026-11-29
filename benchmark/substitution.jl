using Cordis, JSON3, Dates, Test

const SUBSTITUTION_ROOT = dirname(@__DIR__)
const SUBSTITUTION_FEATURES = JSON3.read(read(joinpath(@__DIR__, "architecture.json"), String)).features
const SUBSTITUTION_NAMES = (:service, :events, :logging, :memory, :cli, :timers, :environment, :loader, :include, :journal, :lifecycle, :consumer)
const SUBSTITUTION_REQUIREMENTS = ("Service value", "Event result", "Log exporter", "Memory contents", "CLI aliases", "Timer callback", "Environment snapshot", "Loader entry", "Include entry", "Journal reduction", "Lifecycle inverse", "Declared consumer")
const SUBSTITUTION_PARAMETERS = ("Service implementation", "Event implementation", "Exporter implementation", "Memory mount implementation", "Command implementation", "Timer callback implementation", "Environment input", "Loader configuration", "Include document", "Journal changes", "Effect inverse implementation", "Consumer implementation")
const SUBSTITUTION_FAMILIES = ("Context and services", "Events", "Logging", "Memory provider", "CLI", "Timers", "Environment", "Loader", "Include source", "Configuration journal", "Lifecycle", "Context and services")
const SUBSTITUTION_BASELINE = Any[3, 1, 1, "1", [11, 11, 1], 1, "1", 1, 1, 1, [1, 1], 6]
const SUBSTITUTION_VALUES = Any[4, 2, 2, "2", [12, 12, 1], 2, "2", 2, 2, 2, [2, 1], 9]
const SUBSTITUTION_KEYS = (:matrixinput, :matrixcli, Symbol("std:timer"), :matrixtick, :matrixenv, :matrixloader, :matrixsource, :matrixjournal, :matrixinverse, :matrixoutput, Symbol("std:fs"))
const SUBSTITUTION_KEY_ROWS = (1, 5, 6, 6, 7, 8, 9, 10, 11, 12, 0)
const SUBSTITUTION_DIRECT = Set((:loader, :include, :journal))
const SUBSTITUTION_EXPECTED = [Int(row == column || (row == 12 && column == 1)) for row in eachindex(SUBSTITUTION_NAMES), column in eachindex(SUBSTITUTION_NAMES)]

function substitutionfixture(callback)
    mktempdir() do directory
        withenv("CORDIS_MATRIX_VALUE" => nothing) do
            context = Context()
            fixture = (; context, directory, filesystem=FileSystem(context; baseurl="memory:///"), starts=zeros(Int, 12), cleanups=zeros(Int, 12), logged=Ref(0), childstarts=zeros(Int, 2), childcleanups=zeros(Int, 2), commands=CLI[], timers=EffectHandle[])
            components = map(index -> substitutioncomponent(Val(SUBSTITUTION_NAMES[index]), index, 1, fixture), eachindex(SUBSTITUTION_NAMES))
            fibers = map(component -> use(context, component), components)
            try
                foreach(wait, fibers)
                callback(fixture, components, fibers)
            finally
                wait(dispose(context))
            end
        end
    end
end

substitutionrequirements(::Val) = ()
substitutionrequirements(::Val{:memory}) = (Symbol("std:fs"),)
substitutionrequirements(::Val{:consumer}) = (:matrixinput,)

function substitutioncomponent(kind, index, generation, fixture)
    Component(name="matrix-$(SUBSTITUTION_NAMES[index])", inject=substitutionrequirements(kind)) do scope
        fixture.starts[index] += 1
        installsubstitution(kind, scope, generation, fixture)
        () -> (fixture.cleanups[index] += 1; nothing)
    end
end

installsubstitution(::Val{:service}, scope, generation, fixture) = provide(scope, :matrixinput, generation + 2)
installsubstitution(::Val{:events}, scope, generation, fixture) = on(scope, :matrixprobe, Returns(generation))
installsubstitution(::Val{:logging}, scope, generation, fixture) = exporter(scope, _ -> (fixture.logged[] = generation))
installsubstitution(::Val{:memory}, scope, generation, fixture) = mount(service(scope, Symbol("std:fs")), "memory:", MemoryFileSystem(files=Dict("sample" => string(generation))))
installsubstitution(::Val{:consumer}, scope, generation, fixture) = provide(scope, :matrixoutput, (generation + 1) * service(scope, :matrixinput))

function installsubstitution(::Val{:cli}, scope, generation, fixture)
    cli = CLI(scope)
    command = registercommand!(cli, "probe <value:integer>", (arguments, options) -> only(arguments) + generation; aliases=["alias"])
    alias!(command, "alternate")
    push!(fixture.commands, cli)
    provide(scope, :matrixcli, cli)
end

function timercallback(timer, generation, fixture)
    completion = Channel{Int}(1)
    handle = timeout(timer, () -> put!(completion, generation), 0)
    push!(fixture.timers, handle)
    value = take!(completion)
    wait(handle)
    value
end

function installsubstitution(::Val{:timers}, scope, generation, fixture)
    timer = timers(scope)
    provide(scope, :matrixtick, () -> timercallback(timer, generation, fixture))
end

function installsubstitution(::Val{:environment}, scope, generation, fixture)
    isolated = isolate(scope, Symbol("std:fs"))
    filesystem = FileSystem(isolated; baseurl="env:///")
    mount(filesystem, "env:", MemoryFileSystem(files=Dict(".env" => "CORDIS_MATRIX_VALUE=$generation\n")))
    provide(scope, :matrixenv, environment(isolated))
end

function entrycomponent(index, key, fixture)
    Component(name="matrix-entry-$index") do scope, configuration
        fixture.childstarts[index] += 1
        provide(scope, key, configuration)
        () -> (fixture.childcleanups[index] += 1; nothing)
    end
end

function installsubstitution(::Val{:loader}, scope, generation, fixture)
    component = entrycomponent(1, :matrixloaded, fixture)
    loader = Loader(scope; importer=_ -> component, publish=false)
    loadentries!(loader, [EntrySpec("loaded"; id="item", config=generation)])
    loaderwait(loader)
    provide(scope, :matrixloader, loader)
end

includedocument(generation) = JSON3.write([Dict("id" => "item", "name" => "included", "config" => generation)])

function installsubstitution(::Val{:include}, scope, generation, fixture)
    path = joinpath(fixture.directory, "included.json")
    write(path, includedocument(generation))
    component = entrycomponent(2, :matrixincluded, fixture)
    loader = Loader(scope; importer=_ -> component, publish=false)
    source = IncludeSource(loader, path)
    refresh!(source; strict=true)
    wait(source)
    provide(scope, :matrixsource, source)
end

function installsubstitution(::Val{:journal}, scope, generation, fixture)
    journal = reducejournal(("item" => JournalRecord(:upsert; created=true, changes=(name="journal", config=generation)),))
    provide(scope, :matrixjournal, journal)
end

function inverseobservation(scope, generation)
    reverted = Int[]
    handle = effect(scope, () -> () -> push!(reverted, generation))
    wait(dispose(handle))
    wait(dispose(handle))
    [only(reverted), length(reverted)]
end

installsubstitution(::Val{:lifecycle}, scope, generation, fixture) = provide(scope, :matrixinverse, () -> inverseobservation(scope, generation))

function substitutionobservation(fixture)
    context = fixture.context
    log!(context, :info, "matrix probe")
    cli = rawservice(context, :matrixcli)
    loader = rawservice(context, :matrixloader)
    source = rawservice(context, :matrixsource)
    journal = rawservice(context, :matrixjournal)
    Any[rawservice(context, :matrixinput), bail(context, :matrixprobe), fixture.logged[], read(fixture.filesystem, "sample", String),
        [execute!(cli, "alias 10"), execute!(cli, "alternate 10"), length(cli.commands)], rawservice(context, :matrixtick)(), rawservice(context, :matrixenv)["CORDIS_MATRIX_VALUE"],
        rawservice(entry(loader, "item").inner.ctx, :matrixloaded), rawservice(entry(source.loader, "item").inner.ctx, :matrixincluded),
        only(Cordis.applyjournal(Any[], journal))["config"], rawservice(context, :matrixinverse)(), rawservice(context, :matrixoutput)]
end

function substituteparameter!(kind, index, fixture, components, fibers)
    replace!(fixture.context, components[index], substitutioncomponent(kind, index, 2, fixture))
    foreach(wait, fibers)
end

function substituteparameter!(::Val{:loader}, index, fixture, components, fibers)
    loader = rawservice(fixture.context, :matrixloader)
    updateentry!(loader, "item", Dict("config" => 2))
    loaderwait(loader)
end

function substituteparameter!(::Val{:include}, index, fixture, components, fibers)
    source = rawservice(fixture.context, :matrixsource)
    write(source.path, includedocument(2))
    refresh!(source; strict=true)
    wait(source)
end

function substituteparameter!(::Val{:journal}, index, fixture, components, fibers)
    push!(rawservice(fixture.context, :matrixjournal), "item" => JournalRecord(:upsert; changes=(config=2,)))
end

function substituteparameter!(::Val{:coupled}, index, fixture, components, fibers)
    replacement = Component(name="matrix-coupled-service") do scope
        fixture.starts[index] += 1
        installsubstitution(Val(:service), scope, 2, fixture)
        registercommand!(rawservice(fixture.context, :matrixcli), "intrusion", Returns(nothing))
        () -> (fixture.cleanups[index] += 1; nothing)
    end
    replace!(fixture.context, components[index], replacement)
    foreach(wait, fibers)
end

function expectedsubstitution(index)
    after = deepcopy(SUBSTITUTION_BASELINE)
    after[index] = SUBSTITUTION_VALUES[index]
    index == 1 && (after[12] = 8)
    changed = Bool.(SUBSTITUTION_EXPECTED[:, index])
    restarted = changed .& !(SUBSTITUTION_NAMES[index] in SUBSTITUTION_DIRECT)
    (; before=deepcopy(SUBSTITUTION_BASELINE), after, changed, starts=1 .+ restarted, cleanup=restarted .|> Int,
        child_starts=[1 + (index == 8), 1 + (index == 9)], child_cleanup=[Int(index == 8), Int(index == 9)],
        binding_identity_preserved=[row == 0 || !restarted[row] for row in SUBSTITUTION_KEY_ROWS])
end

function effectmismatch(changed, expected)
    (; unexpected=findall(changed .& .!expected), missing=findall(expected .& .!changed))
end

function perturbsubstitution(index; coupled=false)
    substitutionfixture() do fixture, components, fibers
        before = substitutionobservation(fixture)
        expected = expectedsubstitution(index)
        bindings = map(key -> resolvebinding(fixture.context, key), SUBSTITUTION_KEYS)
        fiberidentities = map(fiber -> Cordis.lifecycle(fiber).uid, fibers)
        entryidentities = (entry(rawservice(fixture.context, :matrixloader), "item"), entry(rawservice(fixture.context, :matrixsource).loader, "item"))
        environmentbefore = copy(ENV)
        substituteparameter!(Val(coupled ? :coupled : SUBSTITUTION_NAMES[index]), index, fixture, components, fibers)
        after = substitutionobservation(fixture)
        changed = map(!isequal, after, before)
        identity = [binding === resolvebinding(fixture.context, key) for (binding, key) in zip(bindings, SUBSTITUTION_KEYS)]
        source = rawservice(fixture.context, :matrixsource)
        observation = (; parameter=SUBSTITUTION_PARAMETERS[index], before, after, changed, starts=copy(fixture.starts), cleanup=copy(fixture.cleanups),
            child_starts=copy(fixture.childstarts), child_cleanup=copy(fixture.childcleanups), binding_identity_preserved=identity,
            fiber_identity_preserved=[Cordis.lifecycle(fiber).uid === uid for (fiber, uid) in zip(fibers, fiberidentities)],
            entry_identity_preserved=[entry(rawservice(fixture.context, :matrixloader), "item") === entryidentities[1], entry(source.loader, "item") === entryidentities[2]],
            active=all(fiber -> Cordis.lifecycle(fiber).state === :active, fibers), environment_unchanged=isequal(copy(ENV), environmentbefore),
            timers_completed=all(handle -> !handle.active, fixture.timers), include_document=JSON3.read(read(source.path, String), Any))
        mismatch = effectmismatch(changed, expected.changed)
        @test before == expected.before
        @test observation.starts == expected.starts
        @test observation.cleanup == expected.cleanup
        @test observation.child_starts == expected.child_starts
        @test observation.child_cleanup == expected.child_cleanup
        @test identity == expected.binding_identity_preserved
        @test all(observation.fiber_identity_preserved)
        @test all(observation.entry_identity_preserved)
        @test observation.active && observation.environment_unchanged && observation.timers_completed
        @test observation.include_document == JSON3.read(includedocument(index == 9 ? 2 : 1), Any)
        if coupled
            @test mismatch == (; unexpected=[5], missing=Int[])
            @test after != expected.after
        else
            @test after == expected.after
            @test changed == expected.changed
            @test isempty(mismatch.unexpected) && isempty(mismatch.missing)
        end
        wait(dispose(fixture.context))
        @test fixture.cleanups == fixture.starts
        @test fixture.childcleanups == fixture.childstarts
        @test all(cli -> isempty(cli.commands) && isempty(cli.aliases), fixture.commands)
        @test source.stopped
        @test all(fiber -> Cordis.lifecycle(fiber).state === :disposed, fibers)
        (; observation..., expected, mismatch, cleanup_after_disposal=copy(fixture.cleanups), child_cleanup_after_disposal=copy(fixture.childcleanups), resources_released=true)
    end
end

function providerobservation(filesystem)
    original = read(filesystem, "sample", String)
    ranged = read(slice(file(filesystem, "sample"), 1, 3), String)
    write(file(filesystem, "written"), "saved")
    (; original, ranged, written=read(filesystem, "written", String), files=sort(entryname.(readdir(filesystem))))
end

function providersubstitution()
    substitutionfixture() do fixture, components, fibers
        isolated = isolate(fixture.context, Symbol("std:fs"))
        directory = joinpath(fixture.directory, "provider")
        mkpath(directory)
        write(joinpath(directory, "sample"), "value")
        filesystem = FileSystem(isolated; baseurl=directory)
        counts = zeros(Int, 2)
        function providercomponent(provider)
            Component(name="provider-substitution", inject=(Symbol("std:fs"),)) do scope
                counts[1] += 1
                mount(service(scope, Symbol("std:fs")), string(baseurl(filesystem)), provider)
                () -> (counts[2] += 1; nothing)
            end
        end
        original = providercomponent(MemoryFileSystem(files=Dict("sample" => "value")))
        fiber = use(isolated, original)
        wait(fiber)
        before = providerobservation(filesystem)
        siblingsbefore = substitutionobservation(fixture)
        bindings = map(key -> resolvebinding(fixture.context, key), SUBSTITUTION_KEYS)
        filesystemidentity = resolvebinding(isolated, Symbol("std:fs"))
        originalprovider = typeof(Cordis.requiremount(filesystem, resolve(filesystem, "sample")).provider)
        replace!(isolated, original, providercomponent(LocalFileSystem()))
        wait(fiber)
        after = providerobservation(filesystem)
        siblingsafter = substitutionobservation(fixture)
        followingprovider = typeof(Cordis.requiremount(filesystem, resolve(filesystem, "sample")).provider)
        identity = [binding === resolvebinding(fixture.context, key) for (binding, key) in zip(bindings, SUBSTITUTION_KEYS)]
        expected = (; original="value", ranged="al", written="saved", files=["sample", "written"])
        @test before == after == expected
        @test siblingsbefore == siblingsafter == SUBSTITUTION_BASELINE
        @test originalprovider <: MemoryFileSystem && followingprovider <: LocalFileSystem
        @test isconcretetype(originalprovider) && isconcretetype(followingprovider)
        @test resolvebinding(isolated, Symbol("std:fs")) === filesystemidentity
        @test all(identity)
        @test fixture.starts == ones(Int, 12)
        @test fixture.cleanups == zeros(Int, 12)
        @test counts == [2, 1]
        activations, cleanup = counts
        wait(dispose(fixture.context))
        @test counts == [2, 2]
        @test fixture.cleanups == fixture.starts
        @test Cordis.mountat(filesystem, resolve(filesystem, "sample")) === nothing
        (; id="filesystem-provider-substitution", features=["Filesystem", "Memory provider", "Local provider"],
            implementations=string.((nameof(originalprovider), nameof(followingprovider))) |> collect, before, after, expected,
            siblings_before=siblingsbefore, siblings_after=siblingsafter, binding_identity_preserved=identity,
            filesystem_identity_preserved=true, activations, cleanup_before_disposal=cleanup, cleanup_after_disposal=counts[2], resources_released=true,
            scope="Read, byte slice, write and directory entries at one local URL; provider-specific atomicity, versions, permissions, symlinks and watching remain unverified")
    end
end

function substitutioncoverage()
    map(SUBSTITUTION_FEATURES) do feature
        columns = findall(==(feature.name), SUBSTITUTION_FAMILIES)
        provider = feature.name in ("Filesystem", "Memory provider", "Local provider")
        cases = [string("matrix:", SUBSTITUTION_NAMES[index]) for index in columns]
        provider && push!(cases, "filesystem-provider-substitution")
        (; feature=String(feature.name), status=isempty(cases) ? "unverified" : "witnessed", matrix_parameters=collect(SUBSTITUTION_PARAMETERS[columns]), cases,
            scope=isempty(cases) ? "No direct design-parameter substitution in this suite" : "Only the named operations and participating fixture; other operations and arbitrary consumers remain unverified")
    end
end

function substitutionrevision()
    revision = strip(read(Cmd(["git", "-C", SUBSTITUTION_ROOT, "rev-parse", "HEAD"]), String))
    changes = read(Cmd(["git", "-C", SUBSTITUTION_ROOT, "status", "--porcelain", "--untracked-files=normal", "--", "src", "benchmark", "Project.toml", "Manifest.toml", ".github", ".gitignore", ":(exclude)benchmark/results"]), String)
    revision * (isempty(changes) ? "" : "+dirty")
end

include("fullmatrix.jl")

function main()
    output = get(ENV, "CORDIS_SUBSTITUTION_RESULTS", joinpath(@__DIR__, "results", "substitution.json"))
    report = nothing
    tests = @testset "Feature substitution witnesses" begin
        perturbations = map(perturbsubstitution, eachindex(SUBSTITUTION_NAMES))
        matrix = [Int(perturbations[column].changed[row]) for row in eachindex(SUBSTITUTION_NAMES), column in eachindex(SUBSTITUTION_NAMES)]
        @test matrix == SUBSTITUTION_EXPECTED
        negative = perturbsubstitution(1; coupled=true)
        provider = providersubstitution()
        full_matrix = fullmatrixreport()
        coverage = substitutioncoverage()
        observed = Set(SUBSTITUTION_FAMILIES)
        featurematrix = [row.name in observed && column.name in observed ?
            maximum(matrix[findall(==(row.name), SUBSTITUTION_FAMILIES), findall(==(column.name), SUBSTITUTION_FAMILIES)]) : nothing
            for row in SUBSTITUTION_FEATURES, column in SUBSTITUTION_FEATURES]
        @test count(row -> row.status == "witnessed", coverage) == 13
        @test all(isnothing, featurematrix[findfirst(feature -> feature.name == "HTTP client", SUBSTITUTION_FEATURES), :])
        report = (; schema_version=1, source_revision=substitutionrevision(), runtime=string(VERSION), generated_at=string(now(UTC)) * "Z",
            scope="Finite substitutions in one composed fixture; not proof of independence for every operation, callback or feature",
            methodology=["Each parameter changes once in a fresh fixture containing all 12 participants. Every requirement is observed before and after the change.",
                "Expected values, restarts, cleanup counts and preserved bindings are declared separately from actual observations. Loader, include-source and journal changes preserve their owning wrapper.",
                "Matrix 1 means observed requirement change and 0 means observed equality for this parameter and fixture. Unparticipating feature pairs are null, never zero.",
                "The 30-feature matrix aggregates tested parameters by feature using maximum. The two Context and services requirements share one feature; their declared consumer effect remains visible in the authoritative 12-parameter matrix.",
                "The declared service consumer is an expected off-diagonal effect. The deliberately coupled service replacement adds a CLI command and must be rejected as an undeclared effect.",
                "Equal-contract provider substitution separately replaces memory with local storage while preserving consumer results and all 12 sibling observations.",
                "Ownership analysis, dependency inspection and upstream parity are separate evidence; none fills unmeasured behavioral cells."],
            requirements=SUBSTITUTION_REQUIREMENTS, parameters=SUBSTITUTION_PARAMETERS, requirement_features=SUBSTITUTION_FAMILIES, parameter_features=SUBSTITUTION_FAMILIES,
            observation_matrix=[collect(row) for row in eachrow(matrix)], expected_matrix=[collect(row) for row in eachrow(SUBSTITUTION_EXPECTED)],
            declared_coupling=[(; requirement="Declared consumer", parameter="Service implementation")], perturbations,
            provider_substitutions=[provider], negative_controls=[(; id="undeclared-cli-effect", detected=true, negative.parameter, negative.before, negative.after, negative.changed, negative.mismatch)],
            coverage, feature_names=String.(getproperty.(SUBSTITUTION_FEATURES, :name)), feature_matrix=[collect(row) for row in eachrow(featurematrix)], full_matrix)
    end
    counts = Test.get_test_counts(tests)
    assertions = (; passed=counts.passes + counts.cumulative_passes, failed=counts.fails + counts.cumulative_fails,
        errored=counts.errors + counts.cumulative_errors, broken=counts.broken + counts.cumulative_broken)
    mkpath(dirname(output))
    open(output, "w") do io
        JSON3.pretty(io, merge(report, (; tests=assertions)))
        write(io, '\n')
    end
end

main()
