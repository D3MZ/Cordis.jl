using Cordis, BenchmarkTools, JSON3, Statistics

# Standalone scaling diagnostic, not part of the timed whole suite.
function measure(callback, expected, count)
    @assert callback() == expected
    benchmark = @benchmarkable $callback() evals=1 samples=count seconds=600 gctrial=false gcsample=false
    trial = BenchmarkTools.run(benchmark)
    @assert length(trial.times) == count
    (median_ns=median(trial.times), allocation_bytes=trial.memory, allocations=trial.allocs, samples=count)
end

function baselinesupport(R::Runtime)
    F = Cordis.fibers(R)
    foldl(F; init=Set{Symbol}()) do A, _
        K = Set((k, Cordis.realm(f.scope, k)) for f in F for k in f.provisions if f.id ∈ A)
        A ∪ (f.id for f in F if !f.retired && (isnothing(f.parent) || f.parent ∈ A) && all(k -> (k, Cordis.realm(f.scope, k)) ∈ K, keys(f.dependencies)))
    end
end

function baselineclassification(stashed, externals, I)
    B, X = Set(stashed), Set(externals)
    P = reachablemodules(I, (v for u in B for v in Cordis.imports(I, u)), B ∪ X)
    while !isempty(P)
        B′ = Set(u for u in P if !isdisjoint(Cordis.imports(I, u), B))
        isempty(B′) && break
        B = B ∪ B′
        setdiff!(P, B′)
    end
    (B, X ∪ P)
end

function supportfixture(n)
    R = Runtime()
    γ = Context(R)
    names = [Symbol("node", string(i)) for i in 1:n]
    for (i, name) in enumerate(names)
        dependencies = i == 1 ? () : (names[i - 1],)
        insert!(γ, Component(; dependencies, provisions=(name,)); id=name)
    end
    insert!(R.fibers[first(names)].context, Component(; dependencies=(first(names),)); id=:child)
    insert!(γ, Component(; dependencies=(last(names),)); id=:consumer)
    insert!(γ, Component(; dependencies=(:missing,), provisions=(:blocked,)); id=:blocked)
    insert!(R.fibers[:blocked].context, Component(); id=:blockedchild)
    insert!(γ, Component(; dependencies=(:cycleb,), provisions=(:cyclea,)); id=:cyclea)
    insert!(γ, Component(; dependencies=(:cyclea,), provisions=(:cycleb,)); id=:cycleb)
    insert!(γ, Component(; provisions=(:retiredservice,)); id=:retired)
    retire!(R, :retired)
    insert!(γ, Component(; dependencies=(:retiredservice,)); id=:retiredconsumer)
    localcontext = isolate(γ, :realmservice, :local)
    insert!(localcontext, Component(; provisions=(:realmservice,)); id=:localprovider)
    insert!(localcontext, Component(; dependencies=(:realmservice,)); id=:localconsumer)
    insert!(γ, Component(; dependencies=(:realmservice,)); id=:wrongrealm)
    R, Set(vcat(names, [:child, :consumer, :localprovider, :localconsumer]))
end

function classificationfixture(n)
    names = [Symbol("module", string(i)) for i in 1:n]
    I = Dict{Symbol,Vector{Symbol}}(:changed => [first(names), :leaf, :cyclea, :external], :leaf => [:external], :external => [], :cyclea => [:cycleb], :cycleb => [:cyclea])
    for (i, name) in enumerate(names)
        I[name] = [i == n ? :changed : names[i + 1]]
    end
    (:changed,), (:external,), I, (Set(vcat(names, [:changed])), Set([:external, :leaf, :cyclea, :cycleb]))
end

function graphcomparison(label, before, after, expected, samples)
    baseline = measure(before, expected, samples)
    candidate = measure(after, expected, samples)
    println("GRAPH_COMPARISON ", JSON3.write((; label, baseline, candidate, speedup=baseline.median_ns / candidate.median_ns)))
end

tiny = Dict("changed" => ("dependent", "leaf"), "dependent" => ("changed",), "leaf" => ("external",), "external" => ())
graphcomparison("A08 original fixture", () -> baselineclassification(("changed",), ("external",), tiny), () -> classifymodules(("changed",), ("external",), tiny), (Set(["changed", "dependent"]), Set(["leaf", "external"])), 1000)

for n in (8, 64, 512)
    samples = n == 512 ? 16 : 128
    R, expected = supportfixture(n)
    graphcomparison("support chain $n", () -> baselinesupport(R), () -> support(R), expected, samples)
    stashed, externals, I, expected = classificationfixture(n)
    graphcomparison("classification chain $n", () -> baselineclassification(stashed, externals, I), () -> classifymodules(stashed, externals, I), expected, samples)
end
