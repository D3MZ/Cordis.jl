export effect, EffectHandle, EffectSequence, stages, AsyncStages, asyncstages, runtask, dispose, restart, update, leak, geteffects

"Schedule cooperative work. Synchronous callbacks are never routed through this helper."
function runtask(callback)
    task = Task(callback)
    schedule(task)
    task
end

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

"An iterator plus the cleanup returned by normal completion."
struct EffectSequence{I,F}
    iterator::I
    finish::F
end
stages(iterator;finish=nothing) = EffectSequence(iterator,finish)

struct _StageYield
    value::Any
end
struct _StageDone
    value::Any
end
struct _StageFailure
    error::Any
end
struct _RetiredStage <: Exception end

"A demand-driven asynchronous initializer. The producer receives a yield-cleanup function."
struct AsyncStages{F}
    producer::F
end
asyncstages(producer) = AsyncStages(producer)

_awaitresult(value) = value
_awaitresult(value::Task) = fetch(value)
_awaitresult(value::Fiber) = wait(value)
_awaitresult(value::EffectHandle) = wait(value)

function _collectinverse(collect,value)
    value === nothing && return
    _entry(applicable,value) || throw(ArgumentError("Invalid effect: expected a cleanup callable"))
    collect(value)
end
function _consume_async(sequence::AsyncStages,collect,valid)
    runtask() do
        valid() || return nothing
        output = Channel{Any}(1)
        demand = Channel{Bool}(1)
        producer = runtask() do
            emitstage = value -> begin
                put!(output,_StageYield(value))
                take!(demand) || throw(_RetiredStage())
                nothing
            end
            try
                result = sequence.producer(emitstage)
                result = _awaitresult(result)
                put!(output,_StageDone(result))
            catch error
                put!(output,error isa _RetiredStage ? _StageDone(nothing) : _StageFailure(error))
            end
        end
        while true
            item = take!(output)
            if item isa _StageFailure
                wait(producer)
                throw(item.error)
            elseif item isa _StageDone
                _collectinverse(collect,item.value)
                wait(producer)
                return nothing
            end
            try
                _collectinverse(collect,item.value)
            catch error
                put!(demand,false)
                wait(producer)
                throw(error)
            end
            continuing = valid()
            put!(demand,continuing)
            if !continuing
                final = take!(output)
                wait(producer)
                final isa _StageFailure && throw(final.error)
                return nothing
            end
        end
    end
end
function _consume(value,collect,valid)
    _entry(_consume_atworld,value,collect,valid)
end
function _consume_atworld(value,collect,valid)
    value === nothing && return nothing
    if value isa Task
        return runtask(() -> _collectinverse(collect,fetch(value)))
    elseif value isa AsyncStages
        return _consume_async(value,collect,valid)
    elseif value isa EffectSequence
        for inverse in value.iterator
            _collectinverse(collect,inverse)
        end
        _collectinverse(collect,value.finish)
        return nothing
    elseif applicable(value)
        collect(value)
        return nothing
    elseif applicable(iterate,value)
        for inverse in value
            _collectinverse(collect,inverse)
        end
        return nothing
    end
    throw(ArgumentError("Invalid effect"))
end

function leak(context::Context,handle)
    index = findfirst(value->value === handle,context.fiber.effects)
    index === nothing && return false
    deleteat!(context.fiber.effects,index)
    true
end
leak(fiber::Fiber,handle) = leak(fiber.ctx,handle)

function _runinverses(inverses)
    for (index,inverse) in enumerate(inverses)
        result = _entry(inverse)
        if result isa Union{Task,Fiber,EffectHandle}
            return runtask() do
                _awaitresult(result)
                for remaining in @view inverses[index+1:end]
                    _awaitresult(_entry(remaining))
                end
                nothing
            end
        end
    end
    nothing
end

