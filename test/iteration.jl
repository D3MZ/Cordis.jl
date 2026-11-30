using Cordis
using Test

@testset "Iteration and lifecycle compatibility" begin

function executeguard(initial, stopafterfirst=false)
    events = Symbol[]
    enabled = Ref(initial)
    guard() = (push!(events, :guard); enabled[])
    second(γ) = (push!(events, :second); (γ + 3, δ -> δ - 3, nothing))
    first(γ) = (push!(events, :first); enabled[] &= !stopafterfirst; (2γ, δ -> δ ÷ 2, second))
    result = executeeffects(5, first; guard)
    (; value=result[1], recovered=recover(result), events)
end

function groupguard(initial, stopafterfirst=false; isemptygroup=false, isnothinggroup=false)
    R = Runtime()
    id = insert!(Context(R), Component(); id=:effects)
    settle!(R)
    γ = R.fibers[id].context
    events = Symbol[]
    enabled = Ref(initial)
    guard() = (push!(events, :guard); enabled[])
    first(γ) = (push!(events, :first); enabled[] &= !stopafterfirst; (γ, δ -> (push!(events, :undo_first); δ)))
    second(γ) = (push!(events, :second); (γ, δ -> (push!(events, :undo_second); δ)))
    effects = isnothinggroup ? nothing : isemptygroup ? () : (first, second)
    dispose = effect!(γ, effects; guard)
    forward = copy(events)
    dispose(γ)
    disposed = copy(events)
    dispose(γ)
    retire!(R, id)
    settle!(R)
    (; forward, disposed, final=events, removed=isempty(R.fibers))
end

@testset "Guard order and cancellation without prefetch" begin
    initial = executeguard(false)
    @test initial == (; value=5, recovered=η(5), events=[:guard])
    interrupted = executeguard(true, true)
    @test interrupted == (; value=10, recovered=η(5), events=[:guard, :first, :guard])
    exhausted = executeguard(true)
    @test exhausted == (; value=13, recovered=η(5), events=[:guard, :first, :guard, :second])
    @test executeeffects(5, ()) == η(5)

    for (initial, stop, expectedforward, expectedinverse) in (
        (false, false, [:guard], Symbol[]),
        (true, true, [:guard, :first, :guard], [:undo_first]),
        (true, false, [:guard, :first, :guard, :second, :guard], [:undo_second, :undo_first]),
    )
        result = groupguard(initial, stop)
        @test result.forward == expectedforward
        @test result.disposed == vcat(expectedforward, expectedinverse)
        @test result.final == result.disposed
        @test result.removed
    end
    for result in (groupguard(true; isemptygroup=true), groupguard(true; isnothinggroup=true))
        @test result.forward == [:guard]
        @test result.disposed == [:guard]
        @test result.final == [:guard]
        @test result.removed
    end
end

@testset "Nonassociative metadata folds root to leaf" begin
    root = Cordis.Scope(; ι=Dict(:key => "root"))
    gap = Cordis.Scope(root)
    middle = Cordis.Scope(gap; ι=Dict(:key => "middle"))
    leaf = Cordis.Scope(middle; ι=Dict(:key => "leaf"))
    calls = Tuple{String,String}[]
    combine(left, right) = (push!(calls, (left, right)); "($left|$right)")
    value = Cordis.metadata(leaf, :key, "initial", combine, "empty")
    @test value == "((((initial|root)|empty)|middle)|leaf)"
    @test calls == [("initial", "root"), ("(initial|root)", "empty"), ("((initial|root)|empty)", "middle"), ("(((initial|root)|empty)|middle)", "leaf")]
    @test Cordis.metadata(nothing, :key, "initial", combine, "empty") == "initial"
    @test length(calls) == 4

    mutationroot = Cordis.Scope(; ι=Dict(:key => "root"))
    mutationleaf = Cordis.Scope(mutationroot; ι=Dict(:key => "leaf"))
    mutationcombine(left, right) = (mutationleaf.ι[:key] = "changed"; "($left|$right)")
    @test Cordis.metadata(mutationleaf, :key, "initial", mutationcombine, "empty") == "((initial|root)|leaf)"
    @test mutationleaf.ι[:key] == "changed"
end

function phases(R, ids)
    Tuple(haskey(R.fibers, id) ? R.fibers[id].phase : :removed for id in ids)
end

@testset "Lifecycle rule priority precedes insertion order" begin
    R = Runtime()
    γ = Context(R)
    ids = (:first, :second)
    foreach(id -> insert!(γ, Component(); id), ids)
    initialtrace = Tuple[]
    for expected in ((Reloading, Inactive), (Active, Inactive), (Active, Reloading), (Active, Active))
        @test step!(R)
        push!(initialtrace, phases(R, ids))
        @test last(initialtrace) == expected
    end
    @test !step!(R)

    foreach(id -> retire!(R, id), ids)
    insert!(γ, Component(); id=:third)
    ids = (:first, :second, :third)
    expectedtrace = (
        (Unloading, Active, Inactive),
        (Unloading, Unloading, Inactive),
        (Inactive, Unloading, Inactive),
        (Inactive, Inactive, Inactive),
        (Inactive, Inactive, Reloading),
        (Inactive, Inactive, Active),
        (:removed, Inactive, Active),
        (:removed, :removed, Active),
    )
    retirementtrace = Tuple[]
    for expected in expectedtrace
        @test step!(R)
        push!(retirementtrace, phases(R, ids))
        @test last(retirementtrace) == expected
    end
    @test !step!(R)
    @test settle!(R) === R
    @test R.order == [:third]
