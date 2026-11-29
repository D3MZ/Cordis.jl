import Base: bind, replace!

export Context, Component, Fiber, Binding, Realm, Implementation, CordisError, ValidationError
export use, plugin, inject, provide, service, rawservice, setservice!, resolvebinding, derive, isolate, intercept
export metadata, interception, interceptionchain, contextfiber, rootcontext, assertactive
export initialize, scoped, tracked, BoundService, servicecall, invocation, bind, extendservice, Namespace, namespace, accessor, mixin, inspect
export replace!, transfer!, remap!, notify!, resolveconfig
public attachment!, requirements, invokecallback, servicefilter, Diagnostic, diagnostic, reportdiagnostic
public ScopeChange, reconfigurescope!, acknowledgeconfig!, lifecycle, contextof, componentorigin
public awaitprovisions, commitdependencies!, releasedependencies!, iscommitted, availabilitychanged!
public dependencyepoch, releasecomponent!
public contextproperty

"A fresh service realm. Reusing a Realm deliberately shares a binding."
struct Realm
    id::UInt64
    label::String
end
const _realm_counter = Threads.Atomic{UInt64}(0)
struct _Absent end
const _ABSENT = _Absent()
Realm(label="") = Realm(Threads.atomic_add!(_realm_counter,UInt64(1))+UInt64(1),string(label))

"Enter user code in its visible generation while keeping stable-world calls direct."
@inline invokecallback(callback,args...;kwargs...) = Base.tls_world_age() == Base.get_world_counter() ? callback(args...;kwargs...) : Base.invokelatest(callback,args...;kwargs...)
const _entry = invokecallback

# Service names are atoms. A map preserves the String-facing indexing interface
# without allocating a String for native Symbol access.
servicekey(name::Symbol) = name
servicekey(name::AbstractString) = Symbol(name)
servicekey(name) = Symbol(string(name))

struct ServiceMap{T} <: AbstractDict{Symbol,T}
    data::Dict{Symbol,T}
end
ServiceMap{T}() where T = ServiceMap(Dict{Symbol,T}())
Base.length(map::ServiceMap) = length(map.data)
Base.isempty(map::ServiceMap) = isempty(map.data)
Base.iterate(map::ServiceMap,state...) = iterate(map.data,state...)
Base.keys(map::ServiceMap) = keys(map.data)
Base.values(map::ServiceMap) = values(map.data)
Base.copy(map::ServiceMap) = ServiceMap(copy(map.data))
Base.empty!(map::ServiceMap) = (empty!(map.data); map)
Base.haskey(map::ServiceMap,name) = haskey(map.data,servicekey(name))
Base.getindex(map::ServiceMap,name) = map.data[servicekey(name)]
Base.setindex!(map::ServiceMap,value,name) = (map.data[servicekey(name)] = value; map)
Base.delete!(map::ServiceMap,name) = (delete!(map.data,servicekey(name)); map)
Base.get(map::ServiceMap,name,default) = get(map.data,servicekey(name),default)
Base.get(default::Union{Function,Type},map::ServiceMap,name) = get(default,map.data,servicekey(name))
Base.get!(map::ServiceMap,name,default) = get!(map.data,servicekey(name),default)
Base.get!(default::Union{Function,Type},map::ServiceMap,name) = get!(default,map.data,servicekey(name))

mutable struct Implementation{F}
    component::Any
    fibers::Vector{F}
end
mutable struct Runtime
    counter::UInt64
    bindingcounter::UInt64
    bindings::Dict{Any,Any}
    properties::ServiceMap{Any}
    implementations::IdDict{Any,Implementation}
    aliases::IdDict{Any,Any}
    attachments::IdDict{Any,Any}
end
Runtime() = Runtime(0,0,Dict{Any,Any}(),ServiceMap{Any}(),IdDict{Any,Implementation}(),IdDict{Any,Any}(),IdDict{Any,Any}())

mutable struct Context
    runtime::Runtime
    parent::Union{Nothing,Context}
    fiber::Any
    realms::ServiceMap{Any}
    interceptions::ServiceMap{Any}
    metadata::Dict{Symbol,Any}
    definition::Union{Nothing,Context}
end

struct Component{F,C}
    callback::F
    name::String
    inject::ServiceMap{Any}
    configure::C
end
requirements(names::Union{Tuple,AbstractVector,AbstractSet}) = Dict{String,Any}(string(name) => nothing for name in names)
requirements(values::Union{AbstractDict,NamedTuple}) = Dict{String,Any}(string(name) => value for (name,value) in pairs(values))
requirements(::Nothing) = Dict{String,Any}()
# The Loader's persistent entry data retains its existing String-keyed schema.
# Component declarations normalize the semantic key exactly once.
_requirements(names::Union{Tuple,AbstractVector,AbstractSet}) = ServiceMap(Dict{Symbol,Any}(servicekey(name) => nothing for name in names))
_requirements(values::Union{AbstractDict,NamedTuple}) = ServiceMap(Dict{Symbol,Any}(servicekey(name) => value for (name,value) in pairs(values)))
_requirements(::Nothing) = ServiceMap{Any}()
Component(callback;name=string(nameof(typeof(callback))),inject=nothing,config=identity,configure=config) = Component(callback,string(name),_requirements(inject),configure)
Component(component::Component;kwargs...) = isempty(kwargs) ? component : Component(component.callback;name=get(kwargs,:name,component.name),inject=get(kwargs,:inject,component.inject),configure=get(kwargs,:configure,get(kwargs,:config,component.configure)))

