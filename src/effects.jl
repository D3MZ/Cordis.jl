export effect, EffectHandle, EffectSequence, stages, AsyncStages, asyncstages, runtask, dispose, restart, update, leak, geteffects, reconcile!
public resolvecompletion, DeferredResult, replaceepoch!, isactivated

"Schedule cooperative work. Synchronous callbacks remain on their caller's stack."
runtask(callback) = schedule(Task(callback))

mutable struct EffectHandle
    owner::Context
    label::String
    children::Vector{Any}
    inverses::Vector{Any}
    active::Bool
    setup::Union{Nothing,Task}
    cleanup::Union{Nothing,Task}
    error::Any
end
EffectHandle(owner::Context,label) = EffectHandle(owner,string(label),Any[],Any[],true,nothing,nothing,nothing)

const DeferredResult = Union{Task,Fiber,EffectHandle}
isawaitable(value) = value isa DeferredResult
"Settle deferred Cordis results; ordinary values, including Channels, remain data."
resolvecompletion(@nospecialize(value)) = value
resolvecompletion(value::Task) = fetch(value)
resolvecompletion(value::Union{Fiber,EffectHandle}) = wait(value)
const _awaitresult = resolvecompletion
failurevalue(error) = error
failurevalue(error::TaskFailedException) = error.task.exception

"An iterator and the cleanup returned by its normal completion."
struct EffectSequence{I,F}
    iterator::I
    finish::F
end
stages(iterator;finish=nothing) = EffectSequence(iterator,finish)

"A demand-driven asynchronous initializer; its producer receives a yield-cleanup function."
struct AsyncStages{F}
    producer::F
end
asyncstages(producer) = AsyncStages(producer)

struct StageYield
    value::Any
end
struct StageDone
    value::Any
end
struct StageFailure
    error::Any
end
struct RetiredStage <: Exception end

collectinverse(collect,::Nothing) = nothing
function collectinverse(collect,value)
    invokecallback(applicable,value) || throw(ArgumentError("Invalid effect: expected a cleanup callable"))
    collect(value)
    nothing
end

struct EffectCollector
    handle::EffectHandle
end
collectchild!(handle,child) = nothing
collectchild!(handle,child::EffectHandle) = push!(handle.children,child)
function (collector::EffectCollector)(inverse)
    handle = collector.handle
    push!(handle.inverses,inverse)
    leak(handle.owner,inverse)
    collectchild!(handle,inverse)
    nothing
end

# The initializer protocol is a sum: empty, cleanup, iterator, or deferred cleanup.
consumeeffect(::Nothing,collect,valid) = nothing
consumeeffect(value::Task,collect,valid) = runtask(() -> collectinverse(collect,fetch(value)))
function consumeeffect(sequence::EffectSequence,collect,valid)
    foreach(inverse -> collectinverse(collect,inverse),sequence.iterator)
    collectinverse(collect,sequence.finish)
end
function consumeeffect(value,collect,valid)
    if applicable(value)
        collect(value)
    else
        applicable(iterate,value) || throw(ArgumentError("Invalid effect"))
        foreach(inverse -> collectinverse(collect,inverse),value)
    end
    nothing
end
_consume(value,collect,valid) = invokecallback(consumeeffect,value,collect,valid)

struct StageSession{C,V}
    output::Channel{Any}
    demand::Channel{Bool}
    producer::Task
    collect::C
    valid::V
end
function yieldstage(output,demand,value)
    put!(output,StageYield(value))
    take!(demand) || throw(RetiredStage())
    nothing
end
stagefailure(error) = StageFailure(error)
stagefailure(::RetiredStage) = StageDone(nothing)
function producestages(sequence,output,demand)
    terminal = try
        StageDone(resolvecompletion(sequence.producer(value -> yieldstage(output,demand,value))))
    catch error
        stagefailure(error)
    end
    put!(output,terminal)
    nothing
end
function StageSession(sequence::AsyncStages,collect,valid)
    output,demand = Channel{Any}(1),Channel{Bool}(1)
    producer = runtask(() -> producestages(sequence,output,demand))
    StageSession(output,demand,producer,collect,valid)
end
function collectstage(session,value)
    try
        collectinverse(session.collect,value)
    catch
        put!(session.demand,false)
        wait(session.producer)
        rethrow()
    end
end
stageresult(message) = nothing
stageresult(message::StageFailure) = throw(message.error)
function retirestages(session)
    terminal = take!(session.output)
    wait(session.producer)
    stageresult(terminal)
