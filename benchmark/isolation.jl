using Cordis, BenchmarkTools, JSON3, Statistics, Dates
include("isolation-packages.jl")

"A logging implementation replacement must leave unrelated binding and epoch identities intact."
function loggerreplacement()
    context = Context()
    starts, cleanup, messages = zeros(Int, 2), Int[], String[]
    provider = use(context, Component(name="stable-provider") do scope
        starts[1] += 1
        provide(scope, "stable", 7)
        () -> push!(cleanup, 1)
    end)
    consumer = use(context, Component(name="stable-consumer", inject=("stable",)) do scope
        starts[2] += 1
        service(scope, "stable")
        () -> push!(cleanup, 2)
    end)
    foreach(wait, (provider, consumer))
    binding = resolvebinding(context, "stable")
    original = Component(name="first-logger") do scope
        exporter(scope, message -> push!(messages, "first"))
        nothing
    end
    following = Component(name="second-logger") do scope
        exporter(scope, message -> push!(messages, "second"))
        nothing
    end
    logging = use(context, original)
    wait(logging)
    log!(context, :info, "before")
    replace!(context, original, following)
    wait(logging)
    log!(context, :info, "after")
    observation = (;
        messages=copy(messages), starts=copy(starts),
        same_binding=resolvebinding(context, "stable") === binding,
        states=string.((Cordis.lifecycle(provider).state, Cordis.lifecycle(consumer).state)),
    )
    wait(dispose(context))
    (;observation..., cleanup)
end

"A failing diagnostic sink cannot change the owning lifecycle's failure or sibling teardown."
function diagnosticfailure()
    context = Context()
    cleanup, diagnostics, starts = Int[], Ref(0), Ref(0)
    exporter(context) do message
        diagnostics[] += 1
        error("diagnostic sink")
    end
    healthy = use(context, Component(name="healthy") do scope
        starts[] += 1
        () -> push!(cleanup, 3)
    end)
    wait(healthy)
    failing = use(context, Component(name="failing") do scope
        effect(scope, () -> () -> push!(cleanup, 1); label="surviving inverse")
        effect(scope; label="failing inverse") do
            () -> begin
                push!(cleanup, 2)
                error("inverse")
            end
        end
        error("initializer")
    end)
    failure = try
        wait(failing)
        nothing
    catch error
        sprint(showerror, error)
    end
    observation = (;
        failure, failed_state=string(Cordis.lifecycle(failing).state),
        healthy_state=string(Cordis.lifecycle(healthy).state), healthy_starts=starts[],
        diagnostics=diagnostics[], cleanup_before=copy(cleanup),
    )
    wait(dispose(context))
    (;observation..., cleanup_after=cleanup)
end

"A replacement propagates along admitted dependencies, without reaching another realm."
function isolatedreplacement()
    context = Context()
    left, right = isolate(context, "value"), isolate(context, "value")
    starts, cleanup = zeros(Int, 4), Int[]
    function provider(index, value)
        Component(name="provider-$(index)") do scope
            starts[index] += 1
            provide(scope, "value", value)
            () -> push!(cleanup, index)
        end
    end
    function consumer(index)
        Component(name="consumer-$(index)", inject=("value",)) do scope
            starts[index] += 1
            provide(scope, "result", 2 * service(scope, "value"))
            () -> push!(cleanup, index)
        end
    end
    left = isolate(left, "result")
    right = isolate(right, "result")
    original, following = provider(1, 2), provider(1, 5)
    leftprovider, leftconsumer = use(left, original), use(left, consumer(2))
    rightprovider, rightconsumer = use(right, provider(3, 7)), use(right, consumer(4))
    foreach(wait, (leftprovider, leftconsumer, rightprovider, rightconsumer))
    before = resolvebinding(right, "value")
    rightidentity = Cordis.lifecycle(rightconsumer).uid
    replace!(context, original, following)
    foreach(wait, (leftprovider, leftconsumer))
    observation = (;
        values=[rawservice(left, "result"), rawservice(right, "result")], starts=copy(starts),
        replacement_cleanup=copy(cleanup),
        right_binding=resolvebinding(right, "value") === before,
        right_identity=Cordis.lifecycle(rightconsumer).uid === rightidentity,
        right_state=string(Cordis.lifecycle(rightconsumer).state),
    )
    wait(dispose(context))
    observation
end