mutable struct Binding
    uid::UInt64
    name::Symbol
    ctx::Context
    value::Any
    check::Any
    realm::Any
    dependents::IdDict{Any,Nothing}
    drained::Base.Event
    withdrawn::Bool
end

mutable struct Fiber
    uid::Union{Nothing,UInt64}
    ctx::Context
    parent::Context
    component::Any
    runtime::Union{Nothing,Implementation}
    config::Any
    inject::ServiceMap{Any}
    state::Symbol
    revision::UInt64
    target::Any
    epoch::Any
    candidate::ServiceMap{Binding}
    committed::Union{Nothing,ServiceMap{Binding}}
    provisions::Vector{Binding}
    effects::Vector{Any}
    task::Union{Nothing,Task}
    error::Any
    ownerhandle::Any
    onconfig::Any
    ondispose::Any
    transform::Any
end

struct CordisError <: Exception
    code::Symbol
    message::String
end
Base.showerror(io::IO,error::CordisError) = print(io,error.message)
struct ValidationError <: Exception
    issues::Vector{Any}
end
_issuefield(issue,key,default=nothing) = hasproperty(issue,key) ? getproperty(issue,key) : default
_issuefield(issue::AbstractDict,key,default=nothing) = get(() -> get(issue,string(key),default),issue,key)
function printissue(io,issue)
    print(io,"\n  - ",_issuefield(issue,:message,issue))
    path = _issuefield(issue,:path,nothing)
    if !isnothing(path) && !isempty(path)
        print(io," (at ",join((_issuefield(segment,:key,segment) for segment in path),'.'),")")
    end
end
function Base.showerror(io::IO,error::ValidationError)
    print(io,"invalid config:")
    foreach(issue -> printissue(io,issue),error.issues)
end

function Context()
    context = Context(Runtime(),nothing,nothing,ServiceMap{Any}(),ServiceMap{Any}(),Dict{Symbol,Any}(),nothing)
    context.fiber = Fiber(0,context,context,nothing,nothing,nothing,ServiceMap{Any}(),:active,0,(UInt64(0),),(UInt64(0),),ServiceMap{Binding}(),ServiceMap{Binding}(),Binding[],Any[],nothing,nothing,nothing,nothing,nothing,nothing)
    eventdefaults!(context,defaultlisteners())
    context
end
"Get a feature-owned runtime capsule; only its owning feature interprets its state."
attachment!(constructor,context::Context,key) = get!(constructor,context.runtime.attachments,key)
struct Diagnostic
    origin::Symbol
    error::Any
end
"Diagnostic output port. A diagnostic provider owns its formatting, buffering, and exporters."
function diagnostic end
"Diagnostics are observational: a sink failure cannot change a lifecycle transition."
function reportdiagnostic(context,error;origin=:runtime)
    try
        invokecallback(diagnostic,context,Diagnostic(origin,error))
    catch
        nothing
    end
end
configurecomponent(::Nothing,config) = config
Base.@nospecializeinfer configurecomponent(@nospecialize(component::Component),config) = component.configure(config)
configurehook(fiber,next) = configurecomponent(fiber.component,next())
updatehook(fiber,config,next) = localwaterfall(contextof(fiber),fiber,"internal/update",config;terminal=next,thisarg=fiber)
defaultlisteners() = (
    (name="internal/config",callback=configurehook,global_listener=false),
    (name="internal/update",callback=updatehook,global_listener=true),
)
@inline contextfiber(context::Context) = getfield(context,:fiber)::Fiber
contextof(fiber::Fiber) = fiber.ctx
rootparent(context,::Nothing) = context
rootparent(context,parent::Context) = rootcontext(parent)
rootcontext(context::Context) = rootparent(context,context.parent)
function derive(context::Context;definition=context.definition,metadata...)
    Context(context.runtime,context,context.fiber,Dict{String,Any}(),Dict{String,Any}(),Dict{Symbol,Any}(metadata...),definition)
end
derive(context::Context,properties::Union{NamedTuple,AbstractDict}) = derive(context;(Symbol(key) => value for (key,value) in pairs(properties))...)

# Inherited context maps are left-biased unions along the parent path.
contextvalue(field,::Nothing,key,default) = default
function contextvalue(field::Val{F},context::Context,key,default) where F
    get(getfield(context,F),key) do
        contextvalue(field,getfield(context,:parent),key,default)
    end
end
metadata(context::Context,key,default=nothing) = contextvalue(Val(:metadata),context,Symbol(key),default)
_realm(context::Context,name::Symbol) = contextvalue(Val(:realms),context,name,nothing)
"A service's visibility predicate, without exposing realm representation to consumers."
servicefilter(context::Context,name) = let key=servicekey(name)
    target -> _realm(target,key) == _realm(context,key)