end
function acceptstage(session,message::StageYield)
    collectstage(session,message.value)
    continuing = session.valid()
    put!(session.demand,continuing)
    continuing || retirestages(session)
    continuing
end
function acceptstage(session,message::StageDone)
    collectinverse(session.collect,message.value)
    wait(session.producer)
    false
end
function acceptstage(session,message::StageFailure)
    wait(session.producer)
    throw(message.error)
end
function consumestages(session)
    continuing = true
    while continuing
        continuing = acceptstage(session,take!(session.output))
    end
    nothing
end
function consumeeffect(sequence::AsyncStages,collect,valid)
    runtask() do
        valid() && consumestages(StageSession(sequence,collect,valid))
        nothing
    end
end

removeindex!(values,::Nothing) = false
removeindex!(values,index::Integer) = (deleteat!(values,index); true)
leak(context::Context,handle) = removeindex!(context.fiber.effects,findfirst(value -> value === handle,context.fiber.effects))
leak(context::Context,::Nothing) = false
leak(fiber::Fiber,handle) = leak(fiber.ctx,handle)

# A sequential fold runs synchronously until its first deferred inverse.
# Its remaining iterator is resumed by one task, preserving LIFO group order.
resumeinverses(::Nothing,pending) = nothing
function resumeinverses(item::Tuple,pending)
    runtask() do
        resolvecompletion(first(item))
        foreach(resolvecompletion,Iterators.rest(pending,last(item)))
        nothing
    end
end
function _runinverses(inverses)
    pending = Iterators.filter(isawaitable,(invokecallback(inverse) for inverse in inverses))
    resumeinverses(iterate(pending),pending)
end

"One independent teardown operation: failure is logged and does not suppress siblings."
function cleanupattempt(context,operation,value)
    try
        operation(value)
    catch error
        reportdiagnostic(context,error;origin=:cleanup)
        nothing
    end
end
function acquireeffect!(handle,acquire)
    try
        handle.setup = _consume(invokecallback(acquire),EffectCollector(handle),() -> handle.active)
    catch
        handle.active = false
        resolvecompletion(_runinverses(reverse(handle.inverses)))
        empty!(handle.inverses)
        rethrow()
    end
    nothing
end
function rollbackeffect!(handle)
    cleanupattempt(handle.owner,resolvecompletion ∘ _runinverses,reverse(handle.inverses))
    empty!(handle.inverses)
    leak(handle.owner,handle)
    nothing
end
supervisesetup!(handle,::Nothing) = nothing
function supervisesetup!(handle,setup::Task)
    runtask() do
        try
            fetch(setup)
        catch error
            handle.error = failurevalue(error)
            rollbackeffect!(handle)
            throw(handle.error)
        end
    end
end
function effect(context::Context,acquire;label="anonymous")
    assertactive(context)
    handle = EffectHandle(context,label)
    acquireeffect!(handle,acquire)
    push!(context.fiber.effects,handle)
    handle.setup = supervisesetup!(handle,handle.setup)
    handle
end
effect(acquire,context::Context;kwargs...) = effect(context,acquire;kwargs...)

function effectcleanup!(handle)
    inverses = handle.inverses
    handle.inverses = empty(inverses)
    _runinverses(Iterators.reverse(inverses))
end
function cleanupaftersetup!(handle,setup)
    completed = try
        fetch(setup)
        true
    catch
        false # Setup supervision already rolled back and recorded its failure.
    end
    completed && resolvecompletion(effectcleanup!(handle))
    nothing
end
schedulecleanup!(handle,::Nothing) = effectcleanup!(handle)
schedulecleanup!(handle,setup::Task) = istaskdone(setup) ? effectcleanup!(handle) : runtask(() -> cleanupaftersetup!(handle,setup))
function dispose(handle::EffectHandle)
    if handle.active
        handle.active = false
        leak(handle.owner,handle)
        handle.cleanup = schedulecleanup!(handle,handle.setup)
    end
    handle
end
dispose(::Nothing) = nothing
(handle::EffectHandle)() = dispose(handle)
function Base.wait(handle::EffectHandle)
    resolvecompletion(handle.active ? handle.setup : handle.cleanup)
    isnothing(handle.error) || throw(handle.error)
    handle
