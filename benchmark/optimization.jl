using Cordis, BenchmarkTools, JSON3, Statistics

# Same script and fixtures run against the active project of each pinned revision.
# Registration and disposal are outside kernel timing; full feature cases retain them.
function measure(operation, expected)
    observed = operation()
    isequal(observed, expected) || error("Optimization benchmark observation mismatch")
    seconds = parse(Float64, get(ENV, "CORDIS_BENCH_SECONDS", "0.15"))
    samples = parse(Int, get(ENV, "CORDIS_BENCH_SAMPLES", "1000"))
    benchmark = @benchmarkable $operation() evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
    trial = BenchmarkTools.run(benchmark)
    isequal(operation(), expected) || error("Optimization benchmark changed its observation")
    (; observed, expected, median_ns=median(trial.times), samples=length(trial.times),
        allocation_bytes=trial.memory, allocations=trial.allocs, raw_ns=trial.times)
end

function lookups()
    context = Context()
    try
        provide(context, :target, 41)
        descendant = derive(derive(context))
        Dict("lookup-symbol" => measure(() -> rawservice(context, :target), 41),
            "lookup-string" => measure(() -> rawservice(context, "target"), 41),
            "scoped-symbol" => measure(() -> rawservice(descendant, :target), 41),
            "scoped-string" => measure(() -> rawservice(descendant, "target"), 41))
    finally
        wait(dispose(context))
    end
end

pendingcomponent(key, index) = Component((context, config) -> Returns(index); inject=(key,))
function notification(context, calls, key)
    calls[] = 0
    notify!(context, key)
    calls[]
end
function notifications(size, dense)
    context = Context()
    calls = Ref(0)
    try
        provide(context, :target, 41; check=() -> (calls[] += 1; false))
        target = use(context, pendingcomponent(:target, 0))
        keys = dense ? fill(:target, size) : [Symbol("unrelated_", index) for index in 1:size]
        fibers = [use(context, pendingcomponent(key, index)) for (index, key) in enumerate(keys)]
        wait(target)
        foreach(wait, fibers)
        all(fiber -> fiber.state === :pending, fibers) || error("Notification fixture is not pending")
        expected = 1 + dense * size
        measure(() -> notification(context, calls, :target), expected)
    finally
        wait(dispose(context))
    end
end
function main()
    rows = lookups()
    for size in (8, 256, 1024)
        rows["notify-sparse-$size"] = notifications(size, false)
    end
    rows["notify-dense-256"] = notifications(256, true)
    repository = dirname(dirname(Base.active_project()))
    revision = strip(read(Cmd(["git", "-C", repository, "rev-parse", "HEAD"]), String))
    report = (; revision, julia_version=string(VERSION), benchmarktools_version=string(pkgversion(BenchmarkTools)),
        cpu=first(Sys.cpu_info()).model, threads=Threads.nthreads(:default), interactive_threads=Threads.nthreads(:interactive),
        seconds=parse(Float64, get(ENV, "CORDIS_BENCH_SECONDS", "0.15")),
        samples=parse(Int, get(ENV, "CORDIS_BENCH_SAMPLES", "1000")), rows)
    path = ENV["CORDIS_OPTIMIZATION_RESULTS"]
    mkpath(dirname(path))
    open(path, "w") do io
        JSON3.pretty(io, report)
        println(io)
    end
    foreach(println, sort!(collect(rows); by=first) .|> (pair -> string(first(pair), " median_ns=", last(pair).median_ns, " bytes=", last(pair).allocation_bytes)))
end
main()
