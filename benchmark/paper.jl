using Cordis, Dates, JSON3, Test

const PAPER = "https://arxiv.org/pdf/2608.25512"
const REQUIREMENTS = ("Service value", "Event result", "Log exporter", "Memory contents", "Declared consumer")

struct Payload
    value::Int
end

mutable struct BusyProvider <: Cordis.FsProvider
    provider::Cordis.LocalFileSystem
    attempts::Int
end

Cordis.capabilities(provider::BusyProvider) = Cordis.capabilities(provider.provider)

for operation in (:fsread, :fswrite, :fsstat, :fsaccess, :fsmkdir, :fsreaddir, :fsremove, :fsrealpath, :fsidentity)
    @eval Cordis.$operation(provider::BusyProvider, location::Cordis.Location, args...; kwargs...) = Cordis.$operation(provider.provider, location, args...; kwargs...)
end

function Cordis.fsrename(provider::BusyProvider, source::Cordis.Location, destination::Cordis.Location)
    provider.attempts += 1
    throw(Cordis.FsError(:Busy, destination, "injected contention"))
end

struct StageProbe{F}
    acquire::F
    count::Int
end

Base.IteratorSize(::Type{<:StageProbe}) = Base.SizeUnknown()
Base.iterate(probe::StageProbe, index=1) = index > probe.count ? nothing : (probe.acquire(index), index + 1)

function runstages(wrapped)
    context = Context()
    acquired, reverted = Int[], Int[]
    finish = Ref(0)
    component = Component(name="guarded-stages") do scope
        iterator = StageProbe(3) do index
            push!(acquired, index)
            dispose(scope)
            () -> push!(reverted, index)
        end
        wrapped ? stages(iterator; finish=() -> (finish[] += 1)) : iterator
    end
    fiber = use(context, component)
    wait(fiber)
    observation = (; acquired=copy(acquired), reverted=copy(reverted), finish=finish[], state=Cordis.lifecycle(fiber).state)
    wait(dispose(context))
    @test observation == (; acquired=[1], reverted=[1], finish=0, state=:disposed)
    observation
end

function failedactivation()
    context = Context()
    cleanup, attempts = Int[], Ref(0)
    healthy = use(context, Component(scope -> provide(scope, :healthy, 7); name="healthy"))
    wait(healthy)
    original = resolvebinding(context, :healthy)
    failure = ErrorException("paper failure witness")
    failing = use(context, Component(name="failing") do scope
        attempts[] += 1
        effect(scope, () -> () -> push!(cleanup, 1))
        effect(scope, () -> () -> push!(cleanup, 2))
        throw(failure)
    end)
    @test_throws ErrorException wait(failing)
    Cordis.reconcile!(failing)
    @test_throws ErrorException wait(failing)
    observation = (; attempts=attempts[], cleanup=copy(cleanup), state=Cordis.lifecycle(failing).state,
        sibling_state=Cordis.lifecycle(healthy).state, sibling_binding=resolvebinding(context, :healthy) === original)
    @test observation == (; attempts=1, cleanup=[2, 1], state=:failed, sibling_state=:active, sibling_binding=true)
    wait(dispose(context))
    observation
end

function cleanuporder()
    context = Context()
    observed = Tuple{Symbol,Int}[]
    provider = use(context, Component(name="provider") do scope
        provide(scope, :resource, 11)
        () -> push!(observed, (:provider, 11))
    end)
    consumer = use(context, Component(name="consumer", inject=(:resource,)) do scope
        effect(scope, () -> () -> push!(observed, (:consumer, service(scope, :resource))))
        nothing
    end)
    foreach(wait, (provider, consumer))
    wait(dispose(provider))
    wait(consumer)
    observation = (; order=copy(observed), consumer_state=Cordis.lifecycle(consumer).state,
        unavailable=isnothing(rawservice(context, :resource)))
    @test observation == (; order=[(:consumer, 11), (:provider, 11)], consumer_state=:pending, unavailable=true)
    wait(dispose(context))
    observation
