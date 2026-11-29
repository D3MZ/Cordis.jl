using TOML, JSON3, YAML, SHA, FileWatching

export Loader, Entry, EntrySpec, ConfigExpression, ModuleResolutionError,
       loadentries!, entries, entry, createentry!, updateentry!, removeentry!, moveentry!, loaderwait,
       ModuleGraph, invalidate!, moduleclosure, sourcelocation, expressionlocation

public SourceOrigin, includesource, patchsource!

"Capabilities of an enclosing include declaration; no parent Entry is shared."
struct SourceOrigin{P,L,E}
    publish::P
    location::L
    expression::E
end
SourceOrigin(publish; location=path -> nothing, expression=(path, text, offset) -> nothing) = SourceOrigin(publish, location, expression)

"Acquire and initially reconcile a source from an include declaration, without waiting latent child dependencies."
function includesource end
"Replace a source's ordered overlay value and reconcile its owned entries."
function patchsource! end

struct ModuleResolutionError <: Exception
    name::String
    reason::String
end
Base.showerror(io::IO, error::ModuleResolutionError) = print(io, "module_not_found at ", error.name, ": ", error.reason)

struct ConfigExpression{F}
    evaluate::F
    source::String
end
ConfigExpression(callback; source="") = ConfigExpression(callback, String(source))
function ConfigExpression(source::AbstractString; scope=@__MODULE__)
    expression = Meta.parse(source)
    ConfigExpression(Core.eval(scope, :(ctx -> $expression)), String(source))
end
_interpolate(value, context) = value
_interpolate(value::ConfigExpression, context) = Base.invokelatest(value.evaluate, context)
_interpolate(value::AbstractVector, context) = map(item -> _interpolate(item, context), value)
_interpolate(value::Tuple, context) = map(item -> _interpolate(item, context), value)
function _interpolate(value::AbstractDict, context)
    haskey(value, "__jsExpr") && !haskey(value, "__juliaExpr") &&
        throw(ArgumentError("JavaScript configuration requires a JavaScript expression adapter; use ConfigExpression for native Julia"))
    haskey(value, "__juliaExpr") ? _interpolate(ConfigExpression(value["__juliaExpr"]), context) :
        Dict(key => _interpolate(item, context) for (key, item) in pairs(value))
end

struct EntrySpec
    id::String
    name::Any
    config::Any
    group::Bool
    inject::Dict{String,Any}
    disabled::Any
    isolate::Dict{String,Any}
    intercept::Dict{String,Any}
end
function EntrySpec(name; id="", config=nothing, group=false, inject=nothing, disabled=false, isolate=nothing, intercept=nothing)
    all(value -> value === true || value isa AbstractString || value isa Realm, values(something(isolate, ()))) ||
        throw(ArgumentError("isolation labels must be true, strings, or native Realm values"))
    EntrySpec(String(id), name, config, Bool(group), requirements(inject), disabled,
        Dict{String,Any}(string(key)=>value for (key,value) in pairs(something(isolate, ()))),
        Dict{String,Any}(string(key)=>value for (key,value) in pairs(something(intercept, ()))))
end
function EntrySpec(value::AbstractDict)
    data = Dict(Symbol(key) => item for (key, item) in pairs(value))
    haskey(data, :name) || get(data, :group, false) || throw(ArgumentError("entry requires name"))
    allowed = (:id,:config,:group,:inject,:disabled,:isolate,:intercept)
    EntrySpec(get(data,:name,"group"); (key => data[key] for key in allowed if haskey(data,key) && !isnothing(data[key]))...)
end
EntrySpec(value::EntrySpec) = value
function _entrydict(spec::EntrySpec)
    result = Dict{String,Any}("id"=>spec.id, "name"=>spec.name)
    isnothing(spec.config) || (result["config"] = spec.config)
    spec.group && (result["group"] = true)
    isempty(spec.inject) || (result["inject"] = spec.inject)
    spec.disabled === false || (result["disabled"] = spec.disabled)
    isempty(spec.isolate) || (result["isolate"] = spec.isolate)
    isempty(spec.intercept) || (result["intercept"] = spec.intercept)
    result
