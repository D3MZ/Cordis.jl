export effect, EffectHandle, EffectSequence, stages, AsyncStages, asyncstages, runtask, dispose, restart, update, leak, geteffects, reconcile!
public resolvecompletion, disposecompletion, DeferredResult, replaceepoch!, isactivated

runtask(callback) = schedule(Task(callback))

mutable struct EffectHandle
    owner::Context
    label::String
    children::Vector{EffectHandle}
    inverses::Vector{Any}
    active::Bool
    setup::Union{Nothing,Task}
    cleanup::Union{Nothing,Task}
    error::Any
end
EffectHandle(owner::Context,label) = EffectHandle(owner,string(label),EffectHandle[],Any[],true,nothing,nothing,nothing)

const DeferredResult = Union{Task,Fiber,EffectHandle}
isawaitable(value) = value isa DeferredResult
resolvecompletion(@nospecialize(value)) = value
resolvecompletion(value::Task) = fetch(value)
resolvecompletion(value::Union{Fiber,EffectHandle}) = wait(value)
const _awaitresult = resolvecompletion
failurevalue(error) = error
failurevalue(error::TaskFailedException) = error.task.exception

struct EffectSequence{I,F}
    iterator::I
    finish::F
end
stages(iterator;finish=nothing) = EffectSequence(iterator,finish)

struct AsyncStages{F}
    producer::F
end
asyncstages(producer) = AsyncStages(producer)

struct StageYield{T}
    value::T
end
struct StageDone{T}
    value::T
end
struct StageFailure{E}
    error::E
end
struct RetiredStage <: Exception end

collectinverse(collect,::Nothing) = nothing
function collectinverse(collect,value)
    collect(value)
    nothing
end

struct EffectCollector
    handle::EffectHandle
end
collectchild!(handle::EffectHandle,child) = nothing
collectchild!(handle::EffectHandle,child::EffectHandle) = push!(handle.children,child)
function (collector::EffectCollector)(inverse)
    handle = collector.handle
    push!(handle.inverses,inverse)
    leak(handle.owner,inverse)
    collectchild!(handle,inverse)
    nothing
end

consumeeffect(::Nothing,collect,valid) = nothing
consumeeffect(value::Task,collect,valid) = runtask(() -> collectinverse(collect,fetch(value)))
struct GuardedStages{I,V}
    iterator::I
    valid::V
end
Base.iterate(stages::GuardedStages,state...) = stages.valid() ? iterate(stages.iterator,state...) : nothing
Base.IteratorSize(::Type{<:GuardedStages}) = Base.SizeUnknown()
Base.IteratorEltype(::Type{<:GuardedStages}) = Base.EltypeUnknown()
function consumeeffect(sequence::EffectSequence,collect,valid)
    inverses = Iterators.flatten((sequence.iterator,(sequence.finish,)))
    foreach(inverse -> collectinverse(collect,inverse),GuardedStages(inverses,valid))
end
function consumeeffect(value,collect,valid)
    if applicable(value)
        collect(value)
    else
        foreach(inverse -> collectinverse(collect,inverse),GuardedStages(value,valid))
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
stageresult(message) = nothing
stageresult(message::StageFailure) = throw(message.error)
function retirestages(session)
    terminal = take!(session.output)
    wait(session.producer)
    stageresult(terminal)
end
function acceptstage(session,message::StageYield)
    collectinverse(session.collect,message.value)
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

function acquireeffect!(handle::EffectHandle,acquire)
    try
        handle.setup = _consume(invokecallback(acquire),EffectCollector(handle),() -> handle.active)
    catch
        handle.active = false
        resolvecompletion(_runinverses(Iterators.reverse(handle.inverses)))
        empty!(handle.inverses)
        rethrow()
    end
    nothing
end
function rollbackeffect!(handle::EffectHandle)
    resolvecompletion(_runinverses(Iterators.reverse(handle.inverses)))
    empty!(handle.inverses)
    leak(handle.owner,handle)
    nothing
end
supervisesetup!(handle::EffectHandle,::Nothing) = nothing
function supervisesetup!(handle::EffectHandle,setup::Task)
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
function effect(handle::EffectHandle,acquire)
    assertactive(handle.owner)
    acquireeffect!(handle,acquire)
    handle.active && push!((handle.owner.fiber::Fiber).effects,handle)
    handle.setup = supervisesetup!(handle,handle.setup)
    handle.active || (handle.cleanup = finishacquisition!(handle,handle.cleanup))
    handle
end
effect(context::Context,acquire;label="anonymous") = effect(EffectHandle(context,label),acquire)
effect(acquire,context::Context;kwargs...) = effect(context,acquire;kwargs...)
effect(acquire,handle::EffectHandle) = effect(handle,acquire)

function effectcleanup!(handle::EffectHandle)
    inverses = handle.inverses
    handle.inverses = empty(inverses)
    _runinverses(Iterators.reverse(inverses))
end
function cleanupaftersetup!(handle,setup)
    wait(setup;throw=false)
    resolvecompletion(effectcleanup!(handle))
    nothing
end
schedulecleanup!(handle,::Nothing) = effectcleanup!(handle)
schedulecleanup!(handle,setup::Task) = istaskdone(setup) ? effectcleanup!(handle) : runtask(() -> cleanupaftersetup!(handle,setup))
finishacquisition!(handle,::Nothing) = schedulecleanup!(handle,handle.setup)
function finishacquisition!(handle,cleanup::Task)
    runtask() do
        try
            fetch(cleanup)
        finally
            resolvecompletion(schedulecleanup!(handle,handle.setup))
        end
    end
