import Base: bind, replace!

export Context, Component, Fiber, Binding, Realm, Implementation, CordisError, ValidationError
export use, plugin, inject, provide, service, rawservice, setservice!, resolvebinding, derive, isolate, intercept
export metadata, interception, interceptionchain, contextfiber, rootcontext, assertactive
export initialize, scoped, tracked, BoundService, servicecall, invocation, bind, extendservice, Namespace, namespace, accessor, mixin, inspect
export replace!, transfer!, remap!, notify!

"A fresh service realm. Reusing a Realm deliberately shares a binding."
struct Realm
    id::UInt64
    label::String
end
const _realm_counter = Threads.Atomic{UInt64}(0)
const _EMPTY_HOOKS = Any[]
struct _Absent end
const _ABSENT = _Absent()
"Enter user code in its visible generation while keeping stable-world calls direct."
@inline function _entry(callback,args...;kwargs...)
    Base.tls_world_age() == Base.get_world_counter() ? callback(args...;kwargs...) : Base.invokelatest(callback,args...;kwargs...)
end
Realm(label="") = Realm(Threads.atomic_add!(_realm_counter, UInt64(1)) + UInt64(1), string(label))

mutable struct Runtime
    counter::UInt64
    bindingcounter::UInt64
    bindings::Dict{Any,Any}
    properties::Dict{String,Any}
    implementations::IdDict{Any,Any}
    aliases::IdDict{Any,Any}
    hooks::Dict{Any,Vector{Any}}
    logs::Any
end
Runtime() = Runtime(0, 0, Dict{Any,Any}(), Dict{String,Any}(), IdDict{Any,Any}(), IdDict{Any,Any}(), Dict{Any,Vector{Any}}(), nothing)

mutable struct Context
    runtime::Runtime
    parent::Union{Nothing,Context}
    fiber::Any
    realms::Dict{String,Any}
    interceptions::Dict{String,Any}
    metadata::Dict{Symbol,Any}
    definition::Union{Nothing,Context}
end

struct Component{F,C}
    callback::F
    name::String
    inject::Dict{String,Any}
    configure::C
end
_requirements(names::Union{Tuple,AbstractVector,AbstractSet}) = Dict{String,Any}(string(name) => nothing for name in names)
_requirements(values::Union{AbstractDict,NamedTuple}) = Dict{String,Any}(string(name) => value for (name,value) in pairs(values))
_requirements(::Nothing) = Dict{String,Any}()
Component(callback; name=string(nameof(typeof(callback))), inject=nothing, config=identity, configure=config) = Component(callback, string(name), _requirements(inject), configure)
Component(component::Component; kwargs...) = isempty(kwargs) ? component : Component(component.callback; name=get(kwargs,:name,component.name), inject=get(kwargs,:inject,component.inject), configure=get(kwargs,:configure,get(kwargs,:config,component.configure)))

mutable struct Implementation
    component::Any
    fibers::Vector{Any}
end

mutable struct Fiber
    uid::Union{Nothing,UInt64}
    ctx::Context
    parent::Context
    component::Any
    runtime::Any
    config::Any
    inject::Dict{String,Any}
    state::Symbol
    revision::UInt64
    target::Any
    epoch::Any
    candidate::Dict{String,Any}
    committed::Union{Nothing,Dict{String,Any}}
    provisions::Vector{Any}
    effects::Vector{Any}
    hooks::Vector{Any}
    task::Union{Nothing,Task}
    error::Any
    ownerhandle::Any
    onconfig::Any
    ondispose::Any
    transform::Any
end

mutable struct Binding
    uid::UInt64
    name::String
    ctx::Context
    value::Any
    check::Any
    realm::Any
    dependents::IdDict{Any,Nothing}
    drained::Base.Event
    withdrawn::Bool
end

struct CordisError <: Exception
    code::Symbol
    message::String
end
Base.showerror(io::IO,error::CordisError) = print(io,error.message)
struct ValidationError <: Exception
    issues::Vector{Any}