const CASES = (
    (id="logger-replacement", run=loggerreplacement, expected=(;
        messages=["first", "second"], starts=[1,1], same_binding=true,
        states=("active", "active"), cleanup=[2,1],
    )),
    (id="diagnostic-failure", run=diagnosticfailure, expected=(;
        failure="initializer", failed_state="failed", healthy_state="active", healthy_starts=1,
        diagnostics=2, cleanup_before=[2,1], cleanup_after=[2,1,3],
    )),
    (id="isolated-replacement", run=isolatedreplacement, expected=(;
        values=[10,14], starts=[2,2,1,1], replacement_cleanup=[2,1],
        right_binding=true, right_identity=true, right_state="active",
    )),
    packageisolationcase(),
)

# Tagged JSON normalization retains the boolean/number distinction before equality.
jsonvalue(value::Bool) = (:boolean, value)
jsonvalue(value::Number) = (:number, value)
jsonvalue(value::AbstractString) = (:string, String(value))
jsonvalue(::Nothing) = (:null,)
jsonvalue(value::AbstractVector) = (:array, jsonvalue.(value))
jsonvalue(value::AbstractDict) = (:object, Dict(String(key) => jsonvalue(item) for (key,item) in value))
canonical(value) = JSON3.read(JSON3.write(value))

function observation(case)
    actual, expected = canonical(case.run()), canonical(case.expected)
    jsonvalue(actual) == jsonvalue(expected) || error("ownership observation differs from its declared contract")
    actual
end

function measurecase(case, seconds, samples, validateonly)
    try
        actual = observation(case)
        if validateonly
            (;id=case.id, status="verified", observation=actual, expected=case.expected)
        else
            callback = case.run
            benchmark = @benchmarkable $callback() evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
            trial = BenchmarkTools.run(benchmark)
            timing = (;
                median_ns=median(trial.times), minimum_ns=minimum(trial.times), mean_ns=mean(trial.times),
                samples=length(trial.times), evaluations_per_sample=1, allocation_bytes=trial.memory,
                allocations=trial.allocs, gc_median_ns=median(trial.gctimes), raw_ns=trial.times,
            )
            (;id=case.id, status="ok", observation=actual, expected=case.expected, timing)
        end
    catch error
        (;id=case.id, status="failed", expected=case.expected, error=sprint(showerror,error,catch_backtrace()))
    end
end

function main()
    seconds = parse(Float64,get(ENV,"CORDIS_BENCH_SECONDS","0.15"))
    samples = parse(Int,get(ENV,"CORDIS_BENCH_SAMPLES","30"))
    validateonly = get(ENV,"CORDIS_VALIDATE_ONLY","false") == "true"
    output = get(ENV,"CORDIS_ISOLATION_RESULTS",joinpath(@__DIR__,"results","isolation.json"))
    rows = [measurecase(case, seconds, samples, validateonly) for case in CASES]
    root = dirname(@__DIR__)
    revision = strip(read(Cmd(["git","-C",root,"rev-parse","HEAD"]),String))
    changed = read(Cmd(["git","-C",root,"status","--porcelain","--","src","benchmark",":(exclude)benchmark/results"]),String)
    report = (;
        schema_version=1, runtime="Julia", version=string(VERSION), tool="BenchmarkTools", tool_version=string(pkgversion(BenchmarkTools)),
        source_revision=revision*(isempty(changed) ? "" : "+dirty"), generated_at=string(now(UTC))*"Z",
        scope="Native feature-ownership contracts; separate from the 180 pinned upstream feature comparisons",
        parameters=(;seconds,samples,evals=1,gc_enabled=true,validate_only=validateonly),
        machine=(;cpu=first(Sys.cpu_info()).model,threads=Threads.nthreads(:default),interactive_threads=Threads.nthreads(:interactive)),
        methodology=["Each observation and timed sample constructs, replaces or fails, and disposes actual components through public APIs.",
                     "The diagnostic-failure row deliberately guarantees observational diagnostics; a throwing sink cannot mutate lifecycle outcomes.",
                     "These native ownership contracts do not claim equivalent upstream JavaScript timing or a formal proof of arbitrary extension isolation."],
        cases=rows,
    )
    mkpath(dirname(output))
    open(output,"w") do io
        JSON3.pretty(io,report)
        write(io,'\n')
    end
    foreach(row -> println(row.id," ",row.status),rows)
    all(row -> row.status in ("ok","verified"),rows) || exit(1)
end

main()
