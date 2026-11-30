using Cordis
using Test

@testset "Effect algebra (§3.1)" begin
    e₁(γ) = (2γ, δ -> δ ÷ 2)
    e₂(γ) = (γ + 3, δ -> δ - 3)

    γ₀ = 5
    γ₁, g₁ = e₁(γ₀)
    @test g₁(γ₁) == γ₀

    γ₂, φ = effectiter(γ₀, (e₁, e₂))
    @test γ₂ == 13
    @test φ(γ₂) == γ₀
    @test recover((γ₂, φ)) == (γ₀, identity)

    δ, g = (e₂ ⋄ e₁)(γ₀)
    @test δ == γ₂
    @test g(δ) == γ₀
    @test effectiter(γ₀, ()) == (γ₀, identity)

    e(γ) = (γ^2, _ -> γ)
    for γ in (3, 5)
        δ, g = effectiter(γ, (e,))
        @test δ == γ^2
        @test g(δ) == γ
    end
end

@testset "Independent effects (§3.4)" begin
    component(id) = Component(id, id; effects=(γ -> (union(γ, (id,)), δ -> setdiff(δ, (id,))),))
    left = component(:left)
    right = component(:right)

    γ, A = transition((Set{Symbol}(), ()), (left, right))
    @test γ == Set((:left, :right))
    @test map(c -> c.id, A) == (:left, :right)

    γ, A = transition((γ, A), (right,))
    @test γ == Set((:right,))
    γ, A = transition((γ, A), ())
    @test isempty(γ)
    @test isempty(A)
end

@testset "Composition (§4.2–4.3)" begin
    events = Tuple{Symbol,Symbol}[]
    component(id; dependencies=()) = Component(id, id; dependencies, effects=(γ -> begin
        push!(events, (:load, id))
        (γ, δ -> (push!(events, (:unload, id)); δ))
    end,))

    memory = component(:memory)
    agent = component(:agent; dependencies=(memory,))
    independent = component(:independent)

    plan = reconcile((), (agent, memory, independent))
    @test map(c -> c.id, plan.active) == (:memory, :independent, :agent)
    @test isempty(events)

    state = transition(((), ()), (agent, memory, independent))
    @test events == [(:load, :memory), (:load, :independent), (:load, :agent)]

    unchanged = reconcile(last(state), (independent, agent, memory))
    @test isempty(unchanged.removed)
    @test isempty(unchanged.added)
    @test transition(state, (independent, agent, memory)) == state
    @test length(events) == 3

    removed = transition(state, (agent, independent))
    @test map(c -> c.id, last(removed)) == (:independent,)
    @test events[end-1:end] == [(:unload, :agent), (:unload, :memory)]

    state = transition(removed, (agent, memory, independent))
    replacement = component(:memory2)
    consumer = component(:agent2; dependencies=(replacement,))
    replaced = transition(state, (consumer, independent, replacement))
    @test map(c -> c.id, last(replaced)) == (:independent, :memory2, :agent2)
    @test events[end-3:end] == [(:unload, :agent), (:unload, :memory), (:load, :memory2), (:load, :agent2)]
end

@testset "Lifecycle and discovery" begin
    events = Symbol[]
    snapshots = Tuple[]
    e₁(γ) = (push!(events, :load); (γ, δ -> (push!(events, :cleanup); δ)))
    e₂(γ) = (γ, δ -> (push!(events, :unload); δ))
    memory = Component(:memory, Base; effects=(e₁, e₂))

    updates = Channel{Tuple{Tuple,Function}}(0)
    worker = @async serve(updates, active -> push!(snapshots, active))
    bind(updates, worker)

    put!(updates, ((), () -> (memory,)))
    put!(updates, ((), () -> ()))
    close(updates)

    @test fetch(worker) == ()
    @test events == [:load, :unload, :cleanup]
    @test map(active -> map(c -> c.id, active), snapshots) == [(:memory,), ()]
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
    e₁(γ) = (push!(events, :load); (γ, δ -> (push!(events, :undo); δ)))
    e₂(γ) = error("effect failed")
    e₃(γ) = (push!(events, :unreachable); (γ, identity))
    component = Component(:failure, :failure; effects=(e₁, e₂, e₃))
    @test_throws ErrorException serve((((), () -> (component,)),))
    @test events == [:load]
end