end
_mergespec(spec::EntrySpec, changes) = EntrySpec(merge(_entrydict(spec), Dict{String,Any}(string(key)=>value for (key,value) in pairs(changes))))

mutable struct Entry
    spec::EntrySpec
    owner::Any
    parent::Union{Nothing,String}
    ctx::Context
    outer::Any
    inner::Any
    task::Any
    epoch::UInt64
    verdict::Union{Nothing,Bool}
    component::Any
    error::Any
    registered::Bool
    disposing::Bool
    children::Vector{String}
    subtree::Any
end

mutable struct ModuleGraph
    edges::Dict{String,Set{String}}
    hosts::Set{String}
    native::Set{String}
    generations::Dict{String,Any}
    components::Dict{String,Any}
    resolution::Dict{String,String}
    revision::UInt64
end
ModuleGraph() = ModuleGraph(Dict{String,Set{String}}(), Set{String}(), Set{String}(), Dict{String,Any}(), Dict{String,Any}(), Dict{String,String}(), 0)

function reverseedges(edges)
    result = Dict{String,Set{String}}()
    for (parent, children) in edges, child in children
        push!(get!(Set{String}, result, child), parent)
    end
    result
end
function moduleclosure(graph::ModuleGraph, roots; reverse=false, stop=Set{String}())
    edges = reverse ? reverseedges(graph.edges) : graph.edges
    result = Set{String}()
    pending = String.(collect(roots))
    while !isempty(pending)
        current = pop!(pending)
        if current ∉ result && current ∉ stop
            push!(result, current)
            append!(pending, get(edges, current, ()))
        end
    end
    result
end

mutable struct Loader{F}
    ctx::Context
    importer::F
    basepath::String
    store::Dict{String,Entry}
    roots::Vector{String}
    cache::Dict{String,Any}
    localrealms::Dict{Tuple{String,String},Any}
    namedrealms::Dict{Tuple{String,String},Any}
    graph::ModuleGraph
    commit::Any
    counter::UInt64
    errors::Vector{Any}
    tasks::Vector{Task}
    source::Any
end
"Loader-owned named realms shared for the runtime's lifetime, including root restarts."
struct LoaderRealmState
    named::Dict{Tuple{String,String},Any}
end
LoaderRealmState() = LoaderRealmState(Dict{Tuple{String,String},Any}())

function Loader(ctx::Context=Context(); importer=_juliaimport, basepath=pwd(), commit=nothing, publish=true)
    realms = attachment!(LoaderRealmState, ctx, LoaderRealmState)::LoaderRealmState
    loader = Loader(ctx, importer, abspath(basepath), Dict{String,Entry}(), String[], Dict{String,Any}(),
        Dict{Tuple{String,String},Any}(), realms.named, ModuleGraph(), commit, UInt64(0), Any[], Task[],nothing)
    publish && provide(ctx, "loader", loader)
    loader
end
_modulecomponent(value) = value
function _modulecomponent(@nospecialize(result), modulevalue::Module)
    _modulecomponent(result isa Module ? result :
        isdefined(modulevalue, :component) || isdefined(modulevalue, :apply) || isdefined(modulevalue, :default) ? modulevalue : result)
end
function _modulecomponent(value::Module)
    candidates = (:default, :component, :apply)
    name = findfirst(symbol -> isdefined(value, symbol), candidates)
    isnothing(name) && throw(ArgumentError("module does not export component, apply, or default"))
    callback = getfield(value, candidates[name])
    requirements = isdefined(value, :inject) ? getfield(value, :inject) : nothing
    configure = isdefined(value, :configure) ? getfield(value, :configure) : identity
    callback isa Component ? callback : Component(callback; name=string(nameof(value)), inject=requirements, config=configure)
end
function projectsource(directory)
    descriptor = joinpath(directory, "Project.toml")
    if isfile(descriptor)
        project = TOML.parsefile(descriptor)
        joinpath(directory, "src", get(project, "name", basename(directory)) * ".jl")
    else
        nothing
    end
