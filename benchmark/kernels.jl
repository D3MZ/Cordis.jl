using Cordis, BenchmarkTools, JSON3, Statistics, Dates

struct KernelAffine{T}
    context::Context
    scale::T
    offset::T
end
(operation::KernelAffine)(value) = muladd(operation.scale,value,operation.offset)
Cordis.scoped(operation::KernelAffine,context::Context) = KernelAffine(context,operation.scale,operation.offset)

function kernelmeasurement(benchmark,observation)
    trial = BenchmarkTools.run(benchmark)
    Dict(
        "observation"=>observation,
        "median_ns"=>median(trial.times),
        "mean_ns"=>mean(trial.times),
        "minimum_ns"=>minimum(trial.times),
        "p99_ns"=>quantile(trial.times,0.99),
        "samples"=>length(trial.times),
        "evaluations_per_sample"=>1,
        "allocation_bytes"=>trial.memory,
        "allocations"=>trial.allocs,
        "gc_median_ns"=>median(trial.gctimes),
        "raw_ns"=>trial.times,
    )
end

notificationcomponent(key,index) = Component((context,config) -> Returns(index); inject=(key,))
function notificationcount(context,calls)
    calls[] = 0
    notify!(context,:target)
    calls[]
end
function notificationkernel(size,dense,seconds,samples)
    context = Context()
    calls = Ref(0)
    try
        provide(context,:target,41;check=() -> (calls[] += 1; false))
        target = use(context,notificationcomponent(:target,0))
        keys = dense ? fill(:target,size) : [Symbol("unrelated_",index) for index in 1:size]
        fibers = [use(context,notificationcomponent(key,index)) for (index,key) in enumerate(keys)]
        wait(target)
        foreach(wait,fibers)
        Cordis.lifecycle(target).state === :pending && all(fiber -> Cordis.lifecycle(fiber).state === :pending,fibers) || error("notification fixture is not pending")
        expected = 1 + dense * size
        observed = notificationcount(context,calls)
        observed == expected || error("notification observation differs")
        benchmark = @benchmarkable notificationcount($context,$calls) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        measurement = kernelmeasurement(benchmark,observed)
        notificationcount(context,calls) == expected || error("notification observation changed")
        measurement["allocation_policy"] = "owned dependency snapshot"
        measurement
    finally
        wait(dispose(context))
    end
end

function main()
    seconds = parse(Float64,get(ENV,"CORDIS_BENCH_SECONDS","0.15"))
    samples = parse(Int,get(ENV,"CORDIS_KERNEL_SAMPLES","1000"))
    context = Context()
    observations = Dict{String,Any}()
    try
        empty_dispatch = @benchmarkable emit($context,:unregistered) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["empty_event_dispatch"] = kernelmeasurement(empty_dispatch,emit(context,:unregistered))

        provide(context,"scalar",42)
        lookup = @benchmarkable service($context,"scalar") evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["service_lookup"] = kernelmeasurement(lookup,service(context,"scalar"))
        fiber = use(context,Component(Returns(nothing);inject=("scalar",)))
        wait(fiber)
        epoch = @benchmarkable Cordis.dependencyepoch($fiber,$fiber.revision) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["dependency_epoch"] = kernelmeasurement(epoch,Cordis.dependencyepoch(fiber,fiber.revision) === fiber.target)

        stream = Cordis.OwnedRead(UInt8[42])
        scalar_read = @benchmarkable begin
            seek($stream,0)
            read($stream,UInt8)
        end evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["owned_byte_read"] = kernelmeasurement(scalar_read,Int(read(stream,UInt8)))

        filter = createfilter(["**/*.jl"])
        matched = "src/core.jl"
        missed = "docs/api/reference.md"
        glob_match = @benchmarkable $filter($matched,false) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        glob_miss = @benchmarkable $filter($missed,false) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["glob_match"] = kernelmeasurement(glob_match,filter(matched,false))
        observations["glob_miss"] = kernelmeasurement(glob_miss,filter(missed,false))

        input = Ref(1)
        received = Ref(0)
        on(context,:message,value->(received[]=value))
        emit(context,:message,input[])
        dispatch = @benchmarkable emit($context,:message,$input[]) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["event_dispatch"] = kernelmeasurement(dispatch,received[])

        floating = Ref(2.0)
        floating_received = Ref(0.0)
        on(context,:floating,value->(floating_received[]=value))
        emit(context,:floating,floating[])
        floating_dispatch = @benchmarkable emit($context,:floating,$floating[]) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["event_dispatch_float"] = kernelmeasurement(floating_dispatch,floating_received[])

        provide(context,"affine",KernelAffine(context,3.0,1.0))
        operation = service(context,"affine")
        result = operation(floating[])
        invocation = @benchmarkable $operation($floating[]) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["bound_callable"] = kernelmeasurement(invocation,result)

        provide(context,"tracked-affine",tracked(KernelAffine(context,3.0,1.0),context,"tracked-affine"))
        traced = service(context,"tracked-affine")
        traced_result = traced(floating[])
        traced_invocation = @benchmarkable $traced($floating[]) evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        observations["tracked_callable"] = kernelmeasurement(traced_invocation,traced_result)
    finally
        wait(dispose(context))
    end
    zeroallocation = ("empty_event_dispatch","service_lookup","dependency_epoch","owned_byte_read","bound_callable","glob_match","glob_miss")
    for (name,measurement) in observations
        measurement["allocation_policy"] = name in zeroallocation ? "zero" : "dynamic callback or scoped view"
    end
    for (name,size,dense) in (("notify-sparse-8",8,false),("notify-sparse-256",256,false),("notify-sparse-1024",1024,false),("notify-dense-256",256,true))
        observations[name] = notificationkernel(size,dense,seconds,samples)
    end
    root = dirname(@__DIR__)
    revision = strip(read(Cmd(Cmd(["git","rev-parse","HEAD"]);dir=root),String))
    changed = read(Cmd(Cmd(["git","status","--porcelain","--untracked-files=normal","--","src","benchmark","Project.toml","Manifest.toml",".github",".gitignore",":(exclude)benchmark/results"]);dir=root),String)
    isempty(changed) || (revision*="+dirty")
    report = Dict(
        "runtime"=>"Julia", "version"=>string(VERSION), "tool"=>"BenchmarkTools",
        "tool_version"=>string(pkgversion(BenchmarkTools)), "revision"=>revision,
        "generated_at"=>string(now(UTC))*"Z",
        "scope"=>"Optional native kernels after construction and binding; no cross-language ratios",
        "machine"=>Dict("cpu"=>first(Sys.cpu_info()).model,"architecture"=>string(Sys.ARCH),"os"=>string(Sys.KERNEL),"threads"=>Threads.nthreads(),"interactive_threads"=>Threads.nthreads(:interactive)),
        "parameters"=>Dict("seconds"=>seconds,"samples"=>samples,"evals"=>1,"gc_enabled"=>true),
        "kernels"=>observations,
    )
    output = get(ENV,"CORDIS_KERNEL_RESULTS",joinpath(@__DIR__,"results","kernels.json"))
    mkpath(dirname(output))
    open(output*".tmp","w") do io
        JSON3.pretty(io,report)
        write(io,'\n')
    end
    mv(output*".tmp",output;force=true)
    for (name,measurement) in sort!(collect(observations);by=first)
        println(name," median_ns=",measurement["median_ns"]," allocation_bytes=",measurement["allocation_bytes"]," allocations=",measurement["allocations"])
    end
    all(name -> observations[name]["allocation_bytes"] == 0 && observations[name]["allocations"] == 0,zeroallocation) || error("stable kernels allocated")
end

main()
