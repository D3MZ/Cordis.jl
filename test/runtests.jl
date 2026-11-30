using Cordis
using Test

@testset "Effect algebra — Definitions 1–18" begin
    f(γ) = 2γ
    g(γ) = γ ÷ 2
    e₁(γ) = (f(γ), g)
    e₂(γ) = (γ + 3, δ -> δ - 3)
    γ₀ = 5
    γₙ, φ = effectiter(γ₀, (e₁, e₂))
    @test γₙ == 13
    @test recover((γₙ, φ)) == (γ₀, identity)
    @test recover((e₂ ⋄ e₁)(γ₀)) == (γ₀, identity)
    @test recover(track(f, g)(η(γ₀))) == (γ₀, identity)
    forward, inverse = twisted((first ∘ e₂, δ -> δ - 3), (f, g))
    @test inverse(forward(γ₀)) == γ₀
    Δ, h = effect(e₁)(η(γ₀))
    @test first(h(Δ)) == γ₀
    @test recover(h(Δ)) == (γ₀, identity)
    @test effectiter(γ₀, ()) == η(γ₀)

    square(γ) = (γ^2, _ -> γ)
    @test recover(effectiter(7, (square,))) == η(7)

    i₂(γ) = (γ + 3, δ -> δ - 3, nothing)
    i₁(γ) = (2γ, δ -> δ ÷ 2, i₂)
    @test recover(effectiter(γ₀, i₁)) == η(γ₀)
    @test first(effectiter(γ₀, i₁)) == 13
    armed = Ref(true)
    interrupted(γ) = (armed[] = false; i₁(γ))
    @test first(effectiter(γ₀, interrupted; guard=() -> armed[])) == 10
    @test recover(effectiter(γ₀, interrupted; guard=() -> true)) == η(γ₀)
end

@testset "Coeffects — Definitions 19–33" begin
    σ = Dict(:a => 1)
    σ′ = Dict(:a => 1, :b => 2)
    @test satisfies(σ′, (:a, :b))
    @test classifychange(σ, σ′, (:b,)) == 1
    @test classifychange(σ′, σ, (:b,)) == -1
    @test classifychange(σ, σ′, (:a,)) == 0
    @test equivalent(σ, σ′, (:a,))
    @test !equivalent(σ, σ′, (:a, :b))
end

@testset "Lifecycle — Algorithms 2–5, Theorems 68–71" begin
    R = Runtime()
    γ = Context(R)
    events = Int[]
    provider = Component(; p=(:memory,), e=(provide(:memory, 1), γ -> (push!(events, 1); (γ, δ -> (push!(events, -1); δ)))))
    consumer = Component(; d=(:memory,), e=(γ -> (push!(events, 2 * resolve(γ, :memory)); (γ, δ -> (push!(events, -2 * resolve(δ, :memory)); δ))),))
    m = insert!(γ, consumer; n=:consumer)
    settle!(R)
    @test R.F[m].θ === Inactive
    @test quiet(R)
    n = insert!(γ, provider; n=:provider)
    settle!(R)
    @test events == [1, 2]
    @test lookup(γ, :memory) == 1
    @test precedence(R.F[n], R.F[m])
    @test support(R) == Set(f.n for f in active(R))
    @test relied(R, n)
    @test m ∈ notify!(γ, (:memory,))

    retire!(R, n)
    settle!(R)
    @test events == [1, 2, -2, -1]
    @test R.F[m].θ === Inactive
    @test !haskey(R.F, n)
    @test_throws KeyError lookup(γ, :memory)

    n′ = insert!(γ, provider; n=:replacement)
    settle!(R)
    @test R.F[m].ω[:memory].n == n′
    @test events == [1, 2, -2, -1, 1, 2]
    retire!(R, m)
    retire!(R, n′)
    settle!(R)
    @test isempty(R.F)
    @test events == [1, 2, -2, -1, 1, 2, -2, -1]
end