end
function nativesource(loader, name)
    Base.isidentifier(name) || throw(ModuleResolutionError(String(name), "component file is absent"))
    root = something(findproject(loader.basepath), loader.basepath)
    project = projectdata(root)
    candidates = modulesources(root, name, project, projectdata(root; filename="Manifest.toml"))
    selected = findfirst(isfile, candidates)
    if isnothing(selected)
        identity = get(get(Dict{String,Any}, project, "deps"), name, nothing)
        packageid = isnothing(identity) ? Base.identify_package(name) : Base.PkgId(UUID(identity), name)
        path = isnothing(packageid) ? nothing : Base.locate_package(packageid)
        isnothing(path) && throw(ModuleResolutionError(String(name), "component is absent from the native project"))
        path
    else
        candidates[selected]
    end
end
function _sourcepath(loader::Loader, name::AbstractString)
    written = startswith(name, "file://") ? localpath(Location(name)) : String(name)
    path = isabspath(written) ? written : joinpath(loader.basepath, written)
    candidates = (path, path * ".jl", isdir(path) ? projectsource(path) : nothing)
    selected = findfirst(candidate -> !isnothing(candidate) && isfile(candidate), candidates)
    realpath(isnothing(selected) ? nativesource(loader, written) : candidates[selected])
end

function _include_generation(modulevalue::Module, source::AbstractString, loader::Loader, parent::String)
    parent = something(Base.source_path(nothing), parent)
    path = abspath(joinpath(dirname(parent), source))
    push!(get!(Set{String}, loader.graph.edges, parent), path)
    get!(Set{String}, loader.graph.edges, path)
    Base.include(modulevalue, path)
end
function _juliaimport(loader::Loader, name::AbstractString)
    path = _sourcepath(loader,name)
    modulevalue = Module(gensym(:CordisGeneration))
    Core.eval(modulevalue, :(const Cordis = $(@__MODULE__)))
    Core.eval(modulevalue, :(include(path::AbstractString) = Cordis._include_generation(@__MODULE__, path, $loader, $path)))
    empty!(get!(Set{String}, loader.graph.edges, path))
    result = Base.include(modulevalue, path)
    component = Base.invokelatest(_modulecomponent, result, modulevalue)
    component isa Component || component isa Function || invokecallback(() -> applicable(component,loader.ctx,nothing)) || throw(ArgumentError("invalid component at $path"))
    loader.graph.generations[path] = modulevalue
    loader.graph.components[path] = component
    loader.graph.resolution[String(name)] = path
    component
end
function importcomponent!(loader, name)
    loaded = invokecallback(() -> applicable(loader.importer, loader, name) ? loader.importer(loader, name) : loader.importer(name))
    component = _modulecomponent(resolvecompletion(loaded))
    loader.cache[String(name)] = component
    component
end
loadcomponent!(loader::Loader, name; fresh=false) = _modulecomponent(name)
function loadcomponent!(loader::Loader, name::AbstractString; fresh=false)
    fresh ? importcomponent!(loader, name) : get!(() -> importcomponent!(loader, name), loader.cache, String(name))
end

function entry(loader::Loader, id::AbstractString)
    parts = split(id, ':'; limit=2)
    item = get(() -> throw(KeyError(id)), loader.store, String(first(parts)))
    if length(parts) == 1
        item
    else
        isnothing(item.subtree) && throw(KeyError(id))
        entry(item.subtree, last(parts))
    end
end
function appendentries!(result, loader, ids; subtrees=true)
    for id in ids
        if haskey(loader.store, id)
            item = loader.store[id]
            push!(result, item)
            appendentries!(result, loader, item.children; subtrees)
            !subtrees || isnothing(item.subtree) || appendentries!(result, item.subtree, item.subtree.roots)
        end
    end
    result
end
entries(loader::Loader) = appendentries!(Entry[], loader, loader.roots)
_entrylist(loader, parent::Nothing) = loader.roots
_entrylist(loader, parent) = entry(loader, parent).children
_syncgroup!(loader, ::Nothing) = nothing
function _syncgroup!(loader, parent)
    group = entry(loader, parent)
    data = Any[_entrydict(loader.store[id].spec) for id in group.children if haskey(loader.store, id)]
    group.spec = _mergespec(group.spec, Dict("config" => data))
    isnothing(group.inner) || acknowledgeconfig!(group.inner, data)
    _syncgroup!(loader, group.parent)