function effect(context::Context,acquire;label="anonymous")
    assertactive(context)
    handle = EffectHandle(context,string(label),Any[],Any[],true,nothing,nothing,nothing)
    collect = inverse -> begin
        push!(handle.inverses,inverse)
        leak(context,inverse)
        inverse isa EffectHandle && push!(handle.children,inverse)
        nothing
    end
    try
        handle.setup = _consume(_entry(acquire),collect,()->handle.active)
    catch error
        handle.active = false
        _awaitresult(_runinverses(reverse(handle.inverses)))
        empty!(handle.inverses)
        rethrow()
    end
    push!(context.fiber.effects,handle)
    if handle.setup !== nothing
        setup = handle.setup
        handle.setup = runtask() do
            try
                fetch(setup)
            catch error
                handle.error = error isa TaskFailedException ? error.task.exception : error
                try
                    _awaitresult(_runinverses(reverse(handle.inverses)))
                catch cleanup_error
                    _logerror(context,cleanup_error)
                end
                empty!(handle.inverses)
                leak(context,handle)
                throw(handle.error)
            end
        end
    end
    handle
end
effect(acquire,context::Context;kwargs...) = effect(context,acquire;kwargs...)

function dispose(handle::EffectHandle)
    handle.active || return handle
    handle.active = false
    leak(handle.owner,handle)
    cleanup = () -> begin
        inverses = reverse(copy(handle.inverses))
        empty!(handle.inverses)
        _runinverses(inverses)
    end
    if handle.setup !== nothing && !istaskdone(handle.setup)
        handle.cleanup = runtask() do
            try
                fetch(handle.setup)
            catch
                return nothing
            end
            _awaitresult(cleanup())
        end
    else
        handle.cleanup = cleanup()
    end
    handle
end
(handle::EffectHandle)() = dispose(handle)
function Base.wait(handle::EffectHandle)
    task = handle.active ? handle.setup : handle.cleanup
    task === nothing || fetch(task)
    handle.error === nothing || throw(handle.error)
    handle
end
Base.fetch(handle::EffectHandle) = wait(handle)
geteffects(fiber::Fiber) = [(label=handle.label,children=_effectchildren(handle)) for handle in fiber.effects if handle isa EffectHandle]
_effectchildren(handle::EffectHandle) = [(label=child.label,children=_effectchildren(child)) for child in handle.children]
geteffects(context::Context) = geteffects(context.fiber)

function _drain!(fiber::Fiber)
    for binding in copy(fiber.provisions)
        isempty(binding.dependents) || wait(binding.drained)
    end
    disposables = reverse(copy(fiber.effects))
    empty!(fiber.effects)
    pending = Any[]
    for inverse in disposables
        try
            result = _entry(inverse)
            result isa Union{Task,Fiber,EffectHandle} && push!(pending,result)
        catch error
            _logerror(fiber.ctx,error)
        end
    end
    for result in pending
        try
            _awaitresult(result)
        catch error
            _logerror(fiber.ctx,error)
        end
    end
    for binding in values(something(fiber.committed,Dict{String,Any}()))
        delete!(binding.dependents,fiber)
        isempty(binding.dependents) && notify(binding.drained)
    end
    fiber.committed = nothing
    fiber.epoch = nothing
    nothing
end

function _prepareload!(fiber::Fiber)
    fiber.epoch = fiber.target
    fiber.committed = copy(fiber.candidate)
    for binding in values(fiber.committed)
        binding.ctx.fiber === fiber && continue
        isempty(binding.dependents) && reset(binding.drained)
        binding.dependents[fiber] = nothing
    end
    _state!(fiber,:loading)
