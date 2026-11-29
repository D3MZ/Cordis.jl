using Cordis, BenchmarkTools, JSON3, Statistics

const inventory = JSON3.read(read(joinpath(@__DIR__, "features.json"), String))
const samples = 1000

component(id, events, value; dependencies=()) = Component(id, value; dependencies, load=(() -> push!(events, value),), unload=(() -> push!(events, -value),))
runconfig(configurations, publish=identity) = serve(map(configuration -> ((), () -> configuration), configurations), publish)

function lifecycle()
    events = Int[]
    instance = component(:instance, events, 1)
    runconfig(((instance,), ()))
    events
end

function independent()
    events = Int[]
    first = component(:first, events, 1)
    second = component(:second, events, 2)
    runconfig(((first,), (first, second), (second,), ()))
    events
end

function pending()
    events = Int[]
    states = Int[]
    provider = Component(:provider, 1)
    consumer = component(:consumer, events, 1; dependencies=(provider,))
    runconfig(((consumer,), (consumer, provider), (consumer,), ()), active -> push!(states, Int(any(instance -> instance.id === :consumer, active))))
    vcat(states, events)
end

function withdrawal()
    events = Int[]
    provider = component(:provider, events, 1)
    consumer = Component(:consumer, 2; dependencies=(provider,), load=(() -> push!(events, 2),), unload=(() -> push!(events, -2 * provider.service),))
    runconfig(((provider,), (provider, consumer), (consumer,), ()))
    events
end

function replacement()
    events = Int[]
    provider = Component(:provider, 1)
    consumer = component(:consumer, events, 1; dependencies=(provider,))
    following = Component(:replacement, 1)
    nextconsumer = component(:nextconsumer, events, 1; dependencies=(following,))
    runconfig(((provider,), (provider, consumer), (consumer,), (following, nextconsumer), ()))
    events
end

function effects()
    events = Int[]
    instance = Component(:effects, events; load=(() -> push!(events, 1), () -> push!(events, 2)), unload=(() -> push!(events, -2), () -> push!(events, -1)))
    runconfig(((instance,), ()))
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
