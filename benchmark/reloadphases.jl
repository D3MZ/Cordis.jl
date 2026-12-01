using Cordis, BenchmarkTools, JSON3, Statistics

# Standalone diagnostic: no changes to the published A09/A10 workload.
# julia --project=benchmark --startup-file=no --threads=1,0 benchmark/reloadphases.jl

function phase(operation, label; prepare=()->nothing, cleanup=identity, samples=64)
    state = prepare()
    operation(state)
    cleanup(state)
    benchmark = @benchmarkable $operation(state) setup=(state = $prepare()) teardown=($cleanup(state)) evals=1 samples=samples seconds=600 gctrial=false gcsample=false
    trial = BenchmarkTools.run(benchmark)
    @assert length(trial.times) == samples
    println("RELOAD_PHASE ", JSON3.write((; label, median_ns=median(trial.times), allocation_bytes=trial.memory, allocations=trial.allocs, samples, raw_ns=trial.times)))
end

const DEPENDENCY_SOURCE = "value() = 1\n"
const CHANGED_SOURCE = "value() = 2\n"
const ENTRY_SOURCE = "component(config) = Cordis.Component(; provisions=(:value,), effects=(Cordis.provide(:value, dependency.value()),))\n"
const OTHER_SOURCE = "component(config) = Cordis.Component(; provisions=(:other,), effects=(Cordis.provide(:other, 9),))\n"

function writefixture(directory)
    dependency = joinpath(directory, "dependency.jl")
    entry = joinpath(directory, "entry.jl")
    other = joinpath(directory, "other.jl")
    write(dependency, DEPENDENCY_SOURCE)
    write(entry, ENTRY_SOURCE)
    write(other, OTHER_SOURCE)
    (; directory, dependency, entry, other)
end

function fixture(policy; directory=mktempdir())
    files = writefixture(directory)
    I = Dict(files.entry => [files.dependency], files.dependency => String[], files.other => String[])
    L = Loader(I; configuremodule! = policy)
    (; files..., L, entries=(Entry(:entry, files.entry), Entry(:other, files.other)))
end

function loaded(policy)
    f = fixture(policy)
    reconcile!(f.L, f.entries)
    f
end

function changed(policy)
    f = loaded(policy)
    otherinstance = f.L.instances[:other]
    othermodule = f.L.cache[f.other]
    write(f.dependency, CHANGED_SOURCE)
    (; f..., otherinstance, othermodule)
end

function cleanupfixture(f)
    reconcile!(f.L, ())
    rm(f.directory; recursive=true)
end

function checkreload(f)
    @assert lookup(Context(f.L.runtime), :value) == 2
    @assert lookup(Context(f.L.runtime), :other) == 9
    @assert f.L.instances[:other] === f.otherinstance
    @assert f.L.cache[f.other] === f.othermodule
    cleanupfixture(f)
end

function fullpath(policy)
    mktempdir() do directory
        f = fixture(policy; directory)
        reconcile!(f.L, f.entries)
        context = Context(f.L.runtime)
        before = [lookup(context, :value), lookup(context, :other)]
        unchanged = f.L.instances[:other]
        write(f.dependency, CHANGED_SOURCE)
        stale = reload!(f.L, (f.dependency,))
        observation = vcat(before, length(stale), lookup(context, :value), lookup(context, :other), Int(f.L.instances[:other] == unchanged))
        reconcile!(f.L, ())
        observation
    end
end

function stage(f)
    B, X = classifymodules((f.dependency,), Set{String}(), f.L.imports)
    B, stale = detectstaleentries(values(f.L.entries), B, X, f.L.imports)
    E = filter(e -> !e.disabled, stale)
    cache = copy(f.L.cache)
    foreach(u -> delete!(cache, u), B)
    C = map(e -> Cordis.entrycomponent(f.L, cache, e), E)
    (; f..., E, C, cache)
end

function lifecycle!(f)
    Cordis.retireentries!(f.L, f.E)
    foreach((e, c) -> Cordis.instantiateentry!(f.L, e, c), f.E, f.C)
    settle!(f.L.runtime)
    f.L.cache = f.cache
