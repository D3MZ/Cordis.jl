import Cordis, BenchmarkTools, JSON3, Statistics, Dates, SHA, TOML

const REPOSITORY = dirname(@__DIR__)
const COMPONENTS_PIN = "a5b243134bb0176bcbb7ebd37eab3226c491db9e"
const REFERENCE_CANDIDATES = (
    get(ENV,"CORDIS_COMPONENTS_REFERENCE",joinpath(@__DIR__,".reference","components")),
    joinpath(dirname(REPOSITORY),"components-reference"),
)
const COMPONENTS_DIRECTORY = first(filter(path -> isfile(joinpath(path,"src","Components.jl")),REFERENCE_CANDIDATES))
const COMPONENTS_SOURCE = joinpath(COMPONENTS_DIRECTORY,"src","Components.jl")
const COMPONENTS_REVISION = strip(read(Cmd(["git","-C",COMPONENTS_DIRECTORY,"rev-parse","HEAD"]),String))
COMPONENTS_REVISION == COMPONENTS_PIN || error("Components source does not match the pinned comparison revision")
const COMPONENTS_SOURCE_TEXT = read(COMPONENTS_SOURCE,String)
const COMPONENTS_SOURCE_HASH = bytes2hex(SHA.sha256(COMPONENTS_SOURCE_TEXT))
const COMPONENTS_PINNED_HASH = bytes2hex(SHA.sha256(read(Cmd(["git","-C",COMPONENTS_DIRECTORY,"show",COMPONENTS_PIN*":src/Components.jl"]))))
COMPONENTS_SOURCE_HASH == COMPONENTS_PINNED_HASH || error("Components source bytes differ from the pinned comparison revision")
Base.include_string(Main,COMPONENTS_SOURCE_TEXT,COMPONENTS_SOURCE)

abstract type ComparisonBackend end
struct CordisBackend <: ComparisonBackend end
struct ComponentsBackend <: ComparisonBackend end
backendname(::CordisBackend) = "cordis"
backendname(::ComponentsBackend) = "components"

"Identical value contracts and arithmetic for both runtime declarations."
struct ComparisonValue{I}
    value::Int
end
contract(index) = ComparisonValue{index}
servicename(index) = "node$(index)"
componentname(index) = Symbol(servicename(index))
lookupcontract(::CordisBackend,index) = servicename(index)
lookupcontract(::ComponentsBackend,index) = contract(index)

function declaration(::CordisBackend,index,offset,seed,cleanup,scope)
    name, dependency, valuetype = servicename(index), servicename(index-1), contract(index)
    callback = (context,config) -> begin
        value = index == 1 ? seed[]+offset : Cordis.service(context,dependency).value+1
        Cordis.provide(context,name,valuetype(value))
        () -> push!(cleanup,index)
    end
    requirements = index == 1 ? () : (dependency,)
    Cordis.Component(callback;name,inject=requirements)
end
function declaration(::ComponentsBackend,index,offset,seed,cleanup,scope)
    valuetype = contract(index)
    callback = function (dependencies...)
        value = isempty(dependencies) ? seed[]+offset : only(dependencies).value+1
        valuetype(value),() -> push!(cleanup,index)
    end
    requirements = index == 1 ? () : (contract(index-1),)
    Components.Component(callback,componentname(index);scope,provides=(valuetype,),requires=requirements)
end
function definition(backend,size;scoped=false)
    seed,cleanup = Ref(1),Int[]
    scope = scoped ? (:outer,) : ()
    query = lookupcontract(backend,size)
    declarations = [declaration(backend,index,0,seed,cleanup,scope) for index in 1:size]
    replacement = declaration(backend,1,1,seed,cleanup,scope)
    (;backend,size,seed,cleanup,scope,query,declarations,replacement)
end

cordisscope(context,size,::Tuple{}) = context
cordisscope(context,size,scope) = foldl((parent,index) -> Cordis.isolate(parent,servicename(index)),1:size;init=context)
function openruntime(::CordisBackend,definition)
    context = Cordis.Context()
    scope = cordisscope(context,definition.size,definition.scope)
    fibers = [Cordis.use(scope,component) for component in definition.declarations]
    foreach(wait,fibers)
    (;context,scope,fibers)
end
function openruntime(::ComponentsBackend,definition)
    runtime = Components.Runtime()
    Components.register!(runtime,definition.declarations...)
    (;runtime)
end
readruntime(::CordisBackend,instance,definition) = Cordis.rawservice(instance.scope,definition.query).value
readruntime(::ComponentsBackend,instance,definition) = instance.runtime[definition.query,definition.scope].value
closeruntime(::CordisBackend,instance) = wait(Cordis.dispose(instance.context))
closeruntime(::ComponentsBackend,instance) = close(instance.runtime)
function replaceruntime!(::CordisBackend,instance,previous,following)
    Cordis.replace!(instance.context,previous,following)
    foreach(wait,instance.fibers)
    nothing