end
Base.fetch(handle::EffectHandle) = wait(handle)
effectdescription(handle) = (;label=handle.label,children=effectdescription.(handle.children))
geteffects(fiber::Fiber) = [effectdescription(handle) for handle in fiber.effects if handle isa EffectHandle]
geteffects(context::Context) = geteffects(context.fiber)

function _drain!(fiber::Fiber)
    awaitprovisions(fiber)
    inverses = Iterators.reverse(copy(fiber.effects))
    empty!(fiber.effects)
    started = (cleanupattempt(fiber.ctx,invokecallback,inverse) for inverse in inverses)
    pending = DeferredResult[result for result in started if isawaitable(result)]
    foreach(result -> cleanupattempt(fiber.ctx,resolvecompletion,result),pending)
    releasedependencies!(fiber)
    fiber.epoch = nothing
    nothing
end
function _prepareload!(fiber::Fiber)
    fiber.epoch = fiber.target
    commitdependencies!(fiber)
    _state!(fiber,:loading)
end
_current(fiber::Fiber) = isequal(fiber.epoch,fiber.target) && !isnothing(fiber.uid) && isnothing(fiber.error)

# Lifecycle algebra. The snapshot is observational; selecting an action has no effects.
struct LifecycleState
    live::Bool
    failed::Bool
    requested::Bool
    committed::Bool
    current::Bool
end
LifecycleState(fiber::Fiber) = LifecycleState(!isnothing(fiber.uid),!isnothing(fiber.error),!isnothing(fiber.target),iscommitted(fiber),_current(fiber))
abstract type LifecycleAction end
struct RetainFiber <: LifecycleAction end
struct SettleFiber <: LifecycleAction
    state::Symbol
end
struct LoadEpoch <: LifecycleAction end
struct UnloadEpoch <: LifecycleAction end
struct InitializeEpoch <: LifecycleAction end
struct PublishEpoch <: LifecycleAction end

function availableaction(state::LifecycleState)
    if !state.live
        SettleFiber(:disposed)
    elseif state.failed
        SettleFiber(:failed)
    elseif !state.requested
        SettleFiber(:pending)
    else
        LoadEpoch()
    end
end
function lifecycleplan(state::LifecycleState)
    if state.committed
        state.current ? RetainFiber() : UnloadEpoch()
    else
        availableaction(state)
    end
end
initialaction(state::LifecycleState) = state.committed && state.current ? InitializeEpoch() : lifecycleplan(state)
completionaction(state::LifecycleState) = state.current ? PublishEpoch() : lifecycleplan(state)

initializefiber(fiber,::Nothing) = nothing
initializefiber(fiber,component) = initialize(component,fiber.ctx,resolveconfig(fiber,fiber.config))
function initializeepoch!(fiber)
    episode = fiber.epoch
    try
        yield() # Cordis initialization, including a reload, starts cooperatively.
        if _current(fiber)
            value = initializefiber(fiber,fiber.component)
            valid = () -> isequal(fiber.target,episode) && !isnothing(fiber.uid)
            resolvecompletion(_consume(value,inverse -> push!(fiber.effects,inverse),valid))
        end
    catch error
        failure = failurevalue(error)
        if isequal(fiber.target,episode)
            fiber.error = failure
            fiber.target = nothing
        end
        reportdiagnostic(fiber.ctx,failure;origin=:initialization)
    end
    completionaction(LifecycleState(fiber))
end
function lifecycleexecute!(::UnloadEpoch,fiber)
    _state!(fiber,:unloading)
    _drain!(fiber)
    lifecycleplan(LifecycleState(fiber))
end
function lifecycleexecute!(::LoadEpoch,fiber)
    _prepareload!(fiber)
    InitializeEpoch()
end
lifecycleexecute!(::InitializeEpoch,fiber) = initializeepoch!(fiber)
function lifecycleexecute!(::PublishEpoch,fiber)
    _state!(fiber,:active)
    lifecycleplan(LifecycleState(fiber)) # A status listener may change the target.
end
settlelifecycle!(::RetainFiber,fiber) = nothing
settlelifecycle!(action::SettleFiber,fiber) = _state!(fiber,action.state)
issettled(action) = action isa Union{RetainFiber,SettleFiber}
function runlifecycle!(fiber)
    try
        action = initialaction(LifecycleState(fiber))
        while !issettled(action)
            action = lifecycleexecute!(action,fiber)
        end
        settlelifecycle!(action,fiber)
    finally
        fiber.task = nothing
    end
    nothing