end
_issuefield(issue,key,default=nothing) = issue isa AbstractDict ? get(issue,key,get(issue,string(key),default)) : hasproperty(issue,key) ? getproperty(issue,key) : default
function Base.showerror(io::IO,error::ValidationError)
    print(io,"invalid config:")
    for issue in error.issues
        print(io,"\n  - ",_issuefield(issue,:message,issue))
        path = _issuefield(issue,:path,nothing)
        path === nothing || isempty(path) || print(io," (at ",join((_issuefield(segment,:key,segment) for segment in path),'.'),")")
    end
end

function Context()
    context = Context(Runtime(),nothing,nothing,Dict{String,Any}(),Dict{String,Any}(),Dict{Symbol,Any}(),nothing)
    fiber = Fiber(0,context,context,nothing,nothing,nothing,Dict{String,Any}(),:active,0,(UInt64(0),),(UInt64(0),),Dict{String,Any}(),Dict{String,Any}(),Any[],Any[],Any[],nothing,nothing,nothing,nothing,nothing,nothing)
    context.fiber = fiber
    _initlogging!(context)
    _initevents!(context)
    context
end

contextfiber(context::Context) = getfield(context,:fiber)
rootcontext(context::Context) = context.parent === nothing ? context : rootcontext(context.parent)
function derive(context::Context; definition=context.definition, metadata...)
    Context(context.runtime,context,context.fiber,Dict{String,Any}(),Dict{String,Any}(),Dict{Symbol,Any}(metadata),definition)
end
derive(context::Context, properties::Union{NamedTuple,AbstractDict}) = derive(context; (Symbol(key)=>value for (key,value) in pairs(properties))...)
function metadata(context::Context,key,default=nothing)
    name = Symbol(key)
    haskey(context.metadata,name) && return context.metadata[name]
    context.parent === nothing ? default : metadata(context.parent,name,default)
end
function isolate(context::Context,name,label=Realm(name))
    scope = derive(context)
    scope.realms[string(name)] = label
    scope
end
function intercept(context::Context,name,value)
    scope = derive(context)
    scope.interceptions[string(name)] = value
    scope
end
function _realm(context::Context,name::String)
    haskey(context.realms,name) && return context.realms[name]
    context.parent === nothing ? nothing : _realm(context.parent,name)
end
function assertactive(context::Context)
    context.fiber.uid === nothing && throw(CordisError(:INACTIVE_EFFECT,"cannot create effect on inactive context"))
    context
end
assertactive(fiber::Fiber) = assertactive(fiber.ctx)

"Resolve the published binding, independently of injection admission."
function resolvebinding(context::Context,name;strict=true)
    binding = get(context.runtime.bindings,_realm(context,string(name)),nothing)
    binding === nothing && return nothing
    strict && binding.ctx.fiber.state !== :active && return nothing
    binding
end
function _locate(context::Context,name::String)
    definition = context.definition === nothing ? context : context.definition
    realm = _realm(definition,name)
    current = definition
    fiber = definition.fiber
    while true
        for binding in Iterators.reverse(fiber.provisions)
            binding.name == name && _realm(binding.ctx,name) == realm && return (nothing,binding)
        end
        while current !== fiber.ctx
            haskey(current.realms,name) && return nothing
            current.parent === nothing && return nothing
            current = current.parent
        end
        binding = fiber.committed === nothing ? nothing : get(fiber.committed,name,nothing)
        (binding !== nothing || haskey(fiber.inject,name)) && return (fiber,binding)
        fiber.component === nothing && return nothing
        current = fiber.parent
        fiber = current.fiber
    end
end

"Context adaptation hook for native services. Adapters may specialize this method."
scoped(value,context::Context) = value
function _shadow(usecontext::Context,definition::Context)
    derive(usecontext;definition=definition)
