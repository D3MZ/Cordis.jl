using Cordis, Test

install(γ, id; kwargs...) = insert!(γ, Component(; kwargs...); id)
stage(events, label) = γ -> begin
    push!(events, label)
    γ, δ -> (push!(events, Symbol(:undo_, label)); δ)
end

@testset "Lifecycle priority and recoveries" begin
    R = Runtime()
    γ = Context(R)
    trace = Symbol[]
    a = install(γ, :a; effects=(stage(trace, :a1), stage(trace, :a2)))
    b = install(γ, :b; effects=(stage(trace, :b),))
    @test step!(R)
    @test R.fibers[a].phase === Reloading
    @test R.fibers[b].phase === Inactive
    @test step!(R)
    @test trace == [:a1]
    retire!(R, a)
    @test step!(R)
    @test R.fibers[a].phase === Unloading
    @test step!(R)
    @test trace == [:a1, :undo_a1]
    settle!(R)
    @test collect(keys(R.fibers)) == [:b]
    @test trace == [:a1, :undo_a1, :b]

    # Failure must preserve and replay every inverse that already landed.
    f = install(γ, :f; effects=(stage(trace, :f1), stage(trace, :f2), _ -> error("activation failed")))
    settle!(R)
    @test R.fibers[f].phase === Failed
    @test trace[end-3:end] == [:f1, :f2, :undo_f2, :undo_f1]
    @test isquiescent(R)
    @test !step!(R)
end

@testset "Reusable recovery and committed dependency identity" begin
    R = Runtime()
    γ = Context(R)
    trace = Any[]
    consumer = γ -> begin
        push!(trace, resolve(γ, :value))
        γ, δ -> (push!(trace, (:released, resolve(δ, :value))); δ)
    end
    c = install(γ, :consumer; dependencies=(:value,), effects=(consumer, stage(trace, :extra)))
    settle!(R)
    @test R.fibers[c].phase === Inactive
    for value in (11, 12)
        p = install(γ, :provider; provisions=(:value,), effects=(provide(:value, value), stage(trace, :provider)))
        settle!(R)
        @test lookup(γ, :value) == value
        @test R.fibers[c].phase === Active
        retire!(R, p)
        settle!(R)
        @test trace[end-5:end] == [:provider, value, :extra, :undo_extra, (:released, value), :undo_provider]
        @test R.fibers[c].phase === Inactive
        @test_throws KeyError lookup(γ, :value)
    end
end

@testset "In-memory component reconciliation" begin
    R = Runtime()
    γ = Context(R)
    trace = Symbol[]
    provider(id, value) = Component(; provisions=(id,), effects=(provide(id, value), stage(trace, id)))
    empty = (;)
    stable = [2]
    original = (replace=[1], keep=stable, remove=[3])
    desired = (keep=stable, replace=[1], add=[4])
    reconcile!(provider, γ, empty, original)
    keep, replace = R.fibers[:keep], R.fibers[:replace]
    @test lookup(γ, :replace) === original.replace
    @test reconcile!(provider, γ, original, (keep=stable, replace=original.replace, remove=original.remove)) == (removed=(), added=())
    @test trace == [:replace, :keep, :remove]

    badfactory(id, value) = id === :add ? error("build failed") : provider(id, value)
    @test_throws ErrorException reconcile!(badfactory, γ, original, desired; same=(===))
    @test R.fibers[:replace] === replace
    @test lookup(γ, :remove) === original.remove

    changes = reconcile!(provider, γ, original, desired; same=(===))
    @test map(first, changes.removed) == (:replace, :remove)
    @test map(first, changes.added) == (:replace, :add)
    @test trace[4:end] == [:undo_replace, :undo_remove, :replace, :add]
    @test R.fibers[:keep] === keep
    @test R.fibers[:replace] !== replace
    @test lookup(γ, :replace) === desired.replace
    @test lookup(γ, :add) === desired.add
    @test_throws KeyError lookup(γ, :remove)
    reconcile!(provider, γ, desired, empty)
    @test isempty(active(R))
end

worldage_probe() = :old

@testset "Latest-world stages and Task continuations" begin
    R = Runtime()
    γ = Context(R)
    trace = Symbol[]
    next = δ -> begin
        push!(trace, worldage_probe())
        δ, κ -> (push!(trace, worldage_probe()); κ), nothing
    end
    firststage = δ -> @async begin
        Core.eval(@__MODULE__, :(worldage_probe() = :new))
        δ, κ -> (@async begin push!(trace, :async_inverse); κ end), next
    end
    n = install(γ, :async; effects=firststage)
    settle!(R)
    @test R.fibers[n].phase === Active
    @test trace == [:new]
    ctx = R.fibers[n].context
    dispose = effect!(ctx, (stage(trace, :one), stage(trace, :two)))
    @test dispose(ctx) === ctx
    @test dispose(ctx) === ctx
    retire!(R, n)
    settle!(R)
    @test trace == [:new, :one, :two, :undo_two, :undo_one, :new, :async_inverse]
end