end
_parentcontext(loader, ::Nothing) = loader.ctx
function _parentcontext(loader, parent)
    item = entry(loader, parent)
    isnothing(item.inner) ? item.ctx : contextof(item.inner)
end
struct EntryAncestors{L}
    loader::L
    parent::Union{Nothing,String}
end
function Base.iterate(ancestors::EntryAncestors, parent=ancestors.parent)
    if isnothing(parent)
        nothing
    else
        item = entry(ancestors.loader, parent)
        (item, item.parent)
    end
end
Base.IteratorSize(::Type{<:EntryAncestors}) = Base.SizeUnknown()
Base.eltype(::Type{<:EntryAncestors}) = Entry
ancestorentries(loader, parent) = EntryAncestors(loader, parent)
_parentblocked(loader, item) = any(ancestor -> ancestor.verdict !== false, ancestorentries(loader, item.parent))
function _recordchange!(loader, item; before=nothing, removed=false, parent=item.parent, position=nothing, origin=:runtime, from=missing)
    if !isnothing(loader.commit)
        actualposition = isnothing(position) ? something(findfirst(==(item.spec.id), _entrylist(loader, parent)), 1) : position
        loader.commit((id=item.spec.id, before=before, after=removed ? nothing : _entrydict(item.spec),
            parent=parent, position=actualposition, origin=origin, from=from))
    end
    nothing
end

_realmvalue(loader, item, key, specification::Realm) = specification
_realmvalue(loader, item, key, specification::AbstractString) =
    get!(() -> Realm(specification), loader.namedrealms, (key, String(specification)))
_realmvalue(loader, item, key, specification::Bool) =
    get!(() -> Realm(key), loader.localrealms, (item.spec.id, key))
entryfiber(item) = isnothing(item.outer) ? item.inner : item.outer
entrylive(fiber) = !isnothing(fiber) && lifecycle(fiber).uid !== nothing
function _patchentrycontext!(loader, item, evaluation=item.ctx)
    parent = _parentcontext(loader, item.parent)
    reconfigurescope!(item.ctx, ScopeChange(parent; owner=entryfiber(item)))
    effective = _interpolate(item.spec.intercept, evaluation)
    realms = Dict(key => _realmvalue(loader, item, key, value) for (key, value) in item.spec.isolate)
    reconfigurescope!(item.ctx, ScopeChange(parent; realms, interceptions=effective, provider=item.inner))
    item
end
function _disposeentry!(item::Entry)
    item.disposing = true
    try
        fiber = isnothing(item.outer) ? item.inner : item.outer
        isnothing(fiber) || resolvecompletion(dispose(fiber))
    finally
        item.outer = nothing
        item.inner = nothing
        item.disposing = false
        item.verdict = nothing
    end
    nothing
end

function groupcomponent(item)
    Component(; name="group") do ctx, configuration
        on(ctx, "internal/update", (configuration, next) -> begin
            reconcile!(item.owner, something(configuration, Any[]); parent=item.spec.id, origin=:source)
            nothing
        end)
        reconcile!(item.owner, something(configuration, Any[]); parent=item.spec.id, origin=:source)
        () -> begin
            foreach(id -> haskey(item.owner.store, id) && _disposeentry!(item.owner.store[id]), copy(item.children))
            nothing
        end
    end
end
includeconfiguration(configuration::AbstractString) = Dict("path" => configuration)
includeconfiguration(configuration) = configuration
function includesettings!(source, settings, following, next)
    compatible = all(key -> get(following, key, key == "watch" ? false : nothing) == get(settings[], key, key == "watch" ? false : nothing), ("path", "watch"))
    if compatible
        settings[] = following
        patchsource!(source, get(following, "patches", Any[]))
        nothing
    else
        next()
    end
end
function publishincludepatches!(item, patches)
    configuration = merge(Dict{String,Any}(item.spec.config), Dict("patches" => patches))
    entrylive(item.inner) ? update(item.inner, configuration) : saveentryconfig!(item, configuration)