end

function idempotence()
    context = Context()
    reverted = Int[]
    handle = effect(context) do
        stages((() -> push!(reverted, 1), () -> push!(reverted, 2)))
    end
    foreach(wait ∘ dispose, (handle, handle, context, context))
    @test reverted == [2, 1]
    (; reverted)
end

function completedsequence()
    context = Context()
    reverted = Int[]
    handle = effect(context) do
        stages((() -> push!(reverted, 1), () -> push!(reverted, 2)); finish=() -> push!(reverted, 3))
    end
    wait(dispose(handle))
    @test reverted == [3, 2, 1]
    wait(dispose(context))
    (; reverted)
end

function ownedposition()
    bytes = UInt8[1, 2, 3]
    stream = Cordis.OwnedRead(bytes)
    result = read(stream)
    complete = (; transferred=result === bytes, position=position(stream), ended=eof(stream))
    @test complete == (; transferred=true, position=3, ended=true)
    partial = Cordis.OwnedRead(copy(bytes))
    @test read(partial, UInt8) == 1
    @test position(partial) == 1
    skip(partial, 1)
    @test position(partial) == 2
    @test read(partial) == UInt8[3]
    @test position(partial) == 3
    seek(partial, 0)
    @test read(partial, UInt8) == 1
    foreach(close, (stream, partial))
    complete
end

function normalizedjournal()
    original = [Dict{String,Any}("id" => :group, "group" => true, "config" => [Dict{String,Any}("id" => :sample, "value" => 1)])]
    journal = reducejournal(("sample" => JournalRecord(:upsert; changes=Dict("value" => 2)),))
    changed = Cordis.applyjournal(original, journal)
    @test length(changed) == 1
    @test length(only(changed)["config"]) == 1
    @test only(only(changed)["config"])["value"] == 2
    @test only(only(original)["config"])["value"] == 1
    removal = Cordis.applyjournal(changed, reducejournal(("sample" => JournalRecord(:remove),)))
    @test isempty(only(removal)["config"])
    (; entries=length(changed), children=length(only(changed)["config"]), value=only(only(changed)["config"])["value"], remaining_children=length(only(removal)["config"]))
end

function normalizedroots()
    graph = ModuleGraph()
    graph.edges["first"] = Set(("second",))
    symbols = moduleclosure(graph, (:first,))
    strings = moduleclosure(graph, ("first",))
    @test symbols == strings == Set(("first", "second"))
    (; closure=sort!(collect(symbols)))
end

function reentrantstatus()
    context = Context()
    active, cleanup = Ref(0), Ref(0)
    on(context, "internal/status") do fiber, previous
        state = Cordis.lifecycle(fiber).state
        state === :active && (active[] += 1; dispose(fiber))
        nothing
    end
    fiber = use(context, Component(scope -> () -> (cleanup[] += 1); name="reentrant"))
    wait(fiber)
    observation = (; active=active[], cleanup=cleanup[], state=Cordis.lifecycle(fiber).state)
    @test observation == (; active=1, cleanup=1, state=:disposed)
    wait(dispose(context))
    observation
end

function continuations()
    context = Context()
    calls = Ref(0)
    on(context, :repeat, next -> (next(); next()))
    waterfall(context, :repeat; terminal=() -> (calls[] += 1))
    @test calls[] == 2
    wait(dispose(context))
    (; calls=calls[])
end

function singleattempt()
    mktempdir() do path
        context = Context()
        filesystem = FileSystem(context; baseurl=path)
        provider = BusyProvider(LocalFileSystem(), 0)
        mount(filesystem, "file:", provider)
        write(filesystem, "target", "old")
        failure = try
            write(filesystem, "target", "new"; atomic=true)
            nothing
        catch error
            error
        end
        @test failure isa Cordis.FsError
        @test failure.code === :Busy
        observation = (; attempts=provider.attempts, value=read(filesystem, "target", String), files=readdir(path))
        @test observation == (; attempts=1, value="old", files=["target"])
        wait(dispose(context))
        observation
    end