end
preparelifecycle!(::LoadEpoch,fiber) = _prepareload!(fiber)
preparelifecycle!(::UnloadEpoch,fiber) = _state!(fiber,:unloading)
function launchlifecycle!(action::Union{LoadEpoch,UnloadEpoch},fiber)
    task = Task(() -> runlifecycle!(fiber))
    fiber.task = task # Publish the running marker before synchronous status hooks.
    try
        preparelifecycle!(action,fiber)
        schedule(task)
    catch
        fiber.task = nothing
        rethrow()
    end
    nothing
end
launchlifecycle!(action::Union{RetainFiber,SettleFiber},fiber) = settlelifecycle!(action,fiber)
isrunning(::Nothing) = false
isrunning(task::Task) = !istaskdone(task)
"An immutable lifecycle observation; the scheduling Task itself stays private."
lifecycle(fiber::Fiber) = (;uid=fiber.uid,state=fiber.state,running=isrunning(fiber.task),current=fiber.task===current_task(),error=fiber.error)
function _drive!(fiber::Fiber)
    isrunning(fiber.task) || launchlifecycle!(lifecycleplan(LifecycleState(fiber)),fiber)
    fiber
end
isactivated(fiber::Fiber) = fiber.state === :active
function _state!(fiber::Fiber,state::Symbol)
    previous = fiber.state
    fiber.state = state
    if previous !== state
        emit(fiber.ctx,"internal/status",fiber,previous)
        (previous === :active || state === :active) && availabilitychanged!(fiber)
    end
    nothing
end
function requestepoch!(fiber,target)
    if !isequal(target,fiber.target)
        fiber.target = target
        _drive!(fiber)
    end
    fiber
end
"Reconcile a fiber's target with the identities admitted by its dependency contract."
function reconcile!(fiber::Fiber)
    if !isnothing(fiber.uid) && isnothing(fiber.error)
        requestepoch!(fiber,dependencyepoch(fiber,fiber.revision))
    end
    fiber
end
"Accept a replaced implementation generation while preserving this fiber's identity."
function replaceepoch!(fiber::Fiber;context=fiber.ctx)
    fiber.error = nothing
    fiber.revision += 1
    emit(context,"internal/replace",fiber)
    reconcile!(fiber)
end

function Base.wait(fiber::Fiber)
    while !isnothing(fiber.task)
        task = fiber.task
        task === current_task() && throw(ArgumentError("cannot await a fiber from its own lifecycle callback"))
        fetch(task)
    end
    isnothing(fiber.error) || throw(fiber.error)
    fiber
end
Base.fetch(fiber::Fiber) = wait(fiber)
function retirefiber!(fiber)
    fiber.uid = nothing
    releasecomponent!(fiber)
    fiber.target = nothing
    _drive!(fiber)
end
disposefiber!(fiber,::Nothing) = restart(fiber)
function disposefiber!(fiber,component)
    isnothing(fiber.uid) || retirefiber!(fiber)
    fiber
end
dispose(fiber::Fiber) = disposefiber!(fiber,fiber.component)
dispose(context::Context) = dispose(context.fiber)
Base.close(value::Union{Context,Fiber,EffectHandle}) = dispose(value)

function restartfiber!(fiber,::Nothing)
    fiber.target = (fiber.revision,)
    _drive!(fiber)
end
restartfiber!(fiber,component) = reconcile!(fiber)
function restart(fiber::Fiber)
    assertactive(fiber)
    fiber.revision += 1
    restartfiber!(fiber,fiber.component)
    fiber
end
restart(context::Context) = restart(context.fiber)

commitconfig(::Nothing,config) = nothing
commitconfig(callback,config) = invokecallback(callback,config)
_updatehooks(fiber::Fiber,config,terminal) = waterfall(fiber.ctx,"internal/update",config;terminal,thisarg=fiber)
finishupdate(result,fiber) = fiber
finishupdate(result::Task,fiber) = runtask(() -> (resolvecompletion(result); wait(fiber)))
function update(fiber::Fiber,config;no_save=false,noSave=no_save)
    assertactive(fiber)
    loaded = !isnothing(fiber.target)
    resolved = loaded ? resolveconfig(fiber,config) : nothing
    noSave || commitconfig(fiber.onconfig,config)
    fiber.config = config
    fiber.error = nothing
    result = loaded ? _updatehooks(fiber,resolved,() -> restart(fiber)) : restart(fiber)
    finishupdate(result,fiber)
end
update(context::Context,config;kwargs...) = update(context.fiber,config;kwargs...)