end
function includeorigin(item)
    SourceOrigin(patches -> publishincludepatches!(item, patches);
        location=path -> sourcelocation(item, path),
        expression=(path, text, offset) -> expressionlocation(item, path, text, offset))
end
function includecomponent(item)
    Component(; name="include") do ctx, raw
        configuration = includeconfiguration(raw)
        owner = item.owner
        loader = Loader(ctx; importer=owner.importer, basepath=owner.basepath, publish=false)
        item.subtree = loader
        source = includesource(loader, configuration, includeorigin(item))
        settings = Ref(configuration)
        on(ctx, "internal/update", (following, next) -> includesettings!(source, settings, following, next))
        () -> close(source)
    end
end
function saveentryconfig!(item, raw)
    legacy = _entrydict(item.spec)
    item.spec = _mergespec(item.spec, Dict("config" => raw))
    _syncgroup!(item.owner, item.parent)
    _recordchange!(item.owner, item; before=legacy, origin=:component)
end
function entrydisposed!(item, fiber)
    owner = lifecycle(contextfiber(item.ctx))
    spontaneous = item.registered && !item.disposing && owner.uid !== nothing && owner.state !== :unloading && fiber === item.inner
    if spontaneous
        legacy = _entrydict(item.spec)
        item.spec = _mergespec(item.spec, Dict("disabled" => true))
        _syncgroup!(item.owner, item.parent)
        _recordchange!(item.owner, item; before=legacy, origin=:component)
    end
end
entryenabled(item) = item.spec.group || !(item.verdict || _parentblocked(item.owner, item))
Base.@nospecializeinfer function _startinner!(loader, item, context, component)
    Base.@nospecialize component
    if item.registered
        item.verdict = Bool(_interpolate(item.spec.disabled, context))
        if entryenabled(item)
            _patchentrycontext!(item.owner, item, context)
            selected = item.spec.group ? groupcomponent(item) : component === :include ? includecomponent(item) : component
            item.inner = use(context, selected, item.spec.config;
                onconfig=raw -> saveentryconfig!(item, raw), ondispose=fiber -> entrydisposed!(item, fiber),
                transform=(ctx, raw) -> item.spec.group ? raw : _interpolate(raw, ctx))
        end
    end
    item.inner
end
entrycurrent(item, epoch) = item.registered && item.epoch == epoch
function entryfailure!(loader, item, error)
    item.error, item.verdict = error, true
    push!(loader.errors, error)
end
Base.@nospecializeinfer function outercomponent(item, component, injections)
    Base.@nospecialize component
    Component(; name="loader:outer", inject=injections) do ctx, _
        if item.registered
            loaded = component in (:group, :include) ? component : loadcomponent!(item.owner, item.spec.name)
            _startinner!(item.owner, item, ctx, loaded)
            () -> (item.verdict = nothing; nothing)
        end
    end
end
function activateentry!(item, epoch)
    name = item.spec.name
    component = item.spec.group ? :group : name in ("include", "@cordisjs/include") ? :include : loadcomponent!(item.owner, name)
    if entrycurrent(item, epoch) && isequal(name, item.spec.name)
        item.component = component
        _patchentrycontext!(item.owner, item)
        injections = _interpolate(item.spec.inject, _parentcontext(item.owner, item.parent))
        if isempty(injections)
            _startinner!(item.owner, item, item.ctx, component)
        else
            item.outer = use(item.ctx, outercomponent(item, component, injections))
        end
    end
end
function initializeentry!(item, epoch)
    _disposeentry!(item)
    enabled = item.spec.group || item.spec.disabled !== true && !_parentblocked(item.owner, item)
    entrycurrent(item, epoch) && enabled && activateentry!(item, epoch)
end
function _scheduleentry!(loader, item)
    previous = item.task
    item.epoch += 1
    epoch = item.epoch
    task = runtask() do
        try
            previous isa Task && previous !== current_task() && !istaskdone(previous) && wait(previous)
            entrycurrent(item, epoch) && initializeentry!(item, epoch)
        catch error
            entryfailure!(item.owner, item, error)
        end
    end
    item.task = task
    push!(loader.tasks, task)
    item
