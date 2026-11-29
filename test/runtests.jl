using Cordis
using Test

@testset "Composition" begin
    events = Tuple{Symbol,Symbol}[]
    component(id; dependencies=()) = Component(id, id; dependencies, load=(() -> push!(events, (:load, id)),), unload=(() -> push!(events, (:unload, id)),))

    memory = component(:memory)
    agent = component(:agent; dependencies=(memory,))
    independent = component(:independent)

    plan = reconcile((), (agent, memory, independent))
    @test map(component -> component.id, plan.active) == (:memory, :independent, :agent)
    @test isempty(events)
    foreach(operation -> operation(), plan.operations)
    @test events == [(:load, :memory), (:load, :independent), (:load, :agent)]

    unchanged = reconcile(plan.active, (independent, agent, memory))
    @test isempty(unchanged.operations)

    removed = reconcile(plan.active, (agent, independent))
    @test map(component -> component.id, removed.active) == (:independent,)
    foreach(operation -> operation(), removed.operations)
    @test events[end-1:end] == [(:unload, :agent), (:unload, :memory)]

    replacement = component(:memory2)
    consumer = component(:agent2; dependencies=(replacement,))
    replaced = reconcile(plan.active, (consumer, independent, replacement))
    @test map(component -> component.id, replaced.active) == (:independent, :memory2, :agent2)
    foreach(operation -> operation(), replaced.operations)
    @test events[end-3:end] == [(:unload, :agent), (:unload, :memory), (:load, :memory2), (:load, :agent2)]
end

@testset "Lifecycle and discovery" begin
    events = Symbol[]
    snapshots = Tuple[]
    memory = Component(:memory, Base; load=(() -> push!(events, :load),), unload=(() -> push!(events, :unload), () -> push!(events, :cleanup)))

    updates = Channel{Tuple{Tuple,Function}}(0)
    worker = @async serve(updates, active -> push!(snapshots, active))
    bind(updates, worker)

    put!(updates, ((), () -> (memory,)))
    put!(updates, ((), () -> ()))
    close(updates)

    @test fetch(worker) == ()
    @test events == [:load, :unload, :cleanup]
    @test snapshots == [(memory,), ()]
    @test :sin ∈ names(only(first(snapshots)).service)
end

@testset "Source evaluation" begin
    mktemp() do path, file
        write(file, "cordis_test_configuration() = ()\n")
        close(file)
        @test serve((((path,), () -> Cordis.cordis_test_configuration()),)) == ()
    end
end

@testset "Native exception propagation" begin
    events = Symbol[]
    component = Component(:failure, :failure; load=(() -> error("effect failed"), () -> push!(events, :unreachable)))
    @test_throws ErrorException serve((((), () -> (component,)),))
    @test isempty(events)
end