end
definitioncontext(context) = something(context.definition,context)
function isolate(context::Context,name,label=Realm(name))
    scope = derive(context)
    scope.realms[servicekey(name)] = label
    scope
end
function intercept(context::Context,name,value)
    scope = derive(context)
    scope.interceptions[servicekey(name)] = value
    scope
end
function assertactive(context::Context)
    !isnothing(context.fiber.uid) || throw(CordisError(:INACTIVE_EFFECT,"cannot create effect on inactive context"))
    context
end
assertactive(fiber::Fiber) = assertactive(fiber.ctx)

availablebinding(::Nothing,strict) = nothing
availablebinding(binding::Binding,strict) = !strict || isactivated(contextfiber(binding.ctx)) ? binding : nothing
"Resolve the published binding independently of injection admission."
resolvebinding(context::Context,name;strict=true) = availablebinding(get(context.runtime.bindings,_realm(context,servicekey(name)),nothing)::Union{Nothing,Binding},strict)

# Admission follows ownership ancestors, stopping at explicit realm boundaries.
provisionat(provisions,::Nothing) = nothing
provisionat(provisions,index::Integer) = provisions[index]
function localprovision(fiber,name,realm)
    index = findlast(binding -> binding.name == name && _realm(binding.ctx,name) == realm,fiber.provisions)
    provisionat(fiber.provisions,index)
end
inheritable(::Nothing,owner,name) = false
inheritable(context::Context,owner,name) = context === owner || (!haskey(context.realms,name) && inheritable(context.parent,owner,name))
committedbinding(::Nothing,name) = nothing
committedbinding(bindings::AbstractDict,name) = get(bindings,name,nothing)
parentadmission(::Nothing,parent,name,realm) = nothing
parentadmission(component,parent,name,realm) = locateadmission(parent,name,realm)
function inheritedadmission(fiber,name,realm)
    binding = committedbinding(fiber.committed,name)
    if !isnothing(binding) || haskey(fiber.inject,name)
        (fiber,binding)
    else
        parentadmission(fiber.component,fiber.parent,name,realm)
    end
end
admission(binding::Binding,context,name,realm) = (nothing,binding)
admission(::Nothing,context,name,realm) = inheritable(context,context.fiber.ctx,name) ? inheritedadmission(context.fiber,name,realm) : nothing
locateadmission(context,name,realm) = admission(localprovision(context.fiber,name,realm),context,name,realm)
function _locate(context::Context,name::Symbol)
    definition = definitioncontext(context)
    locateadmission(definition,name,_realm(definition,name))
end

"Context adaptation hook; adapters specialize this method for native service views."
@inline scoped(value,context::Context) = value
# This constructor only reads fixed fields and allocates fresh containers. An
# unused view is removable; user service adaptation remains outside this boundary.
Base.@assume_effects :removable @noinline function contextview(context::Context,definition::Context)
    Context(getfield(context,:runtime),context,getfield(context,:fiber),ServiceMap{Any}(),ServiceMap{Any}(),Dict{Symbol,Any}(),definition)
end
# The value barrier lets ordinary values discard their unused contextual view.
@noinline scopedvalue(value,context::Context,definition::Context) = scoped(value,contextview(context,definition))
bindingvalue(::Nothing,context) = nothing
bindingvalue(binding::Binding,context) = scopedvalue(binding.value,context,binding.ctx)
requiredvalue(::Nothing,context,key) = throw(CordisError(:INACTIVE_SERVICE,"cannot get required service \"$key\" in inactive context"))
requiredvalue(binding::Binding,context,key) = bindingvalue(binding,context)
admittedvalue(::Nothing,context,key) = throw(CordisError(:MISSING_INJECT,"cannot get property \"$key\" without inject"))
admittedvalue(found::Tuple,context,key) = requiredvalue(last(found),context,key)
_managedservice(context::Context,key::Symbol) = admittedvalue(_locate(context,key),context,key)
function managedservice(context,key)
    if !haslisteners(context,"internal/get")
        _managedservice(context,key)
    else
        failure = CordisError(:MISSING_INJECT,"cannot get property \"$key\" without inject")
        waterfall(context,"internal/get",context,String(key),failure;terminal=() -> _managedservice(context,key))
    end
end
function service(context::Context,name;strict=true,managed=true)
    key = servicekey(name)
    if managed && !isnothing(definitioncontext(context).fiber.component)
        managedservice(context,key)
    else
        bindingvalue(resolvebinding(context,key;strict),context)
    end
end
rawservice(context::Context,name;strict=true) = service(context,name;strict,managed=false)
providedbinding(::Nothing,name) = throw(CordisError(:MISSING_PROVIDE,"cannot set property \"$name\" without provide"))
providedbinding(binding::Binding,name) = binding
function setservice!(context::Context,name,value)
    binding = providedbinding(resolvebinding(context,name;strict=false),name)
    binding.ctx.fiber === context.fiber || throw(CordisError(:FOREIGN_PROVIDE,"cannot set property \"$name\" in multiple fibers"))
    binding.value = value
end