end

function createentry!(loader::Loader, specification; parent=nothing, position=typemax(Int), origin=:runtime)
    spec = EntrySpec(specification)
    if isempty(spec.id)
        loader.counter += 1
        spec = _mergespec(spec,Dict("id"=>"entry-"*string(loader.counter; base=16)))
    end
    occursin(':',spec.id) && throw(ArgumentError("entry id cannot contain ':'"))
    haskey(loader.store,spec.id) && throw(ArgumentError("duplicate entry id: $(spec.id)"))
    context = derive(_parentcontext(loader,parent);entry_id=spec.id)
    item = Entry(spec,loader,parent,context,nothing,nothing,nothing,0,nothing,nothing,nothing,true,false,String[],nothing)
    loader.store[spec.id] = item
    list = _entrylist(loader,parent)
    insert!(list,clamp(position,1,length(list)+1),spec.id)
    origin === :source || _recordchange!(loader,item;origin)
    _scheduleentry!(loader,item)
end
function entryupdateplan(item, previous, following)
    rebuilding = !isequal(previous.name, following.name) || !isequal(previous.inject, following.inject)
    pending = !isnothing(item.task) && !istaskdone(item.task)
    (; rebuild=rebuilding || !entrylive(item.inner) || pending, configure=!isequal(previous.config, following.config) || following.group)
end
function reconfigureentry!(item, plan)
    evaluation = isnothing(item.outer) ? item.ctx : contextof(item.outer)
    try
        item.verdict = Bool(_interpolate(item.spec.disabled, evaluation))
        if entryenabled(item)
            _patchentrycontext!(item.owner, item, evaluation)
            plan.configure && update(item.inner, item.spec.config; no_save=true)
        else
            item.epoch += 1
            item.task = runtask(() -> _disposeentry!(item))
        end
    catch error
        entryfailure!(item.owner, item, error)
        item.task = runtask(() -> _disposeentry!(item))
    end
end
function updateentry!(loader::Loader, id::AbstractString, changes; origin=:runtime)
    item = entry(loader, id)
    previous = item.spec
    following = changes isa EntrySpec ? changes : _mergespec(previous, changes)
    following.id == previous.id || throw(ArgumentError("changing an entry ID requires remove/create"))
    plan = entryupdateplan(item, previous, following)
    item.spec = following
    _syncgroup!(item.owner, item.parent)
    origin === :source || _recordchange!(item.owner, item; before=_entrydict(previous), origin)
    plan.rebuild ? _scheduleentry!(item.owner, item) : reconfigureentry!(item, plan)
    item
end

function removeentry!(loader::Loader, id::AbstractString; origin=:runtime)
    item = entry(loader,id)
    loader=item.owner
    item.registered = false
    item.epoch += 1
    foreach(child -> haskey(loader.store,child) && removeentry!(loader,child;origin=:source),copy(item.children))
    origin === :source || _recordchange!(loader,item;before=_entrydict(item.spec),removed=true,origin)
    filter!(!=(item.spec.id),_entrylist(loader,item.parent))
    delete!(loader.store,item.spec.id)
    _syncgroup!(loader,item.parent)
    foreach(key -> first(key) == item.spec.id && delete!(loader.localrealms,key),collect(keys(loader.localrealms)))
    previous = item.task
    task = runtask() do
        previous isa Task && !istaskdone(previous) && wait(previous)
        _disposeentry!(item)
    end
    push!(loader.tasks,task)
    task
end

function reconcileentry!(loader, spec, parent, origin)
    if !isempty(spec.id) && haskey(loader.store, spec.id)
        item = loader.store[spec.id]
        item.parent == parent || moveentry!(loader, spec.id, parent; origin)
        updateentry!(loader, spec.id, spec; origin)
    else
        createentry!(loader, spec; parent, origin)
    end