end
function service(context::Context,name;strict=true,managed=true)
    key = string(name)
    definition = context.definition === nothing ? context : context.definition
    if managed && definition.fiber.component !== nothing
        lookup = () -> _managedservice(context,key)
        isempty(get(context.runtime.hooks,"internal/get",_EMPTY_HOOKS)) && return lookup()
        failure = CordisError(:MISSING_INJECT,"cannot get property \"$key\" without inject")
        return waterfall(context,"internal/get",context,key,failure;terminal=lookup)
    end
    binding = resolvebinding(context,key;strict)
    binding === nothing ? nothing : scoped(binding.value,_shadow(context,binding.ctx))
end
function _managedservice(context::Context,key::String)
        found = _locate(context,key)
        found === nothing && throw(CordisError(:MISSING_INJECT,"cannot get property \"$key\" without inject"))
        found[2] === nothing && throw(CordisError(:INACTIVE_SERVICE,"cannot get required service \"$key\" in inactive context"))
        binding = found[2]
        scoped(binding.value,_shadow(context,binding.ctx))
end
rawservice(context::Context,name;strict=true) = service(context,name;strict,managed=false)
function setservice!(context::Context,name,value)
    binding = resolvebinding(context,name;strict=false)
    binding === nothing && throw(CordisError(:MISSING_PROVIDE,"cannot set property \"$name\" without provide"))
    binding.ctx.fiber === context.fiber || throw(CordisError(:FOREIGN_PROVIDE,"cannot set property \"$name\" in multiple fibers"))
    binding.value = value
end

function provide(context::Context,name,value=nothing;check=nothing)
    key = string(name)
    effect(context;label="provide($key)") do
        property = get(context.runtime.properties,key,nothing)
        property === nothing || property === :service || throw(ArgumentError("property $key is already an accessor"))
        context.runtime.properties[key] = :service
        get!(rootcontext(context).realms,key) do
            Realm(key)
        end
        realm = _realm(context,key)
        haskey(context.runtime.bindings,realm) && throw(ArgumentError("service $key has already been registered"))
        context.runtime.bindingcounter += 1
        drained = Base.Event()
        notify(drained)
        binding = Binding(context.runtime.bindingcounter,key,context,value,check,realm,IdDict{Any,Nothing}(),drained,false)
        context.runtime.bindings[realm] = binding
        push!(context.fiber.provisions,binding)
        context.fiber.state === :active && notify!(context,[key])
        () -> begin
            binding.withdrawn = true
            get(context.runtime.bindings,binding.realm,nothing) === binding && delete!(context.runtime.bindings,binding.realm)
            notify!(isolate(context,key,binding.realm),[key])
            finish = () -> begin
                isempty(binding.dependents) || wait(binding.drained)
                filter!(other -> other !== binding,context.fiber.provisions)
                nothing
            end
            # A child may inherit admission without a direct dependency edge.
            # Retain the withdrawn provision for its already-started cleanup.
            runtask(finish)
        end
    end
end

function interceptionchain(context::Context,name)
    key = string(name)
    chain = Any[]
    current = context
    while true
        haskey(current.interceptions,key) && pushfirst!(chain,current.interceptions[key])
        current.parent === nothing && break
        current = current.parent
    end
    found = _locate(context,key)
    if found !== nothing && found[1] !== nothing
        value = get(found[1].inject,key,nothing)
        value === nothing || pushfirst!(chain,value)
    end
    chain
end
function _mergepolicy(values...)
    isempty(values) && return Dict{String,Any}()
    all(value -> value isa NamedTuple,values) && return merge(values...)
    result = Dict{Any,Any}()
    for value in values
        value === nothing && continue
        for (key,item) in pairs(value)
            result[key] = item
        end
    end
    result
end
interception(context::Context,name;merge=_mergepolicy) = merge(interceptionchain(context,name)...)

struct Namespace
    context::Context
    prefix::String
end
Base.getproperty(namespace::Namespace,key::Symbol) = key in (:context,:prefix) ? getfield(namespace,key) : service(namespace.context,namespace.prefix*string(key))
Base.setproperty!(namespace::Namespace,key::Symbol,value) = setservice!(namespace.context,namespace.prefix*string(key),value)