function declareservice!(context,key)
    property = get(context.runtime.properties,key,nothing)
    property === nothing || property === :service || throw(ArgumentError("property $key is already an accessor"))
    context.runtime.properties[key] = :service
    get!(() -> Realm(key),rootcontext(context).realms,key)
    nothing
end
function newbinding!(context,key,value,check)
    realm = _realm(context,key)
    !haskey(context.runtime.bindings,realm) || throw(ArgumentError("service $key has already been registered"))
    context.runtime.bindingcounter += 1
    drained = Base.Event()
    notify(drained)
    Binding(context.runtime.bindingcounter,key,context,value,check,realm,IdDict{Any,Nothing}(),drained,false)
end
function publishbinding!(context,key,value,check)
    declareservice!(context,key)
    binding = newbinding!(context,key,value,check)
    context.runtime.bindings[binding.realm] = binding
    push!(context.fiber.provisions,binding)
    isactivated(contextfiber(context)) && notify!(context,(key,))
    binding
end
ispublished(binding) = get(binding.ctx.runtime.bindings,binding.realm,nothing) === binding
bindingvalues(::Nothing) = ()
bindingvalues(bindings::AbstractDict) = values(bindings)
iscommitted(fiber) = !isnothing(fiber.committed)
awaitdependents(binding) = isempty(binding.dependents) || wait(binding.drained)
awaitprovisions(fiber) = foreach(awaitdependents,copy(fiber.provisions))
function releasedependency!(binding,fiber)
    delete!(binding.dependents,fiber)
    isempty(binding.dependents) && notify(binding.drained)
    nothing
end
function acquiredependency!(binding,fiber)
    isempty(binding.dependents) && reset(binding.drained)
    binding.dependents[fiber] = nothing
    nothing
end
function commitdependencies!(fiber)
    fiber.committed = copy(fiber.candidate)
    dependencies = Iterators.filter(binding -> binding.ctx.fiber !== fiber,values(fiber.committed))
    foreach(binding -> acquiredependency!(binding,fiber),dependencies)
    nothing
end
function releasedependencies!(fiber)
    foreach(binding -> releasedependency!(binding,fiber),bindingvalues(fiber.committed))
    fiber.committed = nothing
    nothing
end
availabilitychanged!(fiber) = foreach(binding -> notifyrealm!(fiber.ctx,binding.name,binding.realm),Iterators.filter(ispublished,fiber.provisions))
function releasebinding!(binding)
    awaitdependents(binding)
    filter!(other -> other !== binding,binding.ctx.fiber.provisions)
    nothing
end
function withdrawbinding!(binding)
    binding.withdrawn = true
    ispublished(binding) && delete!(binding.ctx.runtime.bindings,binding.realm)
    notifyrealm!(binding.ctx,binding.name,binding.realm)
    # Inherited admission has no direct edge: retain the value through child cleanup.
    runtask(() -> releasebinding!(binding))
end
function provide(context::Context,name,value=nothing;check=nothing)
    key = servicekey(name)
    effect(context;label="provide($key)") do
        binding = publishbinding!(context,key,value,check)
        () -> withdrawbinding!(binding)
    end
end

struct ContextPath
    context::Union{Nothing,Context}
end
contextstep(::Nothing) = nothing
contextstep(context::Context) = (context,context.parent)
Base.iterate(path::ContextPath,state=path.context) = contextstep(state)
Base.IteratorSize(::Type{ContextPath}) = Base.SizeUnknown()
Base.eltype(::Type{ContextPath}) = Context
injectionpolicy(::Nothing,name) = nothing
injectionpolicy(fiber::Fiber,name) = get(fiber.inject,name,nothing)
admissionpolicy(::Nothing,name) = nothing
admissionpolicy(found::Tuple,name) = injectionpolicy(first(found),name)
function interceptionchain(context::Context,name)
    key = servicekey(name)
    chain = Any[scope.interceptions[key] for scope in ContextPath(context) if haskey(scope.interceptions,key)]
    reverse!(chain)
    policy = admissionpolicy(_locate(context,key),key)
    isnothing(policy) || pushfirst!(chain,policy)
    chain
end
_mergepolicy() = Dict{String,Any}()
_mergepolicy(values::NamedTuple...) = merge(values...)
_mergepolicy(values...) = Dict{Any,Any}(key => item for value in values if !isnothing(value) for (key,item) in pairs(value))
interception(context::Context,name;merge=_mergepolicy) = merge(interceptionchain(context,name)...)

struct Namespace
    context::Context
    prefix::String
end
Base.getproperty(namespace::Namespace,key::Symbol) = hasfield(Namespace,key) ? getfield(namespace,key) : service(namespace.context,Symbol(namespace.prefix,key))
Base.setproperty!(namespace::Namespace,key::Symbol,value) = setservice!(namespace.context,Symbol(namespace.prefix,key),value)