end
function reconcile!(loader::Loader, specifications; parent=nothing, origin=:source)
    specifications isa AbstractVector || throw(ArgumentError("entry configuration must be a list"))
    desired = map(EntrySpec, specifications)
    specified = [spec.id for spec in desired if !isempty(spec.id)]
    allunique(specified) || throw(ArgumentError("duplicate entry id"))
    previous = copy(_entrylist(loader, parent))
    following = [reconcileentry!(loader, spec, parent, origin).spec.id for spec in desired]
    removed = setdiff(previous, following)
    foreach(id -> haskey(loader.store, id) && removeentry!(loader, id; origin), removed)
    list = _entrylist(loader, parent)
    empty!(list)
    append!(list, following)
    _syncgroup!(loader, parent)
    loader
end
loadentries!(loader::Loader, specifications) = reconcile!(loader, specifications)
function transferentries!(source, target, members)
    for item in members
        delete!(source.store, item.spec.id)
        target.store[item.spec.id] = item
        item.owner = target
        for key in filter(key -> first(key) == item.spec.id, collect(keys(source.localrealms)))
            target.localrealms[key] = pop!(source.localrealms, key)
        end
    end
end
function movelifecycle!(item)
    if _parentblocked(item.owner, item) && !item.spec.group
        item.task = runtask(() -> _disposeentry!(item))
    elseif isnothing(item.inner)
        _scheduleentry!(item.owner, item)
    end
end
function moveentry!(loader::Loader, id::AbstractString, parent; position=typemax(Int), target=loader, origin=:runtime)
    item = entry(loader, id)
    source = item.owner
    previousparent, previous = item.parent, _entrydict(item.spec)
    ancestors = ancestorentries(target, parent)
    source !== target || all(ancestor -> ancestor !== item, ancestors) || throw(ArgumentError("entry cannot contain itself"))
    members = appendentries!(Entry[], source, [item.spec.id]; subtrees=false)
    relocating = target !== source
    !relocating || all(member -> !haskey(target.store, member.spec.id), members) || throw(ArgumentError("target tree has colliding IDs"))
    if relocating
        origin === :source || _recordchange!(source, item; before=previous, removed=true, origin)
        transferentries!(source, target, members)
    end
    filter!(!=(item.spec.id), _entrylist(source, previousparent))
    item.parent = parent
    list = _entrylist(target, parent)
    insert!(list, clamp(position, 1, length(list) + 1), item.spec.id)
    _syncgroup!(source, previousparent)
    _syncgroup!(target, parent)
    _patchentrycontext!(target, item)
    movelifecycle!(item)
    origin === :source || _recordchange!(target, item; before=relocating ? nothing : previous, origin, from=previousparent)
    item
end


"Wait current import and lifecycle tasks; missing future providers remain pending."
function pendingloadertasks(loader)
    filter!(task -> !istaskdone(task), loader.tasks)
    pending = Union{Task,Fiber}[loader.tasks...]
    for item in entries(loader)
        task = item.task
        task isa Task && !istaskdone(task) && push!(pending, task)
        for fiber in (item.outer, item.inner)
            if !isnothing(fiber)
                status = lifecycle(fiber)
                status.running && !status.current && push!(pending, fiber)
            end
        end
    end
    unique!(filter!(operation -> operation !== current_task(), pending))
end
function settleloadertask!(loader, task)
    try
        wait(task)
    catch error
        push!(loader.errors, error)
    end
end
function loaderwait(loader::Loader)
    pending = pendingloadertasks(loader)
    while !isempty(pending)
        foreach(task -> settleloadertask!(loader, task), pending)
        pending = pendingloadertasks(loader)
    end
    loader
end

Base.wait(loader::Loader) = loaderwait(loader)

public attachsource!, modulepaths, reporterror!

"Construct an independent loader owner with an existing resolution policy."
Loader(context::Context, template::Loader; basepath=template.basepath, commit=nothing, publish=false) =
    Loader(context; importer=template.importer, basepath, commit, publish)
contextof(loader::Loader) = loader.ctx
modulepaths(loader::Loader, paths) = [abspath(joinpath(loader.basepath, path)) for path in paths]
function attachsource!(loader::Loader, source, path, commit)
    loader.source, loader.basepath, loader.commit = source, dirname(path), commit
    loader