function Base.getproperty(context::Context,key::Symbol)
    key in fieldnames(Context) && return getfield(context,key)
    key === :root && return rootcontext(context)
    key === :std && return Namespace(context,"std:")
    key === :registry && return context.runtime.implementations
    key === :logger && return logger(context)
    property = get(context.runtime.properties,string(key),nothing)
    property isa NamedTuple && haskey(property,:get) && return property.get(context)
    value = metadata(context,key,_ABSENT)
    value !== _ABSENT && return value
    service(context,key;strict=false)
end
function Base.setproperty!(context::Context,key::Symbol,value)
    key in fieldnames(Context) && return setfield!(context,key,value)
    property = get(context.runtime.properties,string(key),nothing)
    if property isa NamedTuple && haskey(property,:set)
        property.set === nothing && throw(ArgumentError("property $key is read-only"))
        return property.set(context,value)
    end
    if property === nothing && context.fiber.component === nothing
        context.metadata[key] = value
        return value
    end
    terminal = () -> setservice!(context,key,value)
    isempty(get(context.runtime.hooks,"internal/set",_EMPTY_HOOKS)) && return terminal()
    failure = CordisError(:MISSING_PROVIDE,"cannot set property \"$key\" without provide")
    waterfall(context,"internal/set",context,string(key),value,failure;terminal)
end
function accessor(context::Context,name;get,set=nothing)
    key = string(name)
    effect(context;label="accessor($key)") do
        haskey(context.runtime.properties,key) && throw(ArgumentError("property $key is already declared"))
        context.runtime.properties[key] = (;get,set)
        () -> delete!(context.runtime.properties,key)
    end
end
namespace(context::Context,name) = accessor(context,name;get=ctx->Namespace(ctx,string(name)*":"))
function mixin(context::Context,source,aliases)
    entries = aliases isa AbstractVector || aliases isa Tuple ? (key=>key for key in aliases) : pairs(aliases)
    effect(context;label="mixin") do
        [accessor(context,target;get=ctx->getproperty(source isa Union{String,Symbol} ? service(ctx,source) : scoped(source,ctx),Symbol(key)),set=(ctx,value)->setproperty!(source isa Union{String,Symbol} ? service(ctx,source) : scoped(source,ctx),Symbol(key),value)) for (key,target) in entries]
    end
end

struct Tracked{T}
    value::T
    context::Context
    name::String
end
struct BoundService{T}
    value::T
    context::Context
    name::String
end
tracked(value,context::Context,name="") = Tracked(value,context,string(name))
scoped(value::Tracked,context::Context) = BoundService(value.value,_shadow(context,value.context),value.name)
scoped(value::BoundService,context::Context) = BoundService(value.value,_shadow(context,something(value.context.definition,value.context)),value.name)
_servicecall(value,context::Context,args...;kwargs...) = applicable(value,context,args...) ? value(context,args...;kwargs...) : value(args...;kwargs...)
servicecall(value,context::Context,args...;kwargs...) = _entry(_servicecall,value,context,args...;kwargs...)
(value::BoundService)(args...;kwargs...) = scoped(servicecall(value.value,value.context,args...;kwargs...),value.context)
function Base.getproperty(value::BoundService,key::Symbol)
    key in (:value,:context,:name) && return getfield(value,key)
    key === :ctx && return value.context
    associated = value.name*":"*string(key)
    haskey(value.context.runtime.properties,associated) && return getproperty(value.context,Symbol(associated))
    property = getproperty(value.value,key)
    property isa Function ? BoundService(property,value.context,"") : scoped(property,value.context)
end
function Base.setproperty!(value::BoundService,key::Symbol,item)
    associated = value.name*":"*string(key)
    haskey(value.context.runtime.properties,associated) && return setproperty!(value.context,Symbol(associated),item)
    setproperty!(value.value,key,item)