@testset "Realm collisions, metadata and isolation boundaries" begin
    R = Runtime()
    root = Context(R)
    left, right = isolate(root, :value, :left), isolate(root, :value, :right)
    combine = (a, b) -> a * b
    p = install(left, :left; provisions=(:value,), effects=(provide(:value, 7; ψ=*, combine, ε=1),))
    q = install(right, :right; provisions=(:value,), effects=(provide(:value, 13),))
    c = install(intercept(left, :value, 2), :consumer; dependencies=(value=3,))
    @test_throws ArgumentError install(left, :conflict; provisions=(:value,))
    @test_throws ArgumentError install(root, :repeat; provisions=(:x, :x))
    settle!(R)
    ctx = R.fibers[c].context
    @test resolve(ctx, :value) == 42
    @test_throws KeyError resolve(isolate(ctx, :value, :left), :value)
    @test_throws ArgumentError reassignrealms!(left, (value=:right,))
    @test lookup(left, :value) == 7
    binding = R.fibers[c].committed[:value]
    @test reassignrealms!(left, (value=:third,)).keys == Set([:value])
    settle!(R)
    @test R.fibers[c].committed[:value] === binding
    @test lookup(right, :value) == 13
    @test isempty(reassignrealms!(left, (value=:third,)).keys)
    retire!(R, p)
    retire!(R, q)
    settle!(R)
    @test R.fibers[c].phase === Inactive
end

function referenceclassification(stashed, externals, graph)
    accepted, declined = Set(stashed), Set(externals)
    pool = Set{Symbol}()
    pending = Symbol[v for u in accepted for v in graph[u]]
    while !isempty(pending)
        u = pop!(pending)
        (u in accepted || u in declined || u in pool) && continue
        push!(pool, u)
        append!(pending, graph[u])
    end
    while true
        next = Set(u for u in pool if any(v -> v in accepted, graph[u]))
        isempty(next) && return (accepted, declined ∪ pool)
        union!(accepted, next)
        setdiff!(pool, next)
    end
end

@testset "Classification on all three-node directed graphs" begin
    nodes = (:a, :b, :c)
    for mask in 0:511
        graph = Dict(u => [v for (j, v) in enumerate(nodes) if !iszero(mask & (1 << (3*(i-1) + j-1)))] for (i, u) in enumerate(nodes))
        for (changed, external) in (((:a,), (:c,)), ((:a,), (:a,)), ((:b, :c), ()), ((), (:c,)))
            expected = referenceclassification(changed, external, graph)
            @test classifymodules(changed, external, graph) == expected
            @test classifymodules(changed, external, u -> graph[u]) == expected
        end
    end
end

@testset "Ordered stale-entry propagation and declined boundaries" begin
    graph = Dict(:first => [:a, :b], :a => [], :b => [], :second => [:b], :blocked => [:boundary], :boundary => [:a])
    roots = ((url=:first,), (url=:second,), (url=:blocked,))
    @test detectstaleentries(roots, Set([:a]), Set([:boundary]), graph) ==
        (Set([:a, :b, :first, :second]), roots[1:2])
    @test detectstaleentries((roots[2], roots[1]), Set([:a]), Set([:boundary]), graph)[2] == (roots[1],)
end

@testset "Fresh source namespaces and failed-import rollback" begin
    mktempdir() do directory
        dep, source, nested = joinpath.(directory, ("dependency.jl", "entry.jl", "nested.jl"))
        write(dep, "struct Token end\nvalue() = 9\n")
        write(nested, "readvalue() = (dependency.value(), @__FILE__)\n")
        write(source, """
            Base.include(@__MODULE__, "nested.jl")
            component(config) = Cordis.Component(; provisions=(:v,), effects=(Cordis.provide(:v, readvalue()),))
            """)
        function configure!(m)
            Core.eval(m, :(const tag = :custom))
        end
        loader = Loader(Dict(source => [dep]); configuremodule! = configure!)
        entry = Entry(:entry, source)
        reconcile!(loader, (entry,))
        root = Context(loader.runtime)
        old_source, old_dep = loader.cache[source], loader.cache[dep]
        @test Base.invokelatest(getfield, old_source, :tag) === :custom
        @test Base.invokelatest(getfield, old_source, :Cordis) === Cordis
        @test Base.invokelatest(isconst, old_source, :Cordis)
        @test Base.invokelatest(getfield, old_source, :dependency) === old_dep
        @test Base.invokelatest(isconst, old_source, :dependency)
        @test lookup(root, :v) == (9, nested)

        write(dep, "struct Token end\nvalue() = 10\n")
        @test reload!(loader, (dep,)) == (entry,)
        @test loader.cache[source] !== old_source
        @test Base.invokelatest(getfield, loader.cache[dep], :Token) !== Base.invokelatest(getfield, old_dep, :Token)
        @test lookup(root, :v) == (10, nested)

        committed, instance = loader.cache, loader.instances[entry.id]
        write(source, "error(\"bad load\")\n")
        @test_throws LoadError reload!(loader, (source,))
        @test loader.cache === committed
        @test loader.instances[entry.id] === instance
        @test lookup(root, :v) == (10, nested)
    end
end