end

function admissionfailure()
    context = Context()
    attempts, starts = Ref(0), Ref(0)
    failure = ErrorException("admission witness")
    provide(context, :gate, 1; check=() -> (attempts[] += 1; throw(failure)))
    captured = try
        use(context, Component(scope -> (starts[] += 1; nothing); inject=(:gate,)))
        nothing
    catch error
        error
    end
    observation = (; propagated=captured === failure, attempts=attempts[], starts=starts[])
    @test observation == (; propagated=true, attempts=1, starts=0)
    wait(dispose(context))
    observation
end

function inversefailure()
    context = Context()
    cleanup = Symbol[]
    failure = ErrorException("inverse witness")
    fiber = use(context, Component() do scope
        effect(scope, () -> () -> push!(cleanup, :sibling))
        effect(scope, () -> () -> (push!(cleanup, :failed); throw(failure)))
        nothing
    end)
    wait(fiber)
    captured = try
        wait(dispose(fiber))
        nothing
    catch error
        error
    end
    observation = (; propagated=captured isa TaskFailedException && captured.task.exception === failure,
        cleanup=copy(cleanup), state=Cordis.lifecycle(fiber).state)
    @test observation == (; propagated=true, cleanup=[:failed], state=:unloading)
    wait(dispose(context))
    observation
end

function identityreplacement(key, payload)
    context = Context()
    starts, observed = Ref(0), Any[]
    original = Component(scope -> provide(scope, key, payload); name="original")
    replacement = Component(scope -> provide(scope, key, payload); name="replacement")
    provider = use(context, original)
    consumer = use(context, Component(name="consumer", inject=(key,)) do scope
        starts[] += 1
        push!(observed, service(scope, key))
        nothing
    end)
    foreach(wait, (provider, consumer))
    binding = resolvebinding(context, key)
    replace!(context, original, replacement)
    foreach(wait, (provider, consumer))
    observation = (; key_type=string(typeof(key)), value_type=string(typeof(payload)), starts=starts[],
        identity_changed=resolvebinding(context, key) !== binding, values_preserved=all(value -> value === payload, observed))
    @test observation.starts == 2
    @test observation.identity_changed
    @test observation.values_preserved
    wait(dispose(context))
    observation
end

function featurecomponent(::Val{:service}, generation, starts, logged)
    Component(name="service") do scope
        starts[1] += 1
        provide(scope, :input, generation + 2)
        nothing
    end
end

function featurecomponent(::Val{:events}, generation, starts, logged)
    Component(name="events") do scope
        starts[2] += 1
        on(scope, :probe, Returns(generation))
        nothing
    end
end

function featurecomponent(::Val{:logging}, generation, starts, logged)
    Component(name="logging") do scope
        starts[3] += 1
        exporter(scope, message -> (logged[] = generation))
        nothing
    end
end

function featurecomponent(::Val{:memory}, generation, starts, logged)
    Component(name="memory", inject=(Symbol("std:fs"),)) do scope
        starts[4] += 1
        mount(service(scope, Symbol("std:fs")), "memory:", MemoryFileSystem(files=Dict("sample" => string(generation))))
        nothing
    end
end

function featurecomponent(::Val{:consumer}, generation, starts, logged)
    Component(name="consumer", inject=(:input,)) do scope
        starts[5] += 1
        provide(scope, :output, (generation + 1) * service(scope, :input))
        nothing
    end
end

function featureobservation(context, filesystem, logged)
    log!(context, :info, "probe")
    (rawservice(context, :input), bail(context, :probe), logged[], read(filesystem, "sample", String), rawservice(context, :output))
end