end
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

collectpending(pending,value) = pending
collectpending(::Nothing,value::DeferredResult) = DeferredResult[value]
collectpending(pending::Vector{DeferredResult},value::DeferredResult) = push!(pending,value)
settlepending(::Nothing) = nothing
settlepending(pending::Vector{DeferredResult}) = foreach(resolvecompletion,pending)
function _drain!(fiber::Fiber)
    awaitprovisions(fiber)
    inverses = fiber.effects
    fiber.effects = empty(inverses)
    started = (invokecallback(inverse) for inverse in Iterators.reverse(inverses))
    settlepending(foldl(collectpending,started;init=nothing))
    releasedependencies!(fiber)
    nothing
end
function _prepareload!(fiber::Fiber)
    fiber.epoch = fiber.target
    commitdependencies!(fiber)
    _state!(fiber,:loading)
end
_current(fiber::Fiber) = isequal(fiber.epoch,fiber.target) && !isnothing(fiber.uid) && isnothing(fiber.error)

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
abstract type SettleFiber <: LifecycleAction end
struct DisposedFiber <: SettleFiber end
struct FailedFiber <: SettleFiber end
struct PendingFiber <: SettleFiber end
struct LoadEpoch <: LifecycleAction end
struct UnloadEpoch <: LifecycleAction end
struct InitializeEpoch <: LifecycleAction end
struct PublishEpoch <: LifecycleAction end

function availableaction(state::LifecycleState)
    unavailable = findfirst(identity,(!state.live,state.failed,!state.requested))
    (DisposedFiber(),FailedFiber(),PendingFiber(),LoadEpoch())[something(unavailable,4)]
end
lifecycleplan(state::LifecycleState) = ifelse(state.committed,ifelse(state.current,RetainFiber(),UnloadEpoch()),availableaction(state))
initialaction(state::LifecycleState) = ifelse(state.committed & state.current,InitializeEpoch(),lifecycleplan(state))
completionaction(state::LifecycleState) = ifelse(state.current,PublishEpoch(),lifecycleplan(state))

initializefiber(fiber,::Nothing) = nothing
Base.@nospecializeinfer initializefiber(fiber,@nospecialize(component)) = initialize(component,fiber.ctx,resolveconfig(fiber,fiber.config))
function initializeepoch!(fiber::Fiber)
    episode = fiber.epoch
    try
        yield()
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
    lifecycleplan(LifecycleState(fiber))
end
settlelifecycle!(::RetainFiber,fiber) = nothing
settlelifecycle!(::DisposedFiber,fiber) = _state!(fiber,:disposed)
settlelifecycle!(::FailedFiber,fiber) = _state!(fiber,:failed)
settlelifecycle!(::PendingFiber,fiber) = _state!(fiber,:pending)
issettled(action) = action isa Union{RetainFiber,SettleFiber}
function runlifecycle!(fiber::Fiber)
    action = initialaction(LifecycleState(fiber))
    while !issettled(action)
        action = lifecycleexecute!(action,fiber)
    end
    settlelifecycle!(action,fiber)
    nothing
end
preparelifecycle!(::LoadEpoch,fiber) = _prepareload!(fiber)
preparelifecycle!(::UnloadEpoch,fiber) = _state!(fiber,:unloading)
function launchlifecycle!(action::Union{LoadEpoch,UnloadEpoch},fiber::Fiber)
    task = Task(() -> runlifecycle!(fiber))
    previous = fiber.task
    fiber.task = task
    try
        preparelifecycle!(action,fiber)
        schedule(task)
    catch
        fiber.task = previous
        rethrow()
    end
    nothing
end
launchlifecycle!(action::Union{RetainFiber,SettleFiber},fiber) = settlelifecycle!(action,fiber)
isrunning(::Nothing) = false
isrunning(task::Task) = !istaskdone(task)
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
function requestepoch!(fiber::Fiber,target)
    if !isequal(target,fiber.target)
        fiber.target = target
        _drive!(fiber)
    end
    fiber
end
function reconcile!(fiber::Fiber)
    if !isnothing(fiber.uid) && isnothing(fiber.error)
        requestepoch!(fiber,dependencyepoch(fiber,fiber.revision))
    end
    fiber
end
function replaceepoch!(fiber::Fiber;context=fiber.ctx)
    fiber.error = nothing
    fiber.revision += 1
    emit(context,"internal/replace",fiber)
    reconcile!(fiber)
end

function Base.wait(fiber::Fiber)
    while isrunning(fiber.task)
        task = fiber.task
        fetch(task)
    end
    resolvecompletion(fiber.task)
    isnothing(fiber.error) || throw(fiber.error)
    fiber
end
Base.fetch(fiber::Fiber) = wait(fiber)
function retirefiber!(fiber::Fiber)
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
function disposecompletion(fiber::Fiber)
    dispose(fiber)
    fiber.task
end
Base.close(value::Union{Context,Fiber,EffectHandle}) = dispose(value)

function restartfiber!(fiber::Fiber,::Nothing)
    fiber.target = (fiber.revision,)
    _drive!(fiber)
end
restartfiber!(fiber::Fiber,component) = reconcile!(fiber)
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
    acknowledgeconfig!(fiber,config)
    fiber.error = nothing
    result = loaded ? _updatehooks(fiber,resolved,() -> restart(fiber)) : restart(fiber)
    finishupdate(result,fiber)
end
update(context::Context,config;kwargs...) = update(context.fiber,config;kwargs...)