end

@testset "Graph traversal handles duplicates cycles and declined roots" begin
    graph = Dict(:root => (:left, :right, :left, :blocked), :left => (:root, :leaf, :leaf), :right => (:leaf, :blocked), :leaf => (:left,), :blocked => (:hidden,), :hidden => ())
    calls = Symbol[]
    imports(node) = (push!(calls, node); (dependency for dependency in get(graph, node, ())))
    declined = Set((:blocked,))
    expected = Set((:root, :left, :right, :leaf, :orphan))
    reached = reachablemodules(imports, (:root, :root, :blocked, :orphan, :root), declined)
    @test reached == expected
    @test calls == [:root, :left, :leaf, :right, :orphan]
    @test allunique(calls)
    @test declined == Set((:blocked,))
    @test reachablemodules(graph, (:root, :root, :blocked, :orphan, :root), declined) == reached
    typed = reachablemodules(graph, (:root,), declined)
    @test typed isa Set{Symbol}
    @test typed == setdiff(expected, (:orphan,))
    trace = copy(calls)
    empty!(calls)
    @test isempty(reachablemodules(imports, (:blocked, :blocked), declined))
    @test isempty(calls)
    @test isempty(reachablemodules(imports, (), declined))
    @test isempty(calls)

    statefulcalls = Symbol[]
    statefulimports(node) = (push!(statefulcalls, node); node === :root && :orphan ∈ statefulcalls ? (:extra,) : ())
    @test reachablemodules(statefulimports, (:orphan, :root), ()) == Set((:orphan, :root))
    @test statefulcalls == [:root, :orphan]
end

@testset "Derived-scope disposal invalidates the binding owner realm" begin
    R = Runtime()
    root = Context(R)
    provider = insert!(root, Component(; provisions=(:value,)); id=:provider)
    settle!(R)
    derived = isolate(R.fibers[provider].context, :value, :value)
    _, undo = provide(:value, 7)(derived)
    consumer = insert!(root, Component(; dependencies=(:value,)); id=:consumer)
    settle!(R)
    @test lookup(root, :value) == 7
    @test R.fibers[consumer].phase === Active
    @test R.fibers[consumer].committed[:value].provider == provider
    reassignrealms!(derived, Dict(:value => :other))
    @test lookup(root, :value) == 7
    undo(derived)
    settle!(R)
    @test R.fibers[consumer].phase === Inactive
    @test_throws KeyError lookup(root, :value)
    @test isempty(R.fibers[consumer].committed)
    @test isquiescent(R)
end

@testset "Effect outcomes do not replace the next continuation" begin
    R = Runtime()
    events = Symbol[]
    component = Component(; effects=(γ -> use(γ, Component(); id=:child), γ -> (push!(events, :continued); η(γ))))
    parent = insert!(Context(R), component; id=:parent)
    settle!(R)
    @test R.fibers[parent].phase === Active
    @test haskey(R.fibers, :child) && R.fibers[:child].phase === Active
    @test events == [:continued]
    retire!(R, parent)
    settle!(R)
    @test isempty(R.fibers)

    provider = insert!(Context(R), Component(; provisions=(:routes,), effects=(provide(:routes, Set{Symbol}()),)))
    operation(value) = routes -> (union(routes, (value,)), current -> setdiff(current, (value,)), value)
    consumer = insert!(Context(R), Component(; dependencies=(:routes,), effects=(γ -> operate(γ, :routes, operation, :left),)))
    settle!(R)
    @test R.fibers[consumer].phase === Active
    @test lookup(Context(R), :routes) == Set((:left,))
    retire!(R, consumer)
    settle!(R)
    @test isempty(lookup(Context(R), :routes))
    retire!(R, provider)
    settle!(R)
    @test isempty(R.fibers)
end

latestbinding(modulevalue, name) = Base.invokelatest(getfield, modulevalue, name)

@testset "Circular module imports reuse cached placeholders" begin
    mktempdir() do directory
        alpha = joinpath(directory, "alpha.jl")
        beta = joinpath(directory, "beta.jl")
        write(alpha, "const loaded = true\nconst sawdependencyloaded = beta.loaded\n")
        write(beta, "const sawincomplete = !isdefined(alpha, :loaded)\nconst cachedparent = alpha\nconst loaded = true\n")
        graph = Dict(alpha => (beta,), beta => (alpha,))
        calls = String[]
        imports(url) = (push!(calls, url); graph[url])
        cache = Dict{String,Module}()
        loaded = Cordis.loadmodule!(cache, imports, alpha)
        dependency = cache[beta]
        @test cache[alpha] === loaded
        @test latestbinding(loaded, :beta) === dependency
        @test latestbinding(dependency, :alpha) === loaded
        @test latestbinding(dependency, :cachedparent) === loaded
        @test latestbinding(dependency, :sawincomplete)
        @test latestbinding(loaded, :sawdependencyloaded)
        @test latestbinding(loaded, :loaded)
        @test length(cache) == 2
        @test calls == [alpha, beta]
        @test Cordis.loadmodule!(cache, imports, alpha) === loaded
        @test calls == [alpha, beta]
    end
end

end