end
function reporterror!(loader::Loader, error)
    push!(loader.errors, error)
    nothing
end

function sourcelocation(item::Entry, path=())
    source = item.owner.source
    isnothing(source) ? nothing : sourcelocation(source, item.spec.id, path)
end
function expressionlocation(item::Entry, path, expression::AbstractString, offset::Integer=0)
    source = item.owner.source
    isnothing(source) ? nothing : expressionlocation(source, item.spec.id, path, expression, offset)
end



public ModuleSnapshot, ModuleReplacement, GenerationAttempt, modulesnapshot, preparemodule!,
       loadcomponent!, restoremodules!, commitmodules!, containsmodulepath, modulepathchanged

"Independent module metadata for a replacement plan; owner dictionaries are copied."
struct ModuleSnapshot
    basepath::String
    graph::ModuleGraph
    cache::Dict{String,Any}
end
"A prepared module replacement, without lifecycle or cache mutation."
struct ModuleReplacement
    root::String
    request::String
    component::Any
end
containsmodulepath(path, root) = path == root || startswith(path, root * string(Base.Filesystem.path_separator))
modulepathchanged(path, roots) = any(root -> containsmodulepath(path, root) || basename(root) in ("Project.toml", "Manifest.toml"), roots)
function invalidate!(loader::Loader, paths)
    loader.graph.revision += 1
    roots = Set(abspath(joinpath(loader.basepath, path)) for path in paths)
    names = [name for (name, path) in loader.graph.resolution if modulepathchanged(path, roots)]
    foreach(name -> (delete!(loader.cache, name); delete!(loader.graph.resolution, name)), names)
    loader
end
function graphsnapshot(graph)
    ModuleGraph(Dict(key => copy(value) for (key, value) in graph.edges), copy(graph.hosts), copy(graph.native),
        copy(graph.generations), copy(graph.components), copy(graph.resolution), graph.revision)
end
struct GenerationAttempt
    component::Any
    error::Any
end
function preparemodule!(loader::Loader, request)
    try
        GenerationAttempt(loadcomponent!(loader, request; fresh=true), nothing)
    catch error
        GenerationAttempt(nothing, error)
    end
end
function restoregeneration!(loader, previous, cache, root)
    graph = loader.graph
    fresh = setdiff(moduleclosure(graph, [root]), keys(previous.edges))
    foreach(path -> delete!(graph.edges, path), fresh)
    for field in (:generations, :components)
        old, current = getfield(previous, field), getfield(graph, field)
        haskey(old, root) && (current[root] = old[root])
    end
    graph.edges[root] = get(Set{String}, previous.edges, root)
    for path in moduleclosure(previous, [root])
        haskey(previous.edges, path) && (graph.edges[path] = copy(previous.edges[path]))
    end
    for (name, path) in previous.resolution
        if path == root
            haskey(cache, name) && (loader.cache[name] = cache[name])
            graph.resolution[name] = path
        end
    end
end
function commitgeneration!(loader, snapshot, replacement::ModuleReplacement)
    previous, root, following = snapshot.graph, replacement.root, replacement.component
    fibers = replace!(loader.ctx, previous.components[root], following)
    followingpath = get(loader.graph.resolution, replacement.request, root)
    for (name, path) in previous.resolution
        if path == root
            loader.cache[name] = following
            loader.graph.resolution[name] = followingpath
        end
    end
    if followingpath != root
        foreach(field -> delete!(getfield(loader.graph, field), root), (:generations, :components, :edges))
    end
    fibers
end

modulesnapshot(loader::Loader) = ModuleSnapshot(loader.basepath, graphsnapshot(loader.graph), copy(loader.cache))
function restoremodules!(loader::Loader, snapshot::ModuleSnapshot, roots)
    foreach(root -> restoregeneration!(loader, snapshot.graph, snapshot.cache, root), roots)
    loader
end
function commitmodules!(loader::Loader, snapshot::ModuleSnapshot, replacements)
    fibers = Fiber[]
    foreach(replacement -> append!(fibers, commitgeneration!(loader, snapshot, replacement)), replacements)
    fibers
end

include("loader_source.jl")
include("loader_reload.jl")