metadataproperty(value,context,key) = value
metadataproperty(::_Absent,context,key) = service(context,key;strict=false)
readmetadata(context,key) = metadataproperty(metadata(context,key,_ABSENT),context,key)
readaccessor(property,context,key) = readmetadata(context,key)
readaccessor(property::NamedTuple,context,key) = haskey(property,:get) ? property.get(context) : readmetadata(context,key)
contextproperty(context,::Val{:root}) = rootcontext(context)
contextproperty(context,::Val{:std}) = Namespace(context,"std:")
contextproperty(context,::Val{:registry}) = context.runtime.implementations
contextproperty(context,::Val{K}) where K = readaccessor(get(context.runtime.properties,K,nothing),context,K)
contextfield(context::Context,::Val{K}) where K = getfield(context,K)
contextfield(context::Context,::Val{:fiber}) = contextfiber(context)
Base.getproperty(context::Context,key::Symbol) = hasfield(Context,key) ? contextfield(context,Val(key)) : contextproperty(context,Val(key))

function managedassignment!(context,key,value)
    if !haslisteners(context,"internal/set")
        setservice!(context,key,value)
    else
        failure = CordisError(:MISSING_PROVIDE,"cannot set property \"$key\" without provide")
        waterfall(context,"internal/set",context,string(key),value,failure;terminal=() -> setservice!(context,key,value))
    end
end
assignproperty!(property,context,key,value) = managedassignment!(context,key,value)
assignproperty!(::Nothing,context,key,value) = isnothing(context.fiber.component) ? (context.metadata[key] = value) : managedassignment!(context,key,value)
function assignproperty!(property::NamedTuple,context,key,value)
    if haskey(property,:set)
        !isnothing(property.set) || throw(ArgumentError("property $key is read-only"))
        property.set(context,value)
    else
        managedassignment!(context,key,value)
    end
end
Base.setproperty!(context::Context,key::Symbol,value) = hasfield(Context,key) ? setfield!(context,key,value) : assignproperty!(get(context.runtime.properties,key,nothing),context,key,value)
function accessor(context::Context,name;get,set=nothing)
    key = servicekey(name)
    effect(context;label="accessor($key)") do
        !haskey(context.runtime.properties,key) || throw(ArgumentError("property $key is already declared"))
        context.runtime.properties[key] = (;get,set)
        () -> delete!(context.runtime.properties,key)
    end
end
namespace(context::Context,name) = accessor(context,name;get=ctx -> Namespace(ctx,string(name)*":"))
mixinaliases(aliases) = pairs(aliases)
mixinaliases(aliases::Union{AbstractVector,Tuple}) = (key => key for key in aliases)
mixinsource(source,context) = scoped(source,context)
mixinsource(source::Union{String,Symbol},context) = service(context,source)
function mixinaccessor(context,source,key,target)
    accessor(context,target;
        get=ctx -> getproperty(mixinsource(source,ctx),Symbol(key)),
        set=(ctx,value) -> setproperty!(mixinsource(source,ctx),Symbol(key),value))
end
function mixin(context::Context,source,aliases)
    effect(context;label="mixin") do
        [mixinaccessor(context,source,key,target) for (key,target) in mixinaliases(aliases)]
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
scoped(value::Tracked,context::Context) = BoundService(value.value,contextview(context,value.context),value.name)
scoped(value::BoundService,context::Context) = BoundService(value.value,contextview(context,definitioncontext(value.context)),value.name)
_servicecall(value,context::Context,args...;kwargs...) = applicable(value,context,args...) ? value(context,args...;kwargs...) : value(args...;kwargs...)
servicecall(value,context::Context,args...;kwargs...) = invokecallback(_servicecall,value,context,args...;kwargs...)
(value::BoundService)(args...;kwargs...) = scoped(servicecall(value.value,value.context,args...;kwargs...),value.context)
boundresult(property,context) = scoped(property,context)
boundresult(property::Function,context) = BoundService(property,context,"")
boundproperty(value,::Val{:ctx}) = value.context
function boundproperty(value,::Val{K}) where K
    associated = Symbol(value.name,":",K)
    if haskey(value.context.runtime.properties,associated)
        getproperty(value.context,associated)
    else
        boundresult(getproperty(value.value,K),value.context)
    end
end
Base.getproperty(value::BoundService,key::Symbol) = hasfield(typeof(value),key) ? getfield(value,key) : boundproperty(value,Val(key))
function Base.setproperty!(value::BoundService,key::Symbol,item)
    associated = Symbol(value.name,":",key)
    if haskey(value.context.runtime.properties,associated)
        setproperty!(value.context,associated,item)
    else
        setproperty!(value.value,key,item)
    end
end
"Construct a shallow native service view; specialize for custom constructors."
extendservice(value::T;properties...) where T = T((get(properties,key,getfield(value,key)) for key in fieldnames(T))...)
extendservice(value::BoundService;properties...) = BoundService(extendservice(value.value;properties...),value.context,value.name)
invocation(context::Context,name) = service(context,name)
bind(context::Context,callback) = (args...;kwargs...) -> callback((scoped(arg,context) for arg in args)...;kwargs...)

