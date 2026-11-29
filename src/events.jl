export on, once, emit, parallel, serial, bail, waterfall, dispatch, isbailed, EventFailures, DisposableList, register!
public eventdefaults!, haslisteners, localwaterfall

mutable struct EventHook
    context::Context
    callback::Any
    global_listener::Bool
    removed::Bool
end
struct EventState
    hooks::Dict{Any,Vector{EventHook}}
    owners::IdDict{Any,Dict{Any,Vector{EventHook}}}
end
EventState() = EventState(Dict{Any,Vector{EventHook}}(),IdDict{Any,Dict{Any,Vector{EventHook}}}())
const _EMPTY_HOOKS = EventHook[]
eventstate(context) = attachment!(EventState,context,EventState)::EventState
haslisteners(context,name) = !isempty(get(eventstate(context).hooks,name,_EMPTY_HOOKS))
function eventdefaults!(context,declarations)
    state = eventstate(context)
    for declaration in declarations
        hook = EventHook(context,declaration.callback,declaration.global_listener,false)
        inserthook!(RuntimeHooks(state,declaration.name),hook,false)
    end
    nothing
end

struct EventFailures <: Exception
    event::Any
    errors::Vector{Any}
end
Base.showerror(io::IO,error::EventFailures) = print(io,"one or more listeners of event ",repr(error.event)," failed: ",join(sprint.(showerror,error.errors),"; "))
isbailed(value) = value !== nothing && value !== false
islive(hook) = !hook.removed

# Selection is separate from invocation. Published hook vectors are snapshots;
# each snapshot still observes removal tokens when its next listener is reached.
eventpredicate(thisarg,filter) = filter
eventpredicate(thisarg::Context,::Nothing) = metadata(thisarg,:filter,nothing)
selecthooks(hooks,::Nothing) = hooks
selecthooks(hooks,predicate) = [hook for hook in hooks if hook.global_listener || predicate(hook.context)]
function _eventhooks(context::Context,name;thisarg=nothing,filter=nothing)
    selecthooks(get(eventstate(context).hooks,name,_EMPTY_HOOKS),eventpredicate(thisarg,filter))
end
invokecontextual(callback,::Nothing,values) = callback(values...)
invokecontextual(callback,thisarg,values) = applicable(callback,thisarg,values...) ? callback(thisarg,values...) : callback(values...)
function _invokehook_atworld(hook::EventHook,args...;thisarg=nothing)
    values = map(value -> scoped(value,hook.context),args)
    invokecontextual(hook.callback,thisarg,values)
end
_invokehook(hook::EventHook,args...;thisarg=nothing) = invokecallback(_invokehook_atworld,hook,args...;thisarg)
ispublicevent(name) = true
ispublicevent(name::AbstractString) = !startswith(name,"internal/")
function _dispatchnotice(context,mode,name,args,thisarg)
    if ispublicevent(name) && haslisteners(context,"internal/dispatch")
        emit(context,"internal/dispatch",mode,name,args,thisarg)
    end
    nothing
end

struct FiberHooks{N}
    state::EventState
    owner::Any
    name::N
end
struct RuntimeHooks{N}
    state::EventState
    name::N
end
listenerstore(context,name,global_listener) = name == "internal/update" && !global_listener ? FiberHooks(eventstate(context),contextfiber(context),name) : RuntimeHooks(eventstate(context),name)
ownerhooks(::Nothing,name) = _EMPTY_HOOKS
ownerhooks(hooks::AbstractDict,name) = get(hooks,name,_EMPTY_HOOKS)
registeredhooks(store::FiberHooks) = ownerhooks(get(store.state.owners,store.owner,nothing),store.name)
registeredhooks(store::RuntimeHooks) = get(store.state.hooks,store.name,_EMPTY_HOOKS)
function publishhooks!(store::FiberHooks,hooks)
    owned = get!(() -> Dict{Any,Vector{EventHook}}(),store.state.owners,store.owner)
    isempty(hooks) ? delete!(owned,store.name) : (owned[store.name] = hooks)
    isempty(owned) && delete!(store.state.owners,store.owner)
    hooks
end
publishhooks!(store::RuntimeHooks,hooks) = (store.state.hooks[store.name] = hooks)
insertordered!(values,value,prepend) = prepend ? pushfirst!(values,value) : push!(values,value)
function inserthook!(store,hook,prepend)
    publishhooks!(store,insertordered!(copy(registeredhooks(store)),hook,prepend))
    nothing
end
function removehook!(store,hook)
    hook.removed = true
    publishhooks!(store,filter(item -> item !== hook,registeredhooks(store)))
    nothing
end
function ownlistener(context,name,callback,prepend,global_listener)
    store = listenerstore(context,name,global_listener)
    hook = EventHook(context,callback,global_listener,false)
    effect(context;label="on($(repr(name)))") do
        inserthook!(store,hook,prepend)
        () -> removehook!(store,hook)
    end
end
function on(context::Context,name,callback;prepend=false,global_listener=false,var"global"=global_listener)
    assertactive(context)
    options = NamedTuple{(:prepend,:global,:global_listener)}((prepend,var"global",var"global"))
    override = bail(context,"internal/listener",name,callback,options;thisarg=context)
    if isbailed(override)
        override
    else
        ownlistener(context,name,callback,prepend,var"global")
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

eventresults(hooks,args,thisarg) = (_invokehook(hook,args...;thisarg) for hook in Iterators.filter(islive,hooks))
firstevent(::Nothing) = nothing
firstevent(item::Tuple) = first(item)
firstbailed(values) = firstevent(iterate(Iterators.filter(isbailed,values)))
function emit(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:emit,name,args,thisarg)
    for hook in _eventhooks(context,name;thisarg,filter)
        islive(hook) && _invokehook(hook,args...;thisarg)
    end
    nothing