end
_current(fiber::Fiber) = isequal(fiber.epoch,fiber.target) && fiber.uid !== nothing && fiber.error === nothing
function _drive!(fiber::Fiber)
    fiber.task !== nothing && !istaskdone(fiber.task) && return fiber
    if fiber.committed !== nothing
        _current(fiber) && return fiber
    elseif fiber.uid === nothing || fiber.error !== nothing || fiber.target === nothing
        _state!(fiber,fiber.uid === nothing ? :disposed : fiber.error !== nothing ? :failed : :pending)
        return fiber
    end
    task = Task() do
        try
            while true
                if fiber.committed !== nothing && !_current(fiber)
                    _state!(fiber,:unloading)
                    _drain!(fiber)
                end
                if fiber.uid === nothing || fiber.error !== nothing || fiber.target === nothing
                    _state!(fiber,fiber.uid === nothing ? :disposed : fiber.error !== nothing ? :failed : :pending)
                    break
                end
                fiber.committed === nothing && _prepareload!(fiber)
                episode = fiber.epoch
                try
                    # Initialization starts at a cooperative boundary, including reloads.
                    yield()
                    if _current(fiber)
                        value = fiber.component === nothing ? nothing : _initialize(fiber.component,fiber.ctx,_resolved(fiber,fiber.config))
                        task = _consume(value,inverse->push!(fiber.effects,inverse),()->isequal(fiber.target,episode) && fiber.uid !== nothing)
                        task === nothing || fetch(task)
                    end
                catch error
                    error = error isa TaskFailedException ? error.task.exception : error
                    _logerror(fiber.ctx,error)
                    if isequal(fiber.target,episode)
                        fiber.error = error
                        fiber.target = nothing
                    end
                end
                if _current(fiber)
                    _state!(fiber,:active)
                    # A status listener can request a new target synchronously.
                    _current(fiber) && break
                end
            end
        finally
            fiber.task = nothing
        end
        nothing
    end
    fiber.task = task
    try
        # Set the running marker before status hooks can reenter lifecycle methods.
        fiber.committed === nothing ? _prepareload!(fiber) : _state!(fiber,:unloading)
        schedule(task)
    catch
        fiber.task = nothing
        rethrow()
    end
    fiber
end

function Base.wait(fiber::Fiber)
    while fiber.task !== nothing
        task = fiber.task
        task === current_task() && throw(ArgumentError("cannot await a fiber from its own lifecycle callback"))
        fetch(task)
    end
    fiber.error === nothing || throw(fiber.error)
    fiber
end
Base.fetch(fiber::Fiber) = wait(fiber)
function dispose(fiber::Fiber)
    fiber.component === nothing && return restart(fiber)
    fiber.uid === nothing && return fiber
    fiber.uid = nothing
    _emitinternal(fiber.ctx,"internal/plugin",fiber)
    fiber.ondispose === nothing || _entry(fiber.ondispose,fiber)
    filter!(other->other !== fiber,fiber.runtime.fibers)
    isempty(fiber.runtime.fibers) && delete!(fiber.ctx.runtime.implementations,fiber.component.callback)
    fiber.ownerhandle === nothing || leak(fiber.parent,fiber.ownerhandle)
    fiber.target = nothing
    _drive!(fiber)
    fiber
end
dispose(context::Context) = dispose(context.fiber)
Base.close(value::Union{Context,Fiber,EffectHandle}) = dispose(value)
function restart(fiber::Fiber)
    assertactive(fiber)
    fiber.revision += 1
    if fiber.component === nothing
        fiber.target = (fiber.revision,)
        _drive!(fiber)
    else
        _refresh!(fiber)
    end
    fiber
end
restart(context::Context) = restart(context.fiber)
function update(fiber::Fiber,config;no_save=false,noSave=no_save)
    assertactive(fiber)
    loaded = fiber.target !== nothing
    resolved = loaded ? _resolved(fiber,config) : nothing
    noSave || fiber.onconfig === nothing || _entry(fiber.onconfig,config)
    fiber.config = config
    fiber.error = nothing
    if loaded
        result = _updatehooks(fiber,resolved,()->restart(fiber))
        result isa Task && return runtask(()->(_awaitresult(result);wait(fiber)))
    else
        restart(fiber)
    end
    fiber
end
update(context::Context,config;kwargs...) = update(context.fiber,config;kwargs...)
