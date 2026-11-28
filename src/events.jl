export on, once, emit, parallel, serial, bail, waterfall, dispatch, isbailed, EventFailures, DisposableList, register!

mutable struct EventHook
    context::Context
    callback::Any
    global_listener::Bool
    removed::Bool
end
function _initevents!(context::Context)
    context.runtime.hooks["internal/config"] = Any[EventHook(context,(fiber,next)->fiber.component === nothing ? next() : fiber.component.configure(next()),false,false)]
    context.runtime.hooks["internal/update"] = Any[EventHook(context,(fiber,config,next)->_waterfall(fiber.hooks,(config,),next;thisarg=fiber),true,false)]
    nothing
end
struct EventFailures <: Exception
    event::Any
    errors::Vector{Any}
end
Base.showerror(io::IO,error::EventFailures) = print(io,"one or more listeners of event ",repr(error.event)," failed: ",join(sprint.(showerror,error.errors),"; "))
isbailed(value) = value !== nothing && value !== false

function _eventhooks(context::Context,name;thisarg=nothing,filter=nothing)
    predicate = filter === nothing && thisarg isa Context ? metadata(thisarg,:filter,nothing) : filter
    hooks = get(context.runtime.hooks,name,_EMPTY_HOOKS)
    predicate === nothing ? hooks : [hook for hook in hooks if hook.global_listener || predicate(hook.context)]
end
function _invokehook(hook::EventHook,args...;thisarg=nothing)
    _entry(_invokehook_atworld,hook,args...;thisarg)
end
function _invokehook_atworld(hook::EventHook,args...;thisarg=nothing)
    values = map(value->scoped(value,hook.context),args)
    thisarg !== nothing && applicable(hook.callback,thisarg,values...) ? hook.callback(thisarg,values...) : hook.callback(values...)
end
function _dispatchnotice(context,mode,name,args,thisarg)
    name isa AbstractString && startswith(name,"internal/") && return
    isempty(get(context.runtime.hooks,"internal/dispatch",_EMPTY_HOOKS)) && return
    emit(context,"internal/dispatch",mode,name,args,thisarg)
end
function _emitinternal(context::Context,name,args...)
    isempty(get(context.runtime.hooks,name,_EMPTY_HOOKS)) || emit(context,name,args...)
    nothing
end

function on(context::Context,name,callback;prepend=false,global_listener=false,var"global"=global_listener)
    assertactive(context)
    options = NamedTuple{(:prepend,:global,:global_listener)}((prepend,var"global",var"global"))
    override = bail(context,"internal/listener",name,callback,options;thisarg=context)
    override === nothing || override === false || return override
    local_update = name == "internal/update" && !var"global"
    currenthooks = () -> local_update ? context.fiber.hooks : get(context.runtime.hooks,name,_EMPTY_HOOKS)
    publish = hooks -> begin
        local_update ? (context.fiber.hooks = hooks) : (context.runtime.hooks[name] = hooks)
        nothing
    end
    hook = EventHook(context,callback,var"global",false)
    effect(context;label="on($(repr(name)))") do
        hooks = copy(currenthooks())
        prepend ? pushfirst!(hooks,hook) : push!(hooks,hook)
        publish(hooks)
        () -> begin
            hook.removed = true
            publish(filter(item->item !== hook,currenthooks()))
            nothing
        end
    end
end
on(callback,context::Context,name;kwargs...) = on(context,name,callback;kwargs...)
function once(context::Context,name,callback;kwargs...)
    handle = Ref{Any}(nothing)
    handle[] = on(context,name;kwargs...) do args...
        dispose(handle[])
        callback(args...)
    end
end
once(callback,context::Context,name;kwargs...) = once(context,name,callback;kwargs...)

function emit(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:emit,name,args,thisarg)
    for hook in _eventhooks(context,name;thisarg,filter)
        hook.removed || _invokehook(hook,args...;thisarg)
    end
    nothing
end
function bail(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:bail,name,args,thisarg)
    for hook in _eventhooks(context,name;thisarg,filter)
        hook.removed && continue
        result = _invokehook(hook,args...;thisarg)
        isbailed(result) && return result
    end
    nothing