end

# New modules for every measured sample; binding creation is outside include timing.
newmodule() = Module(gensym(:CordisSource))

function configuredmodule(policy)
    m = newmodule()
    policy(m)
    m
end

function includefixture(policy, source)
    f = fixture(policy)
    m = configuredmodule(policy)
    Core.eval(m, :(const Cordis = $Cordis))
    if source === :entry
        dependency = Cordis.loadmodule!(f.L, Dict{String,Module}(), f.dependency)
        Core.eval(m, :(const dependency = $dependency))
    end
    (; f..., m, path=getproperty(f, source))
end

function verifyrollback(policy, source)
    mktempdir() do directory
        f = fixture(policy; directory)
        reconcile!(f.L, f.entries)
        backup = f.L.cache
        previous = f.L.instances[:entry]
        unchanged = f.L.instances[:other]
        write(f.entry, source)
        aborted = try
            reload!(f.L, (f.entry,))
            false
        catch exception
            exception isa LoadError || exception isa ErrorException || rethrow()
            true
        end
        @assert aborted
        @assert f.L.cache === backup
        @assert f.L.instances[:other] === unchanged
        @assert lookup(Context(f.L.runtime), :value) == 1
        @assert lookup(Context(f.L.runtime), :other) == 9
        # Failed imports occur before retirement. Failed activation can recreate a fiber.
        source == "error(\"failed import\")\n" && @assert f.L.instances[:entry] === previous
        reconcile!(f.L, ())
    end
end

function baselinestale(entries, B, X, I)
    foldl(entries; init=(copy(B), ())) do (accepted, stale), entry
        R = reachablemodules(I, (entry.url,), X)
        isdisjoint(R, accepted) ? (accepted, stale) : (accepted ∪ R, (stale..., entry))
    end
end

# Selection bookkeeping only; precomputed closures deliberately exclude traversal.
function staleexpansion(entries, closures, B)
    accepted = copy(B)
    stale = Vector{eltype(entries)}()
    for (entry, R) in zip(entries, closures)
        isdisjoint(R, accepted) && continue
        union!(accepted, R)
        push!(stale, entry)
    end
    accepted, Tuple(stale)
end

function graphphases(entries, B, X, I, label; samples=64)
    expected = baselinestale(entries, B, X, I)
    closures = map(e -> reachablemodules(I, (e.url,), X), entries)
    @assert detectstaleentries(entries, B, X, I) == expected
    @assert staleexpansion(entries, closures, B) == expected
    @assert B == Set(["changed"]) || label == "A09 fixture"
    phase(_ -> baselinestale(entries, B, X, I), "$label selection.baseline"; samples)
    phase(_ -> detectstaleentries(entries, B, X, I), "$label selection.optimized"; samples)
    phase(_ -> staleexpansion(entries, closures, B), "$label selection.bookkeeping"; samples)
    phase("$label traversal"; prepare=()->(Set{String}(), String[]), samples) do (reachable, pending)
        foreach(e -> Cordis.reachablemodules!(reachable, pending, I, (e.url,), X), entries)
    end
end

function graphfixture(n)
    I = Dict{String,Vector{String}}("changed" => [], "shared" => [], "external" => ["changed"], "cyclea" => ["cycleb"], "cycleb" => ["cyclea"], "unrelated" => [])
    entries = NamedTuple[Entry(:early, "shared")]
    for i in 1:n
        name = "entry$i"
        I[name] = ["changed", "shared"]
        push!(entries, Entry(Symbol(name), name))
    end
    push!(entries, Entry(:late, "shared"), Entry(:external, "external"), Entry(:cycle, "cyclea"), Entry(:unrelated, "unrelated"))
    B, X = Set(["changed"]), Set(["external"])
    accepted = Set(vcat(["changed", "shared"], ["entry$i" for i in 1:n]))
    @assert detectstaleentries(entries, B, X, I) == (accepted, Tuple(entries[2:(n+2)]))
    entries, B, X, I
end