function perturbfeature(index)
    context = Context()
    filesystem = FileSystem(context; baseurl="memory:///")
    starts, logged = zeros(Int, 5), Ref(0)
    names = (:service, :events, :logging, :memory, :consumer)
    components = map(name -> featurecomponent(Val(name), 1, starts, logged), names)
    fibers = map(component -> use(context, component), components)
    foreach(wait, fibers)
    before = featureobservation(context, filesystem, logged)
    @test before == (3, 1, 1, "1", 6)
    identities = map(key -> resolvebinding(context, key), (:input, Symbol("std:fs"), :output))
    replace!(context, components[index], featurecomponent(Val(names[index]), 2, starts, logged))
    foreach(wait, fibers)
    after = featureobservation(context, filesystem, logged)
    expectedvalues = ((4, 1, 1, "1", 8), (3, 2, 1, "1", 6), (3, 1, 2, "1", 6), (3, 1, 1, "2", 6), (3, 1, 1, "1", 9))
    @test after == expectedvalues[index]
    changed = map(!isequal, after, before)
    preserved = map((binding, key) -> binding === resolvebinding(context, key), identities, (:input, Symbol("std:fs"), :output))
    expected = ntuple(row -> row == index || (row == 5 && index == 1), 5)
    @test changed == expected
    @test Tuple(starts) == map(value -> 1 + value, expected)
    @test preserved == (index != 1, true, !(index in (1, 5)))
    @test all(fiber -> Cordis.lifecycle(fiber).state === :active, fibers)
    wait(dispose(context))
    (; parameter=REQUIREMENTS[index], before, after, changed, starts, binding_identity_preserved=preserved)
end

actioncode(::Cordis.RetainFiber) = UInt8(1)
actioncode(::Cordis.LoadEpoch) = UInt8(2)
actioncode(::Cordis.UnloadEpoch) = UInt8(3)
actioncode(::Cordis.InitializeEpoch) = UInt8(4)
actioncode(::Cordis.PublishEpoch) = UInt8(5)
actioncode(::Cordis.DisposedFiber) = UInt8(6)
actioncode(::Cordis.FailedFiber) = UInt8(7)
actioncode(::Cordis.PendingFiber) = UInt8(8)
function pureplanning()
    cases = (
        (; name="pending", state=Cordis.LifecycleState(true, false, false, false, false), expected=(8, 8, 8)),
        (; name="ready", state=Cordis.LifecycleState(true, false, true, false, false), expected=(2, 2, 2)),
        (; name="active", state=Cordis.LifecycleState(true, false, true, true, true), expected=(1, 4, 5)),
        (; name="changed", state=Cordis.LifecycleState(true, false, true, true, false), expected=(3, 3, 3)),
        (; name="withdrawn", state=Cordis.LifecycleState(true, false, false, true, false), expected=(3, 3, 3)),
        (; name="retiring", state=Cordis.LifecycleState(false, false, false, true, false), expected=(3, 3, 3)),
        (; name="retired", state=Cordis.LifecycleState(false, false, false, false, false), expected=(6, 6, 6)),
        (; name="failing", state=Cordis.LifecycleState(true, true, false, true, false), expected=(3, 3, 3)),
        (; name="failed", state=Cordis.LifecycleState(true, true, false, false, false), expected=(7, 7, 7)),
    )
    sink = Ref{Cordis.LifecycleAction}(Cordis.RetainFiber())
    map(cases) do case
        state = Base.inferencebarrier(case.state)::Cordis.LifecycleState
        measured = map((Cordis.lifecycleplan, Cordis.initialaction, Cordis.completionaction)) do operation
            sink[] = operation(state)
            bytes = @allocated sink[] = operation(state)
            (; code=actioncode(sink[]), bytes)
        end
        observation = map(result -> result.code, measured)
        allocations = map(result -> result.bytes, measured)
        @test observation == case.expected
        @test all(iszero, allocations)
        (; case.name, observation, allocation_bytes=maximum(allocations), operation_allocation_bytes=allocations)
    end