initialize(value) = nothing
initializerresult(callback,context,config) = applicable(callback,context,config) ? callback(context,config) : callback(context)
initializecomponent(callback,context,config) = initializerresult(callback,context,config)
initializecomponent(callback::Type,context,config) = initialize(initializerresult(callback,context,config))
_initialize_atworld(component::Component,context,config) = initializecomponent(component.callback,context,config)
initialize(component::Component,context::Context,config) = invokecallback(_initialize_atworld,component,context,config)
Base.@nospecializeinfer componentvalue(@nospecialize(component::Component)) = component
componentvalue(value) = Component(value)
componentalias(::Nothing,aliases,@nospecialize(component)) = component
function componentalias(following::Component,aliases,component)
    seen = IdDict{Any,Nothing}(component.callback => nothing)
    while haskey(aliases,following.callback)
        !haskey(seen,following.callback) || throw(ArgumentError("component replacement cycle"))
        seen[following.callback] = nothing
        following = aliases[following.callback]
    end
    following
end
Base.@nospecializeinfer function _component(context::Context,@nospecialize(value))
    component = componentvalue(value)
    aliases = context.runtime.aliases
    componentalias(get(aliases,component.callback,nothing),aliases,component)
end
Base.@nospecializeinfer implementation!(runtime,@nospecialize(component)) = get!(() -> Implementation(component,Fiber[]),runtime.implementations,component.callback)::Implementation{Fiber}
function newfiber!(context,implementation,requirements,config,onconfig,ondispose,transform)
    context.runtime.counter += 1
    child = derive(context)
    fiber = Fiber(context.runtime.counter,child,context,implementation.component,implementation,config,copy(requirements),:pending,0,nothing,nothing,ServiceMap{Binding}(),nothing,Binding[],Any[],nothing,nothing,nothing,onconfig,ondispose,transform)
    child.fiber = fiber
    push!(implementation.fibers,fiber)
    indexfiber!(fiber)
    fiber.ownerhandle = effect(context,() -> () -> dispose(fiber);label="use")
    fiber
end
disposecallback(::Nothing,fiber) = nothing
disposecallback(callback,fiber) = invokecallback(callback,fiber)
"Release a retired component's registry membership and parent-owned registration."
function releasecomponent!(fiber::Fiber)
    emit(fiber.ctx,"internal/plugin",fiber)
    disposecallback(fiber.ondispose,fiber)
    unindexfiber!(fiber)
    implementation = fiber.runtime::Implementation{Fiber}
    filter!(other -> other !== fiber,implementation.fibers)
    isempty(implementation.fibers) && delete!(fiber.ctx.runtime.implementations,fiber.component.callback)
    leak(fiber.parent,fiber.ownerhandle)
    nothing
end
Base.@nospecializeinfer function use(context::Context,@nospecialize(value),config=nothing;commit=nothing,onconfig=commit,ondispose=nothing,resolve=nothing,transform=resolve)
    assertactive(context)
    component = _component(context,value)::Component
    fiber = newfiber!(context,implementation!(context.runtime,component),component.inject,config,onconfig,ondispose,transform)
    emit(context,"internal/plugin",fiber)
    _checkbindings!(fiber,keys(fiber.inject))
    reconcile!(fiber)
    fiber
end
use(callback::Function,context::Context,config=nothing;kwargs...) = use(context,callback,config;kwargs...)
plugin(args...;kwargs...) = use(args...;kwargs...)
inject(context::Context,requirements,callback) = use(context,Component(callback;inject=requirements))
inject(callback,context::Context,requirements) = inject(context,requirements,callback)

checkcandidate(::Nothing,context) = nothing
function checkcandidate(binding::Binding,context)
    accepted = try
        isnothing(binding.check) || invokecallback(_checkbinding,binding,context)
    catch error
        reportdiagnostic(binding.ctx,error;origin=:admission)
        false
    end
    accepted ? binding : nothing
end
recordcandidate!(candidates,name,::Nothing) = delete!(candidates,name)
recordcandidate!(candidates,name,binding::Binding) = (candidates[name] = binding)
function _checkbindings!(fiber::Fiber,names)
    foreach(name -> recordcandidate!(fiber.candidate,name,checkcandidate(resolvebinding(fiber.ctx,name),fiber.ctx)),names)
    fiber
end
dependencyepoch(fiber,revision) = length(fiber.candidate) == length(fiber.inject) ? (revision,(fiber.candidate[name].uid for name in keys(fiber.inject))...) : nothing
function _checkbinding(binding,context)
    value = bindingvalue(binding,context)
    applicable(binding.check,value) ? binding.check(value) : binding.check()
end
function refreshbindings!(fiber::Fiber,names,filter)
    affected = (name for name in names if haskey(fiber.inject,name) && filter(fiber.ctx,name))
    changed = false
    for name in affected
        _checkbindings!(fiber,(name,))
        changed = true
    end
    changed && reconcile!(fiber)
    nothing
end
servicepayload(::Nothing) = nothing
servicepayload(binding::Binding) = binding.value
function notifyservice!(context,name,filter)
    binding = resolvebinding(context,name;strict=false)
    emit(context,"internal/service",String(name),servicepayload(binding);thisarg=context,filter=target -> filter(target,name))
end
# D⁻¹ maps a declared coeffect to its registered consumers. Reentrant
# callbacks observe a snapshot, and every new/replaced fiber resolves its own
# requirements on admission. Realm predicates remain live during notification.
struct DependencyIndex
    byname::Dict{Symbol,Vector{Fiber}}