@testset "Independent shared effects — Definitions 42–47" begin
    R = Runtime()
    γ = Context(R)
    n = insert!(γ, Component(; p=(:routes,), e=(provide(:routes, Set{Symbol}()),)))
    a(x) = v -> (union(v, (x,)), δ -> setdiff(δ, (x,)), x)
    component(x) = Component(; d=(:routes,), e=(γ -> begin
        δ, g, outcome = operate(γ, :routes, a, x)
        @test outcome == x
        (δ, g)
    end,))
    m = insert!(γ, component(:left))
    k = insert!(γ, component(:right))
    settle!(R)
    @test lookup(γ, :routes) == Set((:left, :right))
    retire!(R, m)
    settle!(R)
    @test lookup(γ, :routes) == Set((:right,))
    retire!(R, k)
    settle!(R)
    @test isempty(lookup(γ, :routes))
    retire!(R, n)
    settle!(R)
    @test isempty(R.F)
end

@testset "Hierarchy and access — Algorithms 4, 6" begin
    R = Runtime()
    γ = Context(R)
    n = insert!(γ, Component(; p=(:x,), e=(provide(:x, 4),)))
    results = Int[]
    child = Component(; e=(γ -> (push!(results, resolve(γ, :x)); η(γ)),))
    parent = Component(; d=(:x,), e=(γ -> begin
        δ, g, _ = use(γ, child; n=:child)
        (δ, g)
    end,))
    m = insert!(γ, parent; n=:parent)
    settle!(R)
    @test results == [4]
    @test R.F[:child].π == m
    @test support(R) == Set(f.n for f in active(R))
    @test_throws KeyError resolve(isolate(R.F[:child].γ, :x, :x), :x)
    @test_throws KeyError resolve(R.F[:child].γ, :undeclared)
    retire!(R, m)
    settle!(R)
    @test !haskey(R.F, :child)
    @test !haskey(R.F, m)
    @test lookup(γ, :x) == 4
    retire!(R, n)
    settle!(R)
end

@testset "Isolation and interception — Algorithms 2, 3, 7" begin
    R = Runtime()
    γ = Context(R)
    left = isolate(γ, :x, :left)
    right = isolate(γ, :x, :right)
    outside = isolate(γ, :x, :left)
    provider(v) = Component(; p=(:x,), e=(provide(:x, v; ψ=(v, μ) -> v + get(μ, :offset, 0)),))
    n = insert!(left, provider(1))
    k = insert!(right, provider(2))
    observed = Int[]
    c = Component(; d=(x=(offset=2,),), e=(γ -> (push!(observed, resolve(γ, :x)); η(γ)),))
    m = insert!(intercept(left, :x, (offset=3,)), c)
    q = insert!(outside, Component(; d=(:x,)))
    settle!(R)
    @test observed == [4]
    @test lookup(left, :x) == 1
    @test lookup(right, :x) == 2
    @test R.F[q].θ === Active
    binding = R.F[m].ω[:x]
    change = patchisolation!(left, Dict(:x => :moved))
    settle!(R)
    @test :x ∈ change.keys
    @test q ∈ change.affected
    @test R.F[q].θ === Inactive
    @test R.F[m].ω[:x] === binding
    @test observed == [4]
    @test lookup(left, :x) == 1
    @test_throws ArgumentError patchisolation!(left, Dict(:x => :right))
    @test lookup(left, :x) == 1
    foreach(f -> retire!(R, f.n), collect(values(R.F)))
    settle!(R)
    @test isempty(R.F)
end

