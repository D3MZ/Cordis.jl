using Cordis, BenchmarkTools, JSON3, Statistics, Dates, SHA, TOML

const BENCHMARK_ROOT = @__DIR__
const REPOSITORY_ROOT = dirname(BENCHMARK_ROOT)
const INVENTORY = JSON3.read(read(joinpath(BENCHMARK_ROOT,"features.json"),String),Dict{String,Any})
const CASES = Dict{String,Any}()
const SELECTED = Set(filter(!isempty,split(get(ENV,"CORDIS_FEATURES",""),',')))
for (filename,register) in (("core.jl",:registercore!),("filesystem.jl",:registerfilesystem!),("loader.jl",:registerloader!),("network.jl",:registernetwork!))
    prefixes = filename=="core.jl" ? ("C","E","V") : filename=="filesystem.jl" ? ("F",) : filename=="loader.jl" ? ("L","A","P") : ("H",)
    isempty(SELECTED) || any(id->any(prefix->startswith(id,prefix),prefixes),SELECTED) || continue
    path = joinpath(BENCHMARK_ROOT,"scenarios",filename)
    isfile(path) || continue
    include(path)
    getfield(Main,register)(CASES)
end

canonical(value) = JSON3.read(JSON3.write(value),Dict{String,Any})
canonicalobservation(value) = JSON3.read(JSON3.write(value))
function samejson(left,right)
    (left isa Bool || right isa Bool) && return left isa Bool && right isa Bool && left==right
    (left===nothing || right===nothing) && return left===right
    if left isa AbstractDict && right isa AbstractDict
        return Set(keys(left))==Set(keys(right)) && all(key->samejson(left[key],right[key]),keys(left))
    end
    if left isa AbstractVector && right isa AbstractVector
        return length(left)==length(right) && all(samejson(a,b) for (a,b) in zip(left,right))
    end
    typeof(left)<:Number && typeof(right)<:Number && return left==right
    left isa AbstractString && right isa AbstractString && return left==right
    false
end
observe(callback) = Cordis.resolvecompletion(callback())
function gitrevision()
    revision=strip(read(Cmd(Cmd(["git","rev-parse","HEAD"]);dir=REPOSITORY_ROOT),String))
    changed=read(Cmd(Cmd(["git","status","--porcelain","--untracked-files=normal","--","src","benchmark","Project.toml","Manifest.toml",".github",".gitignore",":(exclude)benchmark/results"]);dir=REPOSITORY_ROOT),String)
    revision*(isempty(changed) ? "" : "+dirty")
end
function writejson(path,data)
    mkpath(dirname(path))
    temporary = path*".tmp"
    open(temporary,"w") do io
        JSON3.pretty(io,data)
        write(io,'\n')
    end
    mv(temporary,path;force=true)
end
function measurefeature(scenario;seconds,samples,validateonly)
    callback = ()->observe(scenario.run)
    actual = canonicalobservation(callback())
    expected = canonicalobservation(scenario.expected)
    samejson(actual,expected) || return Dict("status"=>"mismatch","observation"=>actual,"expected"=>expected,"error"=>"Julia observation differs from the feature contract")
    validateonly && return Dict("status"=>"verified","observation"=>actual,"expected"=>expected)
    benchmark = @benchmarkable $callback() evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
    pilot = BenchmarkTools.run(benchmark; seconds=60.0, samples=3)
    pilotmedian = median(pilot.times)
    target = floor(Int, clamp(seconds*1e9/pilotmedian, 30, samples))
    trial = BenchmarkTools.run(benchmark; seconds=max(60.0,20*target*pilotmedian/1e9), samples=target, warmup=false)
    length(trial.times)==target || error("Confirmation trial did not reach its fixed sample size")

    Dict(
        "status"=>"ok","observation"=>actual,"expected"=>expected,
        "timing"=>Dict("median_ns"=>median(trial.times),"mean_ns"=>mean(trial.times),
            "minimum_ns"=>minimum(trial.times),"p99_ns"=>quantile(trial.times,0.99),
            "stddev_ns"=>length(trial.times)>1 ? std(trial.times) : 0.0,
            "samples"=>length(trial.times),"target_samples"=>target,"evaluations_per_sample"=>1,
            "allocation_bytes"=>trial.memory,"allocations"=>trial.allocs,
            "gc_median_ns"=>median(trial.gctimes),"raw_ns"=>trial.times),
    )
end
function main()
    seconds = parse(Float64,get(ENV,"CORDIS_BENCH_SECONDS","0.2"))
    samples = parse(Int,get(ENV,"CORDIS_BENCH_SAMPLES","100"))
    seconds>0 && isfinite(seconds) && samples>=30 || error("Confirmation sampling requires positive seconds and at least 30 samples")
    selected = Set(filter(!isempty,split(get(ENV,"CORDIS_FEATURES",""),',')))
    validateonly = get(ENV,"CORDIS_VALIDATE_ONLY","false")=="true"
    output = get(ENV,"CORDIS_JULIA_RESULTS",joinpath(BENCHMARK_ROOT,"results","julia.json"))
    rows = Dict(feature["id"]=>Dict{String,Any}("status"=>"not_run") for feature in INVENTORY["features"])
    report = Dict{String,Any}(
        "runtime"=>"Julia","version"=>string(VERSION),"tool"=>"BenchmarkTools",
        "tool_version"=>string(pkgversion(BenchmarkTools)),"revision"=>gitrevision(),
        "reference_commit"=>INVENTORY["reference_commit"],"generated_at"=>string(now(UTC))*"Z",
        "machine"=>Dict("cpu"=>first(Sys.cpu_info()).model,"architecture"=>string(Sys.ARCH),
            "os"=>string(Sys.KERNEL),"threads"=>Threads.nthreads(:default),"interactive_threads"=>Threads.nthreads(:interactive),"memory_bytes"=>Sys.total_memory()),
        "parameters"=>Dict("seconds"=>seconds,"samples"=>samples,"minimum_samples"=>30,"sampling"=>"fixed-after-pilot","evals"=>1,"gc_enabled"=>true,"validate_only"=>validateonly),
        "features"=>rows,
    )
    writejson(output,report)
    failures = 0
    for feature in INVENTORY["features"]
        id = feature["id"]
        isempty(selected) || id in selected || continue
        if !haskey(CASES,id)
            rows[id]=Dict("status"=>"missing","error"=>"No Julia scenario registered")
        else
            try
                rows[id]=measurefeature(CASES[id];seconds,samples,validateonly)
            catch error
                rows[id]=Dict("status"=>"failed","error"=>sprint(showerror,error,catch_backtrace()))
            end
        end
        status=rows[id]["status"]
        println(id," ",status,get(rows[id],"error","") |> value->isempty(value) ? "" : " "*first(split(value,'\n')))
        flush(stdout)
        status in ("ok","verified") || (failures+=1)
        writejson(output,report)
    end
    failures==0 || exit(1)
end
main()