end
DependencyIndex() = DependencyIndex(Dict{Symbol,Vector{Fiber}}())
dependencyindex(context::Context) = get(context.runtime.attachments,DependencyIndex,nothing)::Union{Nothing,DependencyIndex}
function indexfiber!(fiber::Fiber)
    if !isempty(fiber.inject)
        index = get!(DependencyIndex,fiber.ctx.runtime.attachments,DependencyIndex)::DependencyIndex
        foreach(name -> push!(get!(Vector{Fiber},index.byname,name),fiber),keys(fiber.inject))
    end
    nothing
end
function unindexname!(index,name,fiber)
    consumers = get(index,name,nothing)
    if !isnothing(consumers)
        filter!(other -> other !== fiber,consumers)
        isempty(consumers) && delete!(index,name)
    end
    nothing
end
unindexfiber!(::Nothing,fiber) = nothing
unindexfiber!(index::DependencyIndex,fiber) = foreach(name -> unindexname!(index.byname,name,fiber),keys(fiber.inject))
unindexfiber!(fiber::Fiber) = unindexfiber!(dependencyindex(fiber.ctx),fiber)
dependencysnapshot(::Nothing) = ()
dependencysnapshot(consumers::Vector{Fiber}) = copy(consumers)
affectedfibers(::Nothing,names) = ()
affectedfibers(index::DependencyIndex,names::Tuple{Symbol}) = dependencysnapshot(get(index.byname,only(names),nothing))
affectedfibers(index::DependencyIndex,names) = unique!(foldl(append!,(get(index.byname,name,()) for name in names);init=Fiber[]))
function notifydependencies!(context,names,filter::F) where F
    foreach(fiber -> refreshbindings!(fiber,names,filter),affectedfibers(dependencyindex(context),names))
    nothing
end
notificationfilter(context,::Nothing) = (target,name) -> _realm(target,name) == _realm(context,name)
notificationfilter(context,filter) = (target,name) -> filter(target,String(name))
function notify!(context::Context,names;filter=nothing)
    changed = Tuple(servicekey(name) for name in names)
    admitted = notificationfilter(context,filter)
    notifydependencies!(context,changed,admitted)
    if haslisteners(context,"internal/service")
        foreach(name -> notifyservice!(context,name,admitted),changed)
    end
    nothing
end
notify!(context::Context,name::Union{AbstractString,Symbol};kwargs...) = notify!(context,(name,);kwargs...)
function notifyrealm!(context,name,realm)
    filter = (target,key) -> _realm(target,key) == realm
    notifydependencies!(context,(name,),filter)
    if haslisteners(context,"internal/service")
        notifyservice!(isolate(context,name,realm),name,filter)
    end
    nothing
end

transformconfig(::Nothing,context,config) = config
transformconfig(transform,context,config) = applicable(transform,context,config) ? transform(context,config) : transform(config)
function _resolved_atworld(fiber::Fiber,config)
    value = transformconfig(fiber.transform,fiber.ctx,config)
    result = waterfall(fiber.ctx,"internal/config",fiber;terminal=() -> value)
    !(result isa Task) || throw(ArgumentError("Async config validation is not supported"))
    result
end
resolveconfig(fiber::Fiber,config) = invokecallback(_resolved_atworld,fiber,config)

implementationfibers(::Nothing) = Fiber[]
implementationfibers(implementation::Implementation{Fiber}) = copy(implementation.fibers)
Base.@nospecializeinfer function redirectimplementation!(runtime,@nospecialize(previous::Component),@nospecialize(following::Component))
    delete!(runtime.aliases,following.callback)
    if previous.callback !== following.callback
        delete!(runtime.implementations,previous.callback)
        runtime.aliases[previous.callback] = following
    end
    nothing
end
function assignimplementation!(fiber,target)
    if fiber.runtime !== target
        filter!(other -> other !== fiber,(fiber.runtime::Implementation{Fiber}).fibers)
        push!(target.fibers,fiber)
    end
    fiber.runtime = target
    fiber.component = target.component
    nothing
end
function replacefiber!(context,fiber,target,requirements)
    unindexfiber!(fiber)
    assignimplementation!(fiber,target)
    fiber.inject = copy(requirements)
    indexfiber!(fiber)
    empty!(fiber.candidate)
    _checkbindings!(fiber,keys(fiber.inject))
    replaceepoch!(fiber;context)
end
Base.@nospecializeinfer function replace!(context::Context,@nospecialize(old),@nospecialize(new))
    previous,following = _component(context,old)::Component,componentvalue(new)::Component
    fibers = implementationfibers(get(context.runtime.implementations,previous.callback,nothing))
    previous.callback !== following.callback && foreach(unindexfiber!,fibers)
    redirectimplementation!(context.runtime,previous,following)
    if !isempty(fibers)
        target = implementation!(context.runtime,following)
        foreach(fiber -> replacefiber!(context,fiber,target,following.inject),fibers)
    end
    fibers