end
"Construct a shallow native service view; specialize this hook for custom constructors."
extendservice(value::T;properties...) where T = T((get(properties,key,getfield(value,key)) for key in fieldnames(T))...)
extendservice(value::BoundService;properties...) = BoundService(extendservice(value.value;properties...),value.context,value.name)
invocation(context::Context,name) = service(context,name)
bind(context::Context,callback) = (args...;kwargs...)->callback((scoped(arg,context) for arg in args)...;kwargs...)

initialize(value) = nothing
function _initialize(component::Component,context,config)
    _entry(_initialize_atworld,component,context,config)
end
function _initialize_atworld(component::Component,context,config)
    callback = component.callback
    if callback isa Type
        instance = applicable(callback,context,config) ? callback(context,config) : callback(context)
        return initialize(instance)
    end
    applicable(callback,context,config) ? callback(context,config) : callback(context)
end
function _component(context::Context,value)
    component = value isa Component ? value : Component(value)
    seen = IdDict{Any,Nothing}()
    while haskey(context.runtime.aliases,component.callback)
        haskey(seen,component.callback) && throw(ArgumentError("component replacement cycle"))
        seen[component.callback] = nothing
        component = context.runtime.aliases[component.callback]
    end
    component
end
function use(context::Context,value,config=nothing;commit=nothing,onconfig=commit,ondispose=nothing,resolve=nothing,transform=resolve)
    assertactive(context)
    component = _component(context,value)
    implementation = get!(context.runtime.implementations,component.callback) do
        Implementation(component,Any[])
    end
    context.runtime.counter += 1
    child = derive(context)
    fiber = Fiber(context.runtime.counter,child,context,implementation.component,implementation,config,copy(component.inject),:pending,0,nothing,nothing,Dict{String,Any}(),nothing,Any[],Any[],Any[],nothing,nothing,nothing,onconfig,ondispose,transform)
    child.fiber = fiber
    push!(implementation.fibers,fiber)
    fiber.ownerhandle = effect(context,()->()->dispose(fiber);label="use")
    _emitinternal(context,"internal/plugin",fiber)
    _checkbindings!(fiber,keys(fiber.inject))
    _refresh!(fiber)
    fiber
end
use(callback::Function,context::Context,config=nothing;kwargs...) = use(context,callback,config;kwargs...)
plugin(args...;kwargs...) = use(args...;kwargs...)
inject(context::Context,requirements,callback) = use(context,Component(callback;inject=requirements))
inject(callback,context::Context,requirements) = inject(context,requirements,callback)

function _state!(fiber::Fiber,state::Symbol)
    old = fiber.state
    fiber.state = state
    old === state && return
    _emitinternal(fiber.ctx,"internal/status",fiber,old)
    if old === :active || state === :active
        for binding in fiber.provisions
            get(fiber.ctx.runtime.bindings,binding.realm,nothing) === binding || continue
            notify!(isolate(fiber.ctx,binding.name,binding.realm),[binding.name])
        end
    end
end
function _checkbindings!(fiber::Fiber,names)
    for name in names
        binding = resolvebinding(fiber.ctx,name)
        accepted = binding !== nothing && try
            binding.check === nothing || _entry(_checkbinding,binding,fiber.ctx)
        catch error
            _logerror(binding.ctx,error)
            false
        end
        accepted ? (fiber.candidate[name] = binding) : delete!(fiber.candidate,name)
    end
    fiber
end
function _refresh!(fiber::Fiber)
    fiber.uid === nothing && return fiber
    fiber.error === nothing || return fiber
    target = length(fiber.candidate) == length(fiber.inject) ? (fiber.revision,(fiber.candidate[name].uid for name in keys(fiber.inject))...) : nothing
    isequal(target,fiber.target) && return fiber
    fiber.target = target
    _drive!(fiber)
    fiber
end
function _checkbinding(binding,context)
    value = scoped(binding.value,_shadow(context,binding.ctx))
    applicable(binding.check,value) ? binding.check(value) : binding.check()
