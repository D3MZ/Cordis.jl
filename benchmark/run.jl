using Cordis, BenchmarkTools, JSON3, Statistics

const inventory = JSON3.read(read(joinpath(@__DIR__, "features.json"), String))

effectstage(events, value, inverse=γ -> -value) = γ -> (push!(events, value); (γ, δ -> (push!(events, inverse(δ)); δ)))
provider(k, v) = Component(; provisions=(k,), effects=(provide(k, v),))
install(γ, c; id=gensym(:fiber)) = (insert!(γ, c; id); settle!(γ.runtime); id)
remove(R, n) = (retire!(R, n); settle!(R))
running(R, n) = Int(R.fibers[n].phase === Active)

function tracking()
    R = Runtime()
    n = install(Context(R), Component())
    events = Int[]
    γ = R.fibers[n].context
    dispose = effect!(γ, (effectstage(events, 1), effectstage(events, 2)))
    dispose(γ)
    dispose(γ)
    remove(R, n)
    events
end

function coeffects()
    R = Runtime()
    γ = Context(R)
    n = install(γ, provider(:value, 7))
    value = lookup(γ, :value)
    remove(R, n)
    [value, Int(!haskey(Cordis.activebindings(R), (:value, :value)))]
end

function notification()
    R = Runtime()
    γ = Context(R)
    left, right = isolate(γ, :value, :left), isolate(γ, :value, :right)
    events, states = Int[], Int[]
    m = install(left, Component(; dependencies=(:value,), effects=(effectstage(events, 1),)))
    q = install(right, Component(; dependencies=(:value,)))
    append!(states, (running(R, m), running(R, q)))
    n = install(left, provider(:value, 1))
    append!(states, (running(R, m), running(R, q)))
    remove(R, n)
    append!(states, (running(R, m), running(R, q)))
    remove(R, m)
    remove(R, q)
    vcat(states, events)
end

function instantiation()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    child = Component(; effects=(effectstage(events, 1),))
    parent = Component(; effects=(γ -> begin
        δ, g, _ = use(γ, child; id=:child)
        (δ, g)
    end,))
    n = install(γ, parent)
    started = running(R, :child)
    remove(R, n)
    vcat(started, events)
end

function lifecycle()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    p = Component(; provisions=(:value,), effects=(effectstage(events, 1), provide(:value, 1)))
    n = install(γ, p)
    m = install(γ, Component(; dependencies=(:value,), effects=(effectstage(events, 2, γ -> -2 * resolve(γ, :value)),)))
    remove(R, n)
    n′ = install(γ, p)
    remove(R, n′)
    remove(R, m)
    events
end

function access()
    R = Runtime()
    γ = Context(R)
    n = install(γ, provider(:value, 4))
    events = Int[]
    child = Component(; effects=(γ -> (push!(events, resolve(γ, :value)); η(γ)),))
    parent = Component(; dependencies=(:value,), effects=(γ -> begin
        push!(events, resolve(γ, :value))
        δ, g, _ = use(γ, child)
        (δ, g)
    end,))
    m = install(γ, parent)
    remove(R, m)
    remove(R, n)
    events
end

function migration()
    R = Runtime()
    γ = Context(R)
    entry = isolate(γ, :value, :old)
    n = install(entry, provider(:value, 1))
    m = install(entry, Component(; dependencies=(:value,)))
    q = install(isolate(γ, :value, :old), Component(; dependencies=(:value,)))
    k = install(isolate(γ, :value, :new), Component(; dependencies=(:value,)))
    binding = R.fibers[m].committed[:value]
    reassignrealms!(entry, Dict(:value => :new))
    settle!(R)
    observation = [lookup(entry, :value), running(R, m), running(R, q), running(R, k), Int(R.fibers[m].committed[:value] === binding)]
    foreach(f -> retire!(R, f.id), collect(values(R.fibers)))
    settle!(R)
    observation
end

function classification()
    I = Dict("changed" => ("dependent", "leaf"), "dependent" => ("changed",), "leaf" => ("external",), "external" => ())
    B, X = classifymodules(("changed",), ("external",), I)
    [length(B), length(X), Int("changed" ∈ B), Int("dependent" ∈ B), Int("leaf" ∈ X), Int("external" ∈ X)]
end

function staleselection()
    mktempdir() do directory
        dependency = joinpath(directory, "dependency.jl")
        entry = joinpath(directory, "entry.jl")
        other = joinpath(directory, "other.jl")
        write(dependency, "value() = 1\n")
        write(entry, "component(config) = Cordis.Component(; provisions=(:value,), effects=(Cordis.provide(:value, dependency.value()),))\n")
        write(other, "component(config) = Cordis.Component(; provisions=(:other,), effects=(Cordis.provide(:other, 9),))\n")
        I = Dict(entry => [dependency], dependency => String[], other => String[])
        L = Loader(I)
        γ = Context(L.runtime)
        reconcile!(L, (Entry(:entry, entry), Entry(:other, other)))
        before = [lookup(γ, :value), lookup(γ, :other)]
        unchanged = L.instances[:other]
        write(dependency, "value() = 2\n")
        stale = reload!(L, (dependency,))
        observation = vcat(before, length(stale), lookup(γ, :value), lookup(γ, :other), Int(L.instances[:other] == unchanged))
        reconcile!(L, ())
        observation
    end
end

function transaction()
    mktempdir() do directory
        entry = joinpath(directory, "entry.jl")
        source(value) = "component(config) = Cordis.Component(; provisions=(:value,), effects=(Cordis.provide(:value, $value),))\n"
        write(entry, source(1))
        L = Loader(Dict(entry => String[]))
        γ = Context(L.runtime)
        reconcile!(L, (Entry(:entry, entry),))
        before = lookup(γ, :value)
        write(entry, source(2))
        reload!(L, (entry,))
        after = lookup(γ, :value)
        committed = L.cache[entry]
        n = L.instances[:entry]
        write(entry, "error(\"failed import\")\n")
        aborted = try
            reload!(L, (entry,))
            0
        catch exception
            exception isa LoadError || rethrow()
            1
        end
        observation = [before, after, aborted, lookup(γ, :value), Int(L.cache[entry] === committed && L.instances[:entry] == n)]
        reconcile!(L, ())
        observation
    end
end

function measure(callback, expected, count)
    observation = callback()
    @assert observation == expected (observation, expected)
    for _ in 1:(count == 1000 ? 1000 : 4)
        @assert callback() == expected
    end
    benchmark = @benchmarkable $callback() evals=1 samples=count seconds=600 gctrial=false gcsample=false
    trial = BenchmarkTools.run(benchmark)
    @assert length(trial.times) == count
    @assert callback() == expected
    (observation=observation, timing=(median_ns=median(trial.times), raw_ns=trial.times, samples=count, target_samples=count, allocation_bytes=trial.memory, allocations=trial.allocs))
end

callbacks = (tracking, coeffects, notification, instantiation, lifecycle, access, migration, classification, staleselection, transaction)
rows = Dict{String,Any}()
for (feature, callback) in zip(inventory.features, callbacks)
    row = measure(callback, collect(feature.expected), Int(feature.samples))
    rows[String(feature.id)] = row
    println(feature.id, " ", row.timing.median_ns)
end
report = (revision=strip(read(`git rev-parse HEAD`, String)), version=string(VERSION), cpu=first(Sys.cpu_info()).model, threads=Threads.nthreads(), features=rows)
mkpath(joinpath(@__DIR__, "results"))
write(joinpath(@__DIR__, "results", "julia.json"), JSON3.write(report))

include("graphcomparison.jl")