end
function bail(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:bail,name,args,thisarg)
    firstbailed(eventresults(_eventhooks(context,name;thisarg,filter),args,thisarg))
end

# Parallel starts every independent listener before settling any deferred result.
# Failures retain listener indices, so asynchronous completion cannot reorder them.
rememberpending!(pending,index,result) = nothing
rememberpending!(pending,index,result::DeferredResult) = push!(pending,index => result)
listenerfailure(error) = error
listenerfailure(error::TaskFailedException) = error.task.exception
function startlistener!(pending,errors,index,hook,args,thisarg)
    try
        rememberpending!(pending,index,_invokehook(hook,args...;thisarg))
    catch error
        push!(errors,index => error)
    end
    nothing
end
function settlelistener!(errors,index,result)
    try
        resolvecompletion(result)
    catch error
        push!(errors,index => listenerfailure(error))
    end
    nothing
end
function finishparallel!(name,pending,errors)
    foreach(pair -> settlelistener!(errors,first(pair),last(pair)),pending)
    isempty(errors) || throw(EventFailures(name,Any[last(pair) for pair in sort!(errors;by=first)]))
    nothing
end
function parallel(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:parallel,name,args,thisarg)
    pending,errors = Pair{Int,Any}[],Pair{Int,Any}[]
    listeners = Iterators.filter(pair -> islive(last(pair)),enumerate(_eventhooks(context,name;thisarg,filter)))
    foreach(pair -> startlistener!(pending,errors,first(pair),last(pair),args,thisarg),listeners)
    finish = () -> finishparallel!(name,pending,errors)
    isempty(pending) ? finish() : runtask(finish)
end

# Serial is the first nonempty result of an ordered effect fold. One task resumes
# the fold after its first deferred listener; synchronous prefixes stay synchronous.
function awaitserial(result,remaining)
    answer = resolvecompletion(result)
    isbailed(answer) ? answer : firstbailed((resolvecompletion(value) for value in remaining))
end
serialcontinuation(result,remaining) = result
serialcontinuation(result::DeferredResult,remaining) = runtask(() -> awaitserial(result,remaining))
serialprefix(::Nothing,results) = nothing
serialprefix(item::Tuple,results) = serialcontinuation(first(item),Iterators.rest(results,last(item)))
function serial(context::Context,name,args...;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,:serial,name,args,thisarg)
    results = Iterators.filter(isbailed,eventresults(_eventhooks(context,name;thisarg,filter),args,thisarg))
    serialprefix(iterate(results),results)
end

struct EventChain{H,A,T,S}
    hooks::H
    arguments::A
    terminal::T
    thisarg::S
end
mutable struct EventContinuation{C}
    chain::C
    index::Int
    called::Bool
end
function (next::EventContinuation)()
    !next.called || throw(ArgumentError("next() called multiple times"))
    next.called = true
    advanceevent(next.chain,next.index)
end
eventlink(::Nothing,chain) = chain.terminal()
function eventlink(index::Integer,chain)
    next = EventContinuation(chain,index+1,false)
    _invokehook(chain.hooks[index],chain.arguments...,next;thisarg=chain.thisarg)
end
advanceevent(chain,index) = eventlink(findnext(islive,chain.hooks,index),chain)
_waterfall(hooks,args,terminal;thisarg=nothing) = advanceevent(EventChain(hooks,args,terminal,thisarg),1)
waterfallarguments(terminal,args) = (args,terminal)
waterfallarguments(::Nothing,::Tuple{}) = throw(ArgumentError("waterfall requires a terminal continuation"))
waterfallarguments(::Nothing,args::Tuple) = (Base.front(args),last(args))
function waterfall(context::Context,name,args...;terminal=nothing,thisarg=nothing,filter=nothing)
    arguments,last = waterfallarguments(terminal,args)
    _dispatchnotice(context,:waterfall,name,arguments,thisarg)
    _waterfall(_eventhooks(context,name;thisarg,filter),arguments,last;thisarg)
end
function localwaterfall(context,owner,name,args...;terminal,thisarg=nothing)
    hooks = registeredhooks(FiberHooks(eventstate(context),owner,name))
    _waterfall(hooks,args,terminal;thisarg)
end
retireddispatch(::Val,args) = nothing
retireddispatch(::Val{:waterfall},args) = last(args)()
dispatchhook(hook,mode,args,thisarg) = hook.removed ? retireddispatch(Val(mode),args) : _invokehook(hook,args...;thisarg)
function dispatch(context::Context,mode,name;thisarg=nothing,filter=nothing)
    _dispatchnotice(context,mode,name,(),thisarg)
    [(args...) -> dispatchhook(hook,mode,args,thisarg) for hook in _eventhooks(context,name;thisarg,filter)]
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
removeregistration!(list::DisposableList,::Nothing) = false
removeregistration!(list::DisposableList,index::Integer) = (deleteat!(list.values,index); true)
function register!(list::DisposableList,value;prepend=false)
    list.nextid += 1
    id = list.nextid
    insertordered!(list.values,id => value,prepend)
    () -> removeregistration!(list,findfirst(pair -> first(pair)==id,list.values))
end
Base.push!(list::DisposableList,value) = register!(list,value)
Base.pushfirst!(list::DisposableList,value) = register!(list,value;prepend=true)
Base.delete!(list::DisposableList,value) = removeregistration!(list,findlast(pair -> last(pair) === value,list.values))
function Base.empty!(list::DisposableList)
    previous = collect(list)
    empty!(list.values)
    previous
end