end
function parallel(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:parallel,name,args,thisarg)
    pending = Pair{Int,Any}[]
    errors = Pair{Int,Any}[]
    for (index,hook) in enumerate(_eventhooks(context,name;thisarg,filter))
        hook.removed && continue
        try
            result = _invokehook(hook,args...;thisarg)
            result isa Union{Task,Fiber,EffectHandle} && push!(pending,index=>result)
        catch error
            push!(errors,index=>error)
        end
    end
    finish = () -> begin
        for (index,result) in pending
            try
                _awaitresult(result)
            catch error
                push!(errors,index=>(error isa TaskFailedException ? error.task.exception : error))
            end
        end
        isempty(errors) || throw(EventFailures(name,Any[last(pair) for pair in sort!(errors;by=first)]))
        nothing
    end
    isempty(pending) ? finish() : runtask(finish)
end
function serial(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:serial,name,args,thisarg)
    hooks = _eventhooks(context,name;thisarg,filter)
    function advance(index)
        while index <= length(hooks)
            hook = hooks[index]
            index += 1
            hook.removed && continue
            result = _invokehook(hook,args...;thisarg)
            if result isa Union{Task,Fiber,EffectHandle}
                return runtask() do
                    answer = _awaitresult(result)
                    isbailed(answer) ? answer : _awaitresult(advance(index))
                end
            end
            isbailed(result) && return result
        end
        nothing
    end
    advance(1)
end
function _waterfall(hooks,args,terminal;thisarg=nothing)
    function advance(index)
        while index <= length(hooks) && hooks[index].removed
            index += 1
        end
        index > length(hooks) && return terminal()
        hook = hooks[index]
        called = Ref(false)
        next = () -> begin
            called[] && throw(ArgumentError("next() called multiple times"))
            called[] = true
            advance(index+1)
        end
        _invokehook(hook,args...,next;thisarg)
    end
    advance(1)
end
function waterfall(context::Context,name,args...;terminal=nothing,thisarg=nothing,filter=nothing)
    if terminal === nothing
        isempty(args) && throw(ArgumentError("waterfall requires a terminal continuation"))
        terminal = last(args)
        args = Base.front(args)
    end
    _dispatchnotice(context,:waterfall,name,args,thisarg)
    _waterfall(_eventhooks(context,name;thisarg,filter),args,terminal;thisarg)
end
function _updatehooks(fiber::Fiber,config,terminal)
    waterfall(fiber.ctx,"internal/update",config;terminal,thisarg=fiber)
end
function dispatch(context::Context,mode,name;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,mode,name,(),thisarg)
    [((args...)->hook.removed ? (mode === :waterfall ? last(args)() : nothing) : _invokehook(hook,args...;thisarg)) for hook in _eventhooks(context,name;thisarg,filter)]
end

"Ordered identity-based registrations with idempotent removal tokens."
mutable struct DisposableList{T}
    values::Vector{Pair{UInt64,T}}
    nextid::UInt64
end
DisposableList{T}() where T = DisposableList{T}(Pair{UInt64,T}[],0)
DisposableList() = DisposableList{Any}()
Base.length(list::DisposableList) = length(list.values)
Base.iterate(list::DisposableList,state=1) = state > length(list.values) ? nothing : (last(list.values[state]),state+1)
function register!(list::DisposableList,value;prepend=false)
    list.nextid += 1
    id = list.nextid
    prepend ? pushfirst!(list.values,id=>value) : push!(list.values,id=>value)
    () -> begin
        index = findfirst(pair->first(pair)==id,list.values)
        index === nothing && return false
        deleteat!(list.values,index)
        true
    end
end
Base.push!(list::DisposableList,value) = register!(list,value)
Base.pushfirst!(list::DisposableList,value) = register!(list,value;prepend=true)
function Base.delete!(list::DisposableList,value)
    index = findlast(pair->last(pair) === value,list.values)
    index === nothing && return false
    deleteat!(list.values,index)
    true
end
function Base.empty!(list::DisposableList)
    previous = collect(list)
    empty!(list.values)
    previous
end