@testset "Effect groups, selective disposal, failure and diversion — Algorithm 1, §4.4" begin
    R = Runtime()
    γ = Context(R)
    events = Int[]
    stage(value) = γ -> (push!(events, value); (γ, δ -> (push!(events, -value); δ)))
    n = insert!(γ, Component())
    settle!(R)
    dispose = effect!(R.F[n].γ, (stage(1), stage(2)))
    dispose(R.F[n].γ)
    dispose(R.F[n].γ)
    retire!(R, n)
    settle!(R)
    @test events == [1, 2, -2, -1]

    empty!(events)
    failure = insert!(γ, Component(; e=(stage(1), γ -> error("failed"), stage(2))))
    settle!(R)
    @test R.F[failure].θ === Failed
    @test R.F[failure].failure.ex isa ErrorException
    @test events == [1, -1]
    @test quiet(R)
    settle!(R)
    @test events == [1, -1]
    retire!(R, failure)
    settle!(R)

    empty!(events)
    asyncstage(γ) = @async begin
        push!(events, 1)
        retire!(R, :diverted)
        yield()
        (γ, δ -> (push!(events, -1); δ))
    end
    insert!(γ, Component(; e=(asyncstage, stage(2))); n=:diverted)
    settle!(R)
    @test events == [1, -1]
    @test !haskey(R.F, :diverted)
end

@testset "Module graph — Algorithms 8–9" begin
    I = Dict(:changed => (:dependent, :leaf), :dependent => (:changed,), :leaf => (:external,), :app => (:dependent,), :external => (), :other => ())
    B, X = classify((:changed,), (:external,), I)
    @test B == Set((:changed, :dependent))
    @test X == Set((:external, :leaf))
    @test reach(I, (:app,), X) == Set((:app, :dependent, :changed))
    B, S = detect(((url=:app,), (url=:other,)), B, X, I)
    @test B == Set((:changed, :dependent, :app))
    @test S == ((url=:app,),)
    @test classify((:changed,), (), Dict(:changed => (:a,), :a => (:b,), :b => (:a,))) == (Set((:changed,)), Set((:a, :b)))
end

@testset "Configuration and transactional module reload — Algorithm 10" begin
    mktempdir() do directory
        dependency = joinpath(directory, "dependency.jl")
        entry = joinpath(directory, "entry.jl")
        write(dependency, "value() = 1\n")
        write(entry, "component(config) = Cordis.Component(; p=(:value,), e=(Cordis.provide(:value, dependency.value() + config),))\n")
        I = Dict(entry => [dependency], dependency => String[])
        L = Loader(I)
        descriptor = Entry(:entry, entry, 2)
        γ = Context(L.runtime)
        reconcile!(L, (descriptor,))
        @test lookup(γ, :value) == 3
        old = L.cache[entry]
        n = L.instances[:entry]
        reconcile!(L, (descriptor,))
        @test L.instances[:entry] == n

        write(dependency, "value() = 5\n")
        @test reload!(L, (dependency,)) == (descriptor,)
        @test lookup(γ, :value) == 7
        @test L.cache[entry] !== old
        @test L.instances[:entry] != n
        committed = L.cache[entry]
        n = L.instances[:entry]

        write(dependency, "error(\"broken module\")\n")
        @test_throws LoadError reload!(L, (dependency,))
        @test L.cache[entry] === committed
        @test L.instances[:entry] == n
        @test lookup(γ, :value) == 7

        write(entry, "component(config) = Cordis.Component(; p=(:value,), e=(γ -> error(\"activation failed\"),))\n")
        write(dependency, "value() = 5\n")
        @test_throws ErrorException reload!(L, (entry,))
        @test L.cache[entry] === committed
        @test lookup(γ, :value) == 7

        reconcile!(L, (Entry(:entry, entry, 3),))
        @test lookup(γ, :value) == 8
        reconcile!(L, (Entry(:entry, entry, 3; disabled=true),))
        @test isempty(L.runtime.F)
        reconcile!(L, ())
        @test isempty(L.entries)
    end
end

@testset "Native task/channel orchestration" begin
    R = Runtime()
    snapshots = Vector{Symbol}[]
    updates = Channel{Function}(0)
    worker = @async serve(R, updates, F -> push!(snapshots, map(f -> f.n, F)))
    bind(updates, worker)
    put!(updates, R -> insert!(Context(R), Component(); n=:instance))
    put!(updates, R -> retire!(R, :instance))
    close(updates)
    @test fetch(worker) === R
    @test snapshots == [[:instance], Symbol[]]
end