end

function sourcerevision()
    root = dirname(@__DIR__)
    revision = strip(read(Cmd(["git", "-C", root, "rev-parse", "HEAD"]), String))
    changed = read(Cmd(["git", "-C", root, "status", "--porcelain", "--untracked-files=normal", "--", "src", "benchmark", "Project.toml", "Manifest.toml", ".github", ".gitignore", ":(exclude)benchmark/results"]), String)
    revision * (isempty(changed) ? "" : "+dirty")
end

function main()
    output = get(ENV, "CORDIS_PAPER_RESULTS", joinpath(@__DIR__, "results", "paper.json"))
    rm(output; force=true)
    report = nothing
    observations = @testset "Paper and feature independence" begin
        paper = (
            (; name="synchronous-stage-guard", reference="4.2.2 L-Divert; Algorithm 1", observation=runstages(false)),
            (; name="sequence-stage-guard", reference="4.2.2 L-Divert; Algorithm 1", observation=runstages(true)),
            (; name="failure-isolation", reference="4.4 Failure", observation=failedactivation()),
            (; name="committed-cleanup", reference="4.2.2 Definition 54; L-Unload", observation=cleanuporder()),
            (; name="inverse-idempotence", reference="5.1.1 Algorithm 1", observation=idempotence()),
            (; name="completed-sequence", reference="3.1 Effect composition; Algorithm 1", observation=completedsequence()),
            (; name="reentrant-target", reference="4.2.2 L-Leave; 4.4 Asynchrony", observation=reentrantstatus()),
        )
        policies = ((; name="unrestricted-continuation", observation=continuations()), (; name="single-publication-attempt", observation=singleattempt()),
            (; name="admission-exception", observation=admissionfailure()), (; name="inverse-exception", observation=inversefailure()))
        regressions = ((; name="owned-read-position", observation=ownedposition()), (; name="normalized-journal-identifiers", observation=normalizedjournal()),
            (; name="normalized-module-roots", observation=normalizedroots()))
        genericity = [merge((; name=keyname * "-" * valuename), identityreplacement(key, payload))
            for (keyname, key) in (("symbol", :value), ("string", "value")),
                (valuename, payload) in (("integer", 7), ("tuple", (1, 2)), ("namedtuple", (; value=3)), ("struct", Payload(4)), ("dictionary", Dict(:value => 5)))]
        perturbations = map(perturbfeature, eachindex(REQUIREMENTS))
        matrix = [Int(perturbations[column].changed[row]) for row in eachindex(REQUIREMENTS), column in eachindex(REQUIREMENTS)]
        @test matrix[1:4, 1:4] == [Int(row == column) for row in 1:4, column in 1:4]
        @test matrix[5, 1] == 1
        planning = pureplanning()
        report = (; schema_version=2, source_revision=sourcerevision(),
            runtime=string(VERSION), generated_at=string(now(UTC)) * "Z", reference=PAPER,
            scope="Five component parameters exercising four library feature families and one declared consumer; finite behavioral witnesses, not a proof for all features or arbitrary callbacks",
            paper, policies, regressions, genericity=vec(genericity), planning, requirements=REQUIREMENTS, parameters=REQUIREMENTS,
            observation_matrix=[collect(row) for row in eachrow(matrix)],
            declared_coupling=[(; requirement="Declared consumer", parameter="Service value")], perturbations)
    end
    counts = Test.get_test_counts(observations)
    tests = (; passed=counts.passes + counts.cumulative_passes, failed=counts.fails + counts.cumulative_fails,
        errored=counts.errors + counts.cumulative_errors, broken=counts.broken + counts.cumulative_broken)
    mkpath(dirname(output))
    open(output * ".tmp", "w") do io
        JSON3.pretty(io, merge(report, (; tests)))
        write(io, '\n')
    end
    mv(output * ".tmp", output; force=true)
    observations
end

main()
