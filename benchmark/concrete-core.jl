using Cordis, Test

struct ConcreteAffine{T}
    scale::T
    offset::T
end

function dependencycycle!(fiber)
    Cordis.releasedependencies!(fiber)
    Cordis.commitdependencies!(fiber)
end

function allocated(operation::F) where F
    operation()
    @allocated operation()
end

function concretecore()
    context = Context()
    provide(context,"value",42)
    fiber = use(context,Component(Returns(nothing);inject=("value",)))
    wait(fiber)
    committed = fiber.committed
    bound = bind(context,+)
    input = Ref(2.0)
    affine = ConcreteAffine(2.0,1.0)
    realms = ("value" => Realm("value"),)
    change = Cordis.ScopeChange(context;realms)
    @testset "concrete core" begin
        @test all(isconcretetype,fieldtypes(typeof(change)))
        @test all(isconcretetype,fieldtypes(typeof(Cordis.TickResult(false,2.0,nothing))))
        @test fieldtype(Cordis.TimerRegistration,:owner) === EffectHandle
        @test fieldtype(Cordis.TickIterator,:owner) === EffectHandle
        @test eltype(fiber.ctx.runtime.bindings) === Pair{Realm,Any}
        @test allocated(() -> dependencycycle!(fiber)) == 0
        @test allocated(() -> bound(input[],input[])) == 0
        @test allocated(() -> extendservice(affine;offset=input[])) == 0
        @test allocated(() -> Cordis.ScopeChange(context;realms)) == 0
        @test fiber.committed === committed
        @test Cordis.iscommitted(fiber)
        @test service(fiber.ctx,"value") == 42
        @test bound(2.0,3.0) == 5.0
        @test extendservice(affine;offset=2.0) == ConcreteAffine(2.0,2.0)
        @test Cordis.scopeentries(Dict("value" => only(realms).second)) == realms
        @test Cordis.scopeentries((value=only(realms).second,)) == realms
    end
    wait(dispose(context))
end

concretecore()

struct CancellingStages{F,G}
    handle::EffectHandle
    first::F
    last::G
end
Base.IteratorSize(::Type{<:CancellingStages}) = Base.SizeUnknown()
function Base.iterate(sequence::CancellingStages, index=1)
    index == 2 && dispose(sequence.handle)
    index <= 2 ? ((sequence.first,sequence.last)[index],index+1) : nothing
end

@testset "Disposal during acquisition" begin
    context = Context()
    calls = Ref(0)
    synchronous = EffectHandle(context,"synchronous")
    effect(synchronous) do
        @test synchronous.owner === context
        dispose(synchronous)
        () -> (calls[] += 1)
    end
    wait(synchronous)
    @test calls[] == 1
    @test synchronous ∉ context.fiber.effects
    wait(dispose(synchronous))
    @test calls[] == 1

    release = Base.Event()
    asynchronous = EffectHandle(context,"asynchronous")
    effect(asynchronous) do
        dispose(asynchronous)
        runtask() do
            wait(release)
            () -> (calls[] += 1)
        end
    end
    @test calls[] == 1
    notify(release)
    wait(asynchronous)
    @test calls[] == 2
    @test asynchronous ∉ context.fiber.effects
    wait(dispose(asynchronous))
    @test calls[] == 2

    pending = Base.Event()
    completed = Int[]
    staged = EffectHandle(context,"staged")
    first = () -> runtask(() -> (wait(pending); push!(completed,1)))
    last = () -> push!(completed,2)
    effect(staged,() -> stages(CancellingStages(staged,first,last)))
    @test isempty(completed)
    notify(pending)
    wait(staged)
    @test completed == [1,2]
    @test staged ∉ context.fiber.effects
    wait(dispose(staged))
    @test completed == [1,2]
    wait(dispose(context))
end