end
function transfer!(fiber::Fiber,parent::Context)
    assertactive(parent)
    leak(fiber.parent,fiber.ownerhandle)
    fiber.parent = parent
    fiber.ctx.parent = parent
    fiber.ownerhandle = effect(parent,() -> () -> dispose(fiber);label="use")
    _checkbindings!(fiber,keys(fiber.inject))
    reconcile!(fiber)
end

"A value plan for a scope: missing maps are preserved; absent realm entries inherit."
struct ScopeChange
    parent::Context
    realms::Union{Missing,Tuple{Vararg{Pair{Symbol,Any}}}}
    interceptions::Union{Missing,Tuple{Vararg{Pair{Symbol,Any}}}}
    owner::Union{Nothing,Fiber}
    provider::Union{Nothing,Fiber}
end
scopeentries(::Missing) = missing
scopeentries(entries) = Tuple(Pair{Symbol,Any}(servicekey(key),value) for (key,value) in entries)
scopeentries(entries::Union{AbstractDict,NamedTuple}) = Tuple(Pair{Symbol,Any}(servicekey(key),value) for (key,value) in pairs(entries))
ScopeChange(parent::Context;realms=missing,interceptions=missing,owner=nothing,provider=nothing) = ScopeChange(parent,scopeentries(realms),scopeentries(interceptions),owner,provider)
liveowner(::Nothing) = false
liveowner(fiber::Fiber) = !isnothing(lifecycle(fiber).uid)
function detachscopeowner!(owner::Fiber)
    leak(owner.parent,owner.ownerhandle)
    owner.ownerhandle = nothing
    nothing
end
function rebindscope!(context,parent,owner)
    liveowner(owner) && detachscopeowner!(owner)
    context.parent,context.fiber = parent,contextfiber(parent)
    liveowner(owner) && transfer!(owner,context)
    nothing
end
applyinterceptions!(context,::Missing) = nothing
function applyinterceptions!(context,entries::Tuple)
    empty!(context.interceptions)
    foreach(pair -> setindex!(context.interceptions,last(pair),first(pair)),entries)
    nothing
end
function inheritedrealm!(context,name)
    current = _realm(context,name)
    isnothing(current) ? get!(() -> Realm(name),rootcontext(context).realms,name) : current
end
requestedrealm(realm,parent,name) = realm
requestedrealm(::Nothing,parent,name) = inheritedrealm!(parent,name)
function scopeassignments(context,parent,entries)
    requested = Dict{Symbol,Any}(entries)
    names = keys(context.realms) ∪ keys(requested)
    [name => requestedrealm(get(requested,name,nothing),parent,name) for name in names]
end
applyrealms!(context,change,::Missing) = nothing
function applyrealms!(context,change,entries::Tuple)
    assignments = scopeassignments(context,change.parent,entries)
    for (name,realm) in assignments
        liveowner(change.provider) && remap!(contextof(change.provider),name,realm)
        context.realms[name] = realm
    end
    isempty(assignments) || notify!(context,first.(assignments))
    nothing
end
function reconfigurescope!(context::Context,change::ScopeChange)
    assertactive(change.parent)
    rebindscope!(context,change.parent,change.owner)
    applyinterceptions!(context,change.interceptions)
    applyrealms!(context,change,change.realms)
    context
end
"Acknowledge an already-applied configuration without replaying its lifecycle update."
acknowledgeconfig!(fiber::Fiber,config) = (fiber.config = config; fiber)
acknowledgeconfig!(::Nothing,config) = nothing
movablebinding(::Nothing,context,realm) = false
movablebinding(binding::Binding,context,realm) = binding.ctx.fiber === context.fiber && !haskey(context.runtime.bindings,realm)
function movebinding!(binding,context,key,previous,realm)
    delete!(context.runtime.bindings,previous)
    context.runtime.bindings[realm] = binding
    binding.realm = realm
    notifyrealm!(context,key,previous)
    nothing
end
function remap!(context::Context,name,realm)
    key = servicekey(name)
    previous = _realm(context,key)
    context.realms[key] = realm
    binding = get(context.runtime.bindings,previous,nothing)
    movablebinding(binding,context,realm) && movebinding!(binding,context,key,previous,realm)
    notify!(context,(key,))
    context
end

componentname(::Nothing) = "root"
Base.@nospecializeinfer componentname(@nospecialize(component::Component)) = component.name
function componentorigin(context::Context)
    owner = contextfiber(definitioncontext(context))
    named = owner
    while isnothing(named.component) && named !== contextfiber(named.parent)
        named = contextfiber(named.parent)
    end
    (;owner,name=componentname(named.component))
end
"A read-only, allocation-at-inspection snapshot of a fiber."
inspect(fiber::Fiber) = (;uid=fiber.uid,state=fiber.state,name=componentname(fiber.component),config=fiber.config,error=fiber.error,parent=fiber.parent.fiber.uid,requirements=String.(collect(keys(fiber.inject))),provisions=[(name=String(b.name),uid=b.uid,realm=b.realm) for b in fiber.provisions],effects=geteffects(fiber))
inspect(context::Context) = [inspect(fiber) for implementation in values(context.runtime.implementations) for fiber in implementation.fibers]