end
replaceruntime!(::ComponentsBackend,instance,previous,following) = Components.replace!(instance.runtime,following)

# Scoped lookup traverses two descendant scopes in both runtimes. Both resolve
# the registered service through their public lookup and availability machinery.
function descendlookup(::CordisBackend,instance,definition)
    (;instance...,scope=Cordis.derive(Cordis.derive(instance.scope)))
end
descendlookup(::ComponentsBackend,instance,definition) = instance
lookupdefinition(::CordisBackend,definition) = definition
lookupdefinition(::ComponentsBackend,definition) = (;definition...,scope=(definition.scope...,:child,:leaf))

function lifecycleoperation(backend,definition)
    empty!(definition.cleanup)
    instance = openruntime(backend,definition)
    value = try
        readruntime(backend,instance,definition)
    finally
        closeruntime(backend,instance)
    end
    Any[value,copy(definition.cleanup)]
end
function replacementoperation(backend,instance,definition)
    empty!(definition.cleanup)
    original = first(definition.declarations)
    replaceruntime!(backend,instance,original,definition.replacement)
    following = readruntime(backend,instance,definition)
    replaceruntime!(backend,instance,definition.replacement,original)
    previous = readruntime(backend,instance,definition)
    Any[following,previous,copy(definition.cleanup)]
end

function comparisonfixture(backend,::Val{:lookup},size)
    configuration = definition(backend,size)
    instance = openruntime(backend,configuration)
    (;run=() -> readruntime(backend,instance,configuration),dispose=() -> closeruntime(backend,instance))
end
function comparisonfixture(backend,::Val{:scoped_lookup},size)
    configuration = definition(backend,size;scoped=true)
    instance = openruntime(backend,configuration)
    descendant = descendlookup(backend,instance,configuration)
    query = lookupdefinition(backend,configuration)
    (;run=() -> readruntime(backend,descendant,query),dispose=() -> closeruntime(backend,instance))
end
function comparisonfixture(backend,::Val{:lifecycle},size)
    configuration = definition(backend,size)
    (;run=() -> lifecycleoperation(backend,configuration),dispose=() -> nothing)
end
function comparisonfixture(backend,::Val{:replacement},size)
    configuration = definition(backend,size)
    instance = openruntime(backend,configuration)
    (;run=() -> replacementoperation(backend,instance,configuration),dispose=() -> closeruntime(backend,instance))
end
expected(::Val{:lookup},size) = size
expected(::Val{:scoped_lookup},size) = size
expected(::Val{:lifecycle},size) = Any[size,collect(size:-1:1)]
expected(::Val{:replacement},size) = Any[size+1,size,vcat(collect(size:-1:1),collect(size:-1:1))]

canonical(value) = JSON3.read(JSON3.write(value))
jsonvalue(value::Bool) = (:boolean,value)
jsonvalue(value::Number) = (:number,value)
jsonvalue(value::AbstractString) = (:string,String(value))
jsonvalue(::Nothing) = (:null,)
jsonvalue(value::AbstractVector) = (:array,jsonvalue.(value))
jsonvalue(value::AbstractDict) = (:object,Dict(String(key) => jsonvalue(item) for (key,item) in value))
function measurement(trial)
    (;median_ns=Statistics.median(trial.times),mean_ns=Statistics.mean(trial.times),minimum_ns=minimum(trial.times),
      p99_ns=Statistics.quantile(trial.times,0.99),stddev_ns=length(trial.times)>1 ? Statistics.std(trial.times) : 0.0,
      samples=length(trial.times),evaluations_per_sample=1,allocation_bytes=trial.memory,allocations=trial.allocs,
      gc_median_ns=Statistics.median(trial.gctimes),raw_ns=trial.times)
end
function measurefixture(fixture,answer,seconds,samples,validateonly)
    observation = canonical(fixture.run())
    jsonvalue(observation) == jsonvalue(canonical(answer)) || error("comparison observation differs from its common contract")
    if validateonly
        (;status="verified",observation,expected=answer)
    else
        callback = fixture.run
        benchmark = BenchmarkTools.@benchmarkable $callback() evals=1 seconds=seconds samples=samples gctrial=false gcsample=false
        trial = BenchmarkTools.run(benchmark)
        (;status="ok",observation,expected=answer,timing=measurement(trial))
    end
end
function measurebackend(backend,category,size,seconds,samples,validateonly)
    try
        fixture = comparisonfixture(backend,category,size)
        try
            measurefixture(fixture,expected(category,size),seconds,samples,validateonly)
        finally
            fixture.dispose()
        end
    catch error
        (;status="failed",error=sprint(showerror,error,catch_backtrace()))
    end