end
function notify!(context::Context,names;filter=(target,name)->_realm(target,name)==_realm(context,name))
    names_ = string.(collect(names))
    for implementation in collect(values(context.runtime.implementations)), fiber in copy(implementation.fibers)
        affected = (name for name in names_ if haskey(fiber.inject,name) && filter(fiber.ctx,name))
        updated = false
        for name in affected
            _checkbindings!(fiber,(name,))
            updated = true
        end
        updated && _refresh!(fiber)
    end
    for name in names_
        binding = resolvebinding(context,name;strict=false)
        isempty(get(context.runtime.hooks,"internal/service",_EMPTY_HOOKS)) || emit(context,"internal/service",name,binding === nothing ? nothing : binding.value;thisarg=context,filter=target->filter(target,name))
    end
    nothing
end
notify!(context::Context,name::Union{String,Symbol}) = notify!(context,[name])

function _resolved(fiber::Fiber,config)
    _entry(_resolved_atworld,fiber,config)
end
function _resolved_atworld(fiber::Fiber,config)
    value = fiber.transform === nothing ? config : (applicable(fiber.transform,fiber.ctx,config) ? fiber.transform(fiber.ctx,config) : fiber.transform(config))
    result = waterfall(fiber.ctx,"internal/config",fiber;terminal=()->value)
    result isa Task && throw(ArgumentError("Async config validation is not supported"))
    result
end

function replace!(context::Context,old,new)
    previous = _component(context,old)
    following = new isa Component ? new : Component(new)
    delete!(context.runtime.aliases,following.callback)
    oldruntime = get(context.runtime.implementations,previous.callback,nothing)
    fibers = oldruntime === nothing ? Fiber[] : Fiber[oldruntime.fibers...]
    if previous.callback !== following.callback
        delete!(context.runtime.implementations,previous.callback)
        context.runtime.aliases[previous.callback] = following
    end
    isempty(fibers) && return fibers
    target = get!(context.runtime.implementations,following.callback) do
        Implementation(following,Any[])
    end
    for fiber in fibers
        if fiber.runtime !== target
            filter!(other->other !== fiber,fiber.runtime.fibers)
            push!(target.fibers,fiber)
        end
        fiber.runtime = target
        fiber.component = target.component
        fiber.inject = copy(following.inject)
        empty!(fiber.candidate)
        _checkbindings!(fiber,keys(fiber.inject))
        fiber.error = nothing
        fiber.revision += 1
        _emitinternal(context,"internal/replace",fiber)
        _refresh!(fiber)
    end
    fibers
end
function transfer!(fiber::Fiber,parent::Context)
    assertactive(parent)
    fiber.ownerhandle === nothing || leak(fiber.parent,fiber.ownerhandle)
    fiber.parent = parent
    fiber.ctx.parent = parent
    fiber.ownerhandle = effect(parent,()->()->dispose(fiber);label="use")
    _checkbindings!(fiber,keys(fiber.inject))
    _refresh!(fiber)
end
function remap!(context::Context,name,realm)
    key = string(name)
    previous = _realm(context,key)
    context.realms[key] = realm
    binding = get(context.runtime.bindings,previous,nothing)
    if binding !== nothing && binding.ctx.fiber === context.fiber && !haskey(context.runtime.bindings,realm)
        delete!(context.runtime.bindings,previous)
        context.runtime.bindings[realm] = binding
        binding.realm = realm
        notify!(isolate(context,key,previous),[key])
    end
    notify!(context,[key])
    context
end

"A read-only, allocation-at-inspection snapshot of a fiber."
inspect(fiber::Fiber) = (;uid=fiber.uid,state=fiber.state,name=fiber.component === nothing ? "root" : fiber.component.name,config=fiber.config,error=fiber.error,parent=fiber.parent.fiber.uid,requirements=collect(keys(fiber.inject)),provisions=[(name=b.name,uid=b.uid,realm=b.realm) for b in fiber.provisions],effects=geteffects(fiber))
inspect(context::Context) = [inspect(fiber) for implementation in values(context.runtime.implementations) for fiber in implementation.fibers]