function policyphases(policy, label)
    @assert fullpath(policy) == [1, 9, 1, 2, 9, 1]
    verifyrollback(policy, "error(\"failed import\")\n")
    verifyrollback(policy, "component(config) = Cordis.Component(; provisions=(:value,), effects=((context -> error(\"failed activation\")),))\n")
    phase(_ -> fullpath(policy), "$label A09.end_to_end")
    phase(f -> reconcile!(f.L, f.entries), "$label initial_load"; prepare=()->fixture(policy), cleanup=cleanupfixture)
    phase(f -> reload!(f.L, (f.dependency,)), "$label reload_only"; prepare=()->changed(policy), cleanup=checkreload)
    phase(lifecycle!, "$label lifecycle_and_commit"; prepare=()->stage(changed(policy)), cleanup=checkreload)
    phase(_ -> newmodule(), "$label Module")
    phase(policy, "$label compiler_configuration"; prepare=newmodule)
    phase(m -> Core.eval(m, :(const Cordis = $Cordis)), "$label Core.eval.Cordis"; prepare=()->configuredmodule(policy))
    phase("$label Core.eval.dependency"; prepare=()->(configuredmodule(policy), newmodule())) do (m, dependency)
        Core.eval(m, :(const dependency = $dependency))
    end
    for source in (:dependency, :entry, :other)
        phase(f -> Base.include(f.m, f.path), "$label Base.include.$source"; prepare=()->includefixture(policy, source), cleanup=cleanupfixture)
    end
    phase(f -> Cordis.entrycomponent(f.L, f.L.cache, first(f.entries)), "$label cached_component_factory"; prepare=()->loaded(policy), cleanup=cleanupfixture)
    # Warm steady-state throughput: synthetic arithmetic kernel, not an A09 result.
    m = configuredmodule(policy)
    Core.eval(m, :(function kernel(n)
        result = 0
        for i in 1:n
            result += (i * i) % 97
        end
        result
    end))
    kernel = getfield(m, :kernel)
    @assert Base.invokelatest(kernel, 10_000) == sum(i -> (i*i) % 97, 1:10_000)
    phase(_ -> Base.invokelatest(kernel, 10_000), "$label warm_kernel")
end

println("RELOAD_ENV ", JSON3.write((; revision=strip(read(`git rev-parse HEAD`, String)), julia=string(VERSION), cpu=first(Sys.cpu_info()).model, threads=Threads.nthreads())))

phase(parent -> writefixture(mktempdir(parent)), "filesystem.setup"; prepare=mktempdir, cleanup=parent -> rm(parent; recursive=true))
phase(f -> write(f.dependency, CHANGED_SOURCE), "filesystem.change"; prepare=()->writefixture(mktempdir()), cleanup=f -> rm(f.directory; recursive=true))
phase(f -> rm(f.directory; recursive=true), "filesystem.cleanup"; prepare=()->writefixture(mktempdir()))

mktempdir() do directory
    f = fixture(identity; directory)
    reconcile!(f.L, f.entries)
    B, X = classifymodules((f.dependency,), Set{String}(), f.L.imports)
    accepted, _ = detectstaleentries(values(f.L.entries), B, X, f.L.imports)
    phase(_ -> classifymodules((f.dependency,), Set{String}(), f.L.imports), "A09 fixture classification")
    graphphases(collect(values(f.L.entries)), B, X, f.L.imports, "A09 fixture")
    phase(_ -> copy(f.L.cache), "A09 cache.copy")
    phase(cache -> foreach(u -> delete!(cache, u), accepted), "A09 cache.invalidate"; prepare=()->copy(f.L.cache))
    reconcile!(f.L, ())
end

for n in (8, 64, 256)
    graphphases(graphfixture(n)..., "$n entries"; samples=n == 256 ? 16 : 64)
end
for n in (3, 1024, 16384)
    cache = Dict("module$i" => Cordis for i in 1:n)
    phase(_ -> copy(cache), "cache.copy.$n")
end

policyphases(identity, "default_compilation")
policyphases(Cordis.latencymodule!, "minimum_compilation")
