using Cordis, BenchmarkTools, JSON3, Statistics, Dates

"A concrete callable measured after service resolution and binding."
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

function main()
    seconds = parse(Float64,get(ENV,"CORDIS_BENCH_SECONDS","0.15"))
    samples = parse(Int,get(ENV,"CORDIS_KERNEL_SAMPLES","1000"))
    context = Context()
    observations = Dict{String,Any}()
    try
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
end

main()
