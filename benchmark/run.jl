using Cordis, BenchmarkTools, JSON3, Statistics

const inventory = JSON3.read(read(joinpath(@__DIR__, "features.json"), String))
const samples = 1000

effectstage(events, value, inverse=γ -> -value) = γ -> begin
    push!(events, value)
    (γ, δ -> (push!(events, inverse(δ)); δ))
end

function lifecycle()
    R = Runtime()
    events = Int[]
    n = insert!(Context(R), Component(; e=(effectstage(events, 1),)))
    settle!(R)
    retire!(R, n)
    settle!(R)
    events
end

function independent()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    n = insert!(γ, Component(; e=(effectstage(events, 1),)))
    settle!(R)
    m = insert!(γ, Component(; e=(effectstage(events, 2),)))
    settle!(R)
    retire!(R, n)
    settle!(R)
    retire!(R, m)
    settle!(R)
    events
end

function pending()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    states = Int[]
    m = insert!(γ, Component(; d=(:value,), e=(effectstage(events, 1),)))
    settle!(R)
    push!(states, Int(R.F[m].θ === Active))
    n = insert!(γ, Component(; p=(:value,), e=(provide(:value, 1),)))
    settle!(R)
    push!(states, Int(R.F[m].θ === Active))
    retire!(R, n)
    settle!(R)
    push!(states, Int(R.F[m].θ === Active))
    retire!(R, m)
    settle!(R)
    push!(states, Int(haskey(R.F, m)))
    vcat(states, events)
end

function withdrawal()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    n = insert!(γ, Component(; p=(:value,), e=(effectstage(events, 1), provide(:value, 1))))
    settle!(R)
    m = insert!(γ, Component(; d=(:value,), e=(effectstage(events, 2, γ -> -2 * resolve(γ, :value)),)))
    settle!(R)
    retire!(R, n)
    settle!(R)
    retire!(R, m)
    settle!(R)
    events
end

function replacement()
    R = Runtime()
    γ = Context(R)
    events = Int[]
    provider = Component(; p=(:value,), e=(provide(:value, 1),))
    n = insert!(γ, provider)
    settle!(R)
    m = insert!(γ, Component(; d=(:value,), e=(effectstage(events, 1),)))
    settle!(R)
    retire!(R, n)
    settle!(R)
    n′ = insert!(γ, provider)
    settle!(R)
    retire!(R, n′)
    settle!(R)
    retire!(R, m)
    settle!(R)
    events
end

function effects()
    R = Runtime()
    events = Int[]
    n = insert!(Context(R), Component(; e=(effectstage(events, 1), effectstage(events, 2))))
    settle!(R)
    retire!(R, n)
    settle!(R)
    events
end

function measure(callback, expected)
    observation = callback()
    @assert observation == expected
    benchmark = @benchmarkable $callback() evals=1 samples=samples seconds=120 gctrial=false gcsample=false
    trial = BenchmarkTools.run(benchmark)
    @assert length(trial.times) == samples
    (observation=observation, timing=(median_ns=median(trial.times), raw_ns=trial.times, samples=samples, target_samples=samples, allocation_bytes=trial.memory, allocations=trial.allocs))
end

rows = Dict(String(feature.id) => measure(callback, collect(feature.expected)) for (feature, callback) in zip(inventory.features, (lifecycle, independent, pending, withdrawal, replacement, effects)))
report = (revision=strip(read(`git rev-parse HEAD`, String)), version=string(VERSION), cpu=first(Sys.cpu_info()).model, threads=Threads.nthreads(), features=rows)
mkpath(joinpath(@__DIR__, "results"))
write(joinpath(@__DIR__, "results", "julia.json"), JSON3.write(report))