end
function comparison(category,size,seconds,samples,validateonly)
    marker = Val(category)
    cordis = measurebackend(CordisBackend(),marker,size,seconds,samples,validateonly)
    components = measurebackend(ComponentsBackend(),marker,size,seconds,samples,validateonly)
    status = cordis.status == components.status && cordis.status in ("ok","verified") ? cordis.status : "failed"
    ratio = status == "ok" ? cordis.timing.median_ns/components.timing.median_ns : nothing
    within = isnothing(ratio) ? nothing : ratio <= 1.20
    (;id="$(category)-$(size)",category=string(category),size,status,expected=expected(marker,size),cordis,components,
      cordis_over_components=ratio,within_20_percent=within)
end
function sourcerevision()
    revision = strip(read(Cmd(["git","-C",REPOSITORY,"rev-parse","HEAD"]),String))
    changes = read(Cmd(["git","-C",REPOSITORY,"status","--porcelain","--untracked-files=normal","--","src","benchmark","Project.toml","Manifest.toml",":(exclude)benchmark/results"]),String)
    revision*(isempty(changes) ? "" : "+dirty")
end
function writereport(path,report)
    mkpath(dirname(path))
    open(path*".tmp","w") do io
        JSON3.pretty(io,report)
        write(io,'\n')
    end
    mv(path*".tmp",path;force=true)
end
function main()
    seconds = parse(Float64,get(ENV,"CORDIS_BENCH_SECONDS","0.15"))
    samples = parse(Int,get(ENV,"CORDIS_BENCH_SAMPLES","1000"))
    validateonly = get(ENV,"CORDIS_VALIDATE_ONLY","false") == "true"
    selected = Set(filter(!isempty,split(get(ENV,"CORDIS_COMPONENTS_CASES",""),',')))
    output = get(ENV,"CORDIS_COMPONENTS_RESULTS",joinpath(@__DIR__,"results","components.json"))
    comparisons = Any[]
    report = Dict{String,Any}(
        "schema_version"=>1,"runtime"=>"Julia","version"=>string(VERSION),"tool"=>"BenchmarkTools","tool_version"=>string(pkgversion(BenchmarkTools)),
        "source_revision"=>sourcerevision(),"components_revision"=>COMPONENTS_REVISION,"components_source_sha256"=>COMPONENTS_SOURCE_HASH,
        "cordis_version"=>string(pkgversion(Cordis)),"components_version"=>get(TOML.parsefile(joinpath(COMPONENTS_DIRECTORY,"Project.toml")),"version",nothing),
        "generated_at"=>string(Dates.now(Dates.UTC))*"Z",
        "machine"=>(;cpu=first(Sys.cpu_info()).model,architecture=string(Sys.ARCH),os=string(Sys.KERNEL),threads=Threads.nthreads(:default),interactive_threads=Threads.nthreads(:interactive),memory_bytes=Sys.total_memory()),
        "parameters"=>(;seconds,samples,evals=1,gc_enabled=true,validate_only=validateonly,maximum_relative_time=1.20),
        "methodology"=>[
            "Both lanes execute actual public runtime APIs and the same value arithmetic on predeclared dependency chains.",
            "Service names, dependency keys, and value-contract Types are constructed once in the declaration for both lanes; initializer timing includes actual resolution/publication rather than repeated key formatting.",
            "Lookup fixture construction, key construction, and disposal occur outside timing in both lanes; each observation performs a live public lookup from mutable runtime state.",
            "Lifecycle includes runtime construction, complete dependency activation, a value read, full disposal, and the observed reverse cleanup trace.",
            "Replacement measures new-then-original root replacement, including transitive consumer teardown/recreation and quiescence, returning the state to its initial definition each sample.",
            "Components registers one complete declaration batch; Cordis registers its fibers with use and awaits the complete chain. No task or ownership work is bypassed.",
            "Observation/warmup precedes timing. Each sample evaluates one operation; GC remains enabled. Ratios are Cordis.jl median divided by Components.jl median; faster Cordis results satisfy the 1.20 threshold.",
        ],
        "semantic_differences"=>[
            "Cordis includes cooperative initialization, per-fiber resource ownership, dynamic availability/admission, and reentrant status events; Components executes synchronous configuration transactions.",
            "Components lookup acquires its runtime lock and resolves Type contracts; Cordis resolves service names and realm identities and applies its native scoped-value protocol.",
            "Both lanes compare successful operations on identical dependency chains. These rows do not equate their failure, reentrancy, event, or hot-code-generation contracts.",
        ],
        "comparisons"=>comparisons,
    )
    writereport(output,report)
    for category in (:lookup,:scoped_lookup,:lifecycle,:replacement),size in (1,8,32)
        id = "$(category)-$(size)"
        if isempty(selected) || id in selected
            row = comparison(category,size,seconds,samples,validateonly)
            push!(comparisons,row)
            println(id," ",row.status," ratio=",row.cordis_over_components," within_20_percent=",row.within_20_percent)
            flush(stdout)
            writereport(output,report)
        end
    end
    all(row -> row.status in ("ok","verified"),comparisons) || exit(1)
end

main()
