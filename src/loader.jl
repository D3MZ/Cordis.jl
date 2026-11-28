using TOML, JSON3, YAML, SHA, FileWatching

export Loader, Entry, EntrySpec, ConfigExpression, SourceLocation, ConfigFileError,
       loadentries!, reconcile!, entries, entry, createentry!, updateentry!, removeentry!, moveentry!, loaderwait,
       IncludeSource, refresh!, flush!, stop!, applyoverlay, routejournal, reducejournal, JournalRecord, EntryJournal,
       ModuleGraph, ReloadCoordinator, reload!, invalidate!, moduleclosure, reloadunits, watchreload!,
       sourcelocation, expressionlocation

struct SourceLocation
    filename::String
    line::Int
    column::Int
    first::Int
    last::Int
end
struct ConfigFileError <: Exception
    stage::Symbol
    filename::String
    cause::Any
    location::Union{Nothing,SourceLocation}
end
Base.showerror(io::IO, error::ConfigFileError) = begin
    print(io, "failed to ", error.stage, " config file ", error.filename, ": ")
    showerror(io, error.cause isa Exception ? error.cause : ErrorException(string(error.cause)))
    isnothing(error.location) || print(io, " (", error.location.line, ':', error.location.column, ')')
end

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
    haskey(value, "__juliaExpr") && return _interpolate(ConfigExpression(value["__juliaExpr"]), context)
    haskey(value, "__jsExpr") && throw(ArgumentError("JavaScript configuration requires a JavaScript expression adapter; use ConfigExpression for native Julia"))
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
function EntrySpec(name; id="", config=nothing, group=false, inject=nothing, disabled=false, isolate=Dict(), intercept=Dict())
    all(value -> value === true || value isa AbstractString || value isa Realm, values(something(isolate,Dict()))) ||
        throw(ArgumentError("isolation labels must be true, strings, or native Realm values"))
    EntrySpec(String(id), name, config, Bool(group), _requirements(inject), disabled,
        Dict{String,Any}(string(key)=>value for (key,value) in pairs(something(isolate, Dict()))),
        Dict{String,Any}(string(key)=>value for (key,value) in pairs(something(intercept, Dict()))))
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
function Loader(ctx::Context=Context(); importer=_juliaimport, basepath=pwd(), commit=nothing, publish=true)
    namedrealms = get!(() -> Dict{Tuple{String,String},Any}(), rootcontext(ctx).metadata, :loader_namedrealms)
    loader = Loader(ctx, importer, abspath(basepath), Dict{String,Entry}(), String[], Dict{String,Any}(),
        Dict{Tuple{String,String},Any}(), namedrealms, ModuleGraph(), commit, UInt64(0), Any[], Task[],nothing)
    publish && provide(ctx, "loader", loader)
    loader
end
function _modulecomponent(value)
    value isa Module || return value
    name=findfirst(symbol -> isdefined(value,symbol),(:default,:component,:apply))
    isnothing(name) && throw(ArgumentError("module does not export component, apply, or default"))
    callback=getfield(value,(:default,:component,:apply)[name])
    callback isa Component && return callback
    requirements=isdefined(value,:inject) ? getfield(value,:inject) : nothing
    configure=isdefined(value,:configure) ? getfield(value,:configure) : identity
    Component(callback;name=string(nameof(value)),inject=requirements,config=configure)
end
function _sourcepath(loader::Loader,name::AbstractString)
    written=startswith(name,"file://") ? _localpath(Location(name)) : String(name)
    path=isabspath(written) ? written : joinpath(loader.basepath,written)
    isfile(path) && return realpath(path)
    isfile(path*".jl") && return realpath(path*".jl")
    if isdir(path) && isfile(joinpath(path,"Project.toml"))
        project=TOML.parsefile(joinpath(path,"Project.toml"))
        candidate=joinpath(path,"src",get(project,"name",basename(path))*".jl")
        isfile(candidate) && return realpath(candidate)
    end
    Base.isidentifier(written) || throw(PackageOperationError(:module_not_found,String(name),"component file is absent"))
    root=try projectroot(loader.basepath) catch;loader.basepath end
    projectfile=joinpath(root,"Project.toml")
    project=isfile(projectfile) ? TOML.parsefile(projectfile) : Dict{String,Any}()
    declaration=get(get(project,"sources",Dict()),written,nothing)
    if declaration isa AbstractDict && haskey(declaration,"path")
        candidate=joinpath(root,declaration["path"],"src",written*".jl")
        isfile(candidate) && return realpath(candidate)
    end
    manifest=joinpath(root,"Manifest.toml")
    if isfile(manifest)
        records=get(get(TOML.parsefile(manifest),"deps",Dict()),written,Any[])
        for record in (records isa AbstractVector ? records : [records])
            if haskey(record,"path")
                candidate=joinpath(root,record["path"],"src",written*".jl")
                isfile(candidate) && return realpath(candidate)
            end
        end
    end
    identity=get(get(project,"deps",Dict()),written,nothing)
    packageid=isnothing(identity) ? Base.identify_package(written) : Base.PkgId(UUID(identity),written)
    candidate=isnothing(packageid) ? nothing : Base.locate_package(packageid)
    isnothing(candidate) && throw(PackageOperationError(:module_not_found,String(name),"component is absent from the native project"))
    realpath(candidate)
end
function _include_generation(modulevalue::Module, source::AbstractString, loader::Loader, parent::String)
    parent = something(Base.source_path(nothing), parent)
    path = abspath(joinpath(dirname(parent), source))
    push!(get!(loader.graph.edges, parent, Set{String}()), path)
    get!(loader.graph.edges, path, Set{String}())
    Base.include(modulevalue, path)
end
function _juliaimport(loader::Loader, name::AbstractString)
    path = _sourcepath(loader,name)
    modulevalue = Module(gensym(:CordisGeneration))
    Core.eval(modulevalue, :(const Cordis = $(@__MODULE__)))
    Core.eval(modulevalue, :(include(path::AbstractString) = Cordis._include_generation(@__MODULE__, path, $loader, $path)))
    empty!(get!(loader.graph.edges, path, Set{String}()))
    result = Base.include(modulevalue, path)
    component = Base.invokelatest() do
        _modulecomponent(result isa Module ? result :
            isdefined(modulevalue, :component) || isdefined(modulevalue, :apply) || isdefined(modulevalue, :default) ? modulevalue : result)
    end
    component isa Component || component isa Function || _entry(() -> applicable(component,loader.ctx,nothing)) || throw(ArgumentError("invalid component at $path"))
    loader.graph.generations[path] = modulevalue
    loader.graph.components[path] = component
    loader.graph.resolution[String(name)] = path
    component
end
function _importcomponent(loader::Loader, name; fresh=false)
    name isa AbstractString || return _modulecomponent(name)
    !fresh && haskey(loader.cache, name) && return loader.cache[name]
    loaded = applicable(loader.importer, loader, name) ? Base.invokelatest(loader.importer, loader, name) : Base.invokelatest(loader.importer, name)
    result = loaded isa Task ? fetch(loaded) : loaded
    component = _modulecomponent(result)
    loader.cache[String(name)] = component
    component
end

function entry(loader::Loader, id::AbstractString)
    parts = split(id, ':'; limit=2)
    item = get(() -> throw(KeyError(id)), loader.store, String(first(parts)))
    length(parts) == 1 && return item
    isnothing(item.subtree) && throw(KeyError(id))
    entry(item.subtree, last(parts))
end
function entries(loader::Loader)
    result = Entry[]
    function visit(ids)
        for id in ids
            haskey(loader.store, id) || continue
            item = loader.store[id]
            push!(result, item)
            visit(item.children)
            isnothing(item.subtree) || append!(result, entries(item.subtree))
        end
    end
    visit(loader.roots)
    result
end
_entrylist(loader, parent) = isnothing(parent) ? loader.roots : entry(loader, parent).children
function _syncgroup!(loader,parent)
    isnothing(parent) && return
    group=entry(loader,parent)
    data=Any[_entrydict(loader.store[id].spec) for id in group.children if haskey(loader.store,id)]
    group.spec=_mergespec(group.spec,Dict("config"=>data))
    isnothing(group.inner) || (group.inner.config=data)
    _syncgroup!(loader,group.parent)
end
_parentcontext(loader, parent) = isnothing(parent) ? loader.ctx : begin
    item = entry(loader, parent)
    isnothing(item.inner) ? item.ctx : item.inner.ctx
end
function _parentblocked(loader, item)
    parent = item.parent
    while !isnothing(parent)
        ancestor = entry(loader, parent)
        ancestor.verdict === false || return true
        parent = ancestor.parent
    end
    false
end
function _recordchange!(loader, item; before=nothing, removed=false, parent=item.parent, position=nothing, origin=:runtime,from=missing)
    isnothing(loader.commit) && return
    actualposition = isnothing(position) ? something(findfirst(==(item.spec.id), _entrylist(loader,parent)), 1) : position
    loader.commit((id=item.spec.id, before=before, after=removed ? nothing : _entrydict(item.spec),
        parent=parent, position=actualposition, origin=origin,from=from))
end

function _realmvalue(loader, item, key, specification)
    specification === true && return get!(() -> Realm(key), loader.localrealms, (item.spec.id,key))
    specification isa AbstractString && return get!(() -> Realm(specification), loader.namedrealms, (key,String(specification)))
    specification isa Realm && return specification
    parent = _parentcontext(loader, item.parent)
    realm = _realm(parent,key)
    isnothing(realm) ? get!(() -> Realm(key), rootcontext(parent).realms, key) : realm
end
function _patchentrycontext!(loader, item, evaluation=item.ctx)
    parent = _parentcontext(loader,item.parent)
    target = isnothing(item.outer) ? item.inner : item.outer
    if !isnothing(target) && target.uid !== nothing && item.ctx.fiber !== parent.fiber
        isnothing(target.ownerhandle) || leak(target.parent,target.ownerhandle)
        target.ownerhandle=nothing
    end
    item.ctx.parent = parent
    item.ctx.fiber = parent.fiber
    isnothing(target) || target.uid === nothing || transfer!(target,item.ctx)
    effective = _interpolate(item.spec.intercept,evaluation)
    empty!(item.ctx.interceptions)
    merge!(item.ctx.interceptions, effective)
    names = union(Set(keys(item.ctx.realms)), Set(keys(item.spec.isolate)))
    for key in names
        realm = _realmvalue(loader,item,key,get(item.spec.isolate,key,false))
        if !isnothing(item.inner) && item.inner.uid !== nothing
            remap!(item.inner.ctx,key,realm)
        end
        item.ctx.realms[key] = realm
    end
    isempty(names) || notify!(item.ctx,collect(names))
    item
end
function _disposeentry!(item::Entry)
    item.disposing = true
    try
        fiber = isnothing(item.outer) ? item.inner : item.outer
        isnothing(fiber) || _awaitresult(dispose(fiber))
    finally
        item.outer = nothing
        item.inner = nothing
        item.disposing = false
        item.verdict = nothing
    end
    nothing
end

function _startinner!(loader, item, context, component)
    loader = item.owner
    item.registered || return nothing
    item.verdict = Bool(_interpolate(item.spec.disabled,context))
    !item.spec.group && (item.verdict || _parentblocked(loader,item)) && return nothing
    _patchentrycontext!(loader,item,context)
    selected = component
    if item.spec.group
        selected = Component((ctx, configuration) -> begin
            on(ctx,"internal/update",(configuration,next) -> begin
                reconcile!(item.owner,something(configuration,Any[]);parent=item.spec.id,origin=:source)
                nothing
            end)
            reconcile!(item.owner,something(configuration,Any[]);parent=item.spec.id,origin=:source)
            () -> begin
                foreach(id -> haskey(item.owner.store,id) && _disposeentry!(item.owner.store[id]),copy(item.children))
                nothing
            end
        end;name="group")
    elseif component === :include
        selected = Component((ctx,configuration) -> begin
            configuration isa AbstractString && (configuration = Dict("path"=>configuration))
            owner = item.owner
            subloader = Loader(ctx;importer=owner.importer,basepath=owner.basepath,publish=false)
            item.subtree = subloader
            source = IncludeSource(subloader,configuration["path"];defaults=get(configuration,"initial",nothing),patches=get(configuration,"patches",Any[]),watch=get(configuration,"watch",false),parententry=item)
            settings=Ref(configuration)
            on(ctx,"internal/update",(following,next) -> begin
                get(following,"path",nothing)==get(settings[],"path",nothing) &&
                    get(following,"watch",false)==get(settings[],"watch",false) || return next()
                settings[]=following
                source.patches=deepcopy(Any[get(following,"patches",Any[])...])
                _applysource!(source)
                nothing
            end)
            refresh!(source)
            isnothing(source.error) || throw(source.error)
            () -> stop!(source)
        end;name="include")
    end
    commit = raw -> begin
        legacy = _entrydict(item.spec)
        item.spec = _mergespec(item.spec,Dict("config"=>raw))
        _syncgroup!(item.owner,item.parent)
        _recordchange!(item.owner,item;before=legacy,origin=:component)
    end
    ondispose = fiber -> begin
        if item.registered && !item.disposing && item.ctx.fiber.uid !== nothing && item.ctx.fiber.state !== :unloading && fiber === item.inner
            legacy = _entrydict(item.spec)
            item.spec = _mergespec(item.spec,Dict("disabled"=>true))
            _syncgroup!(item.owner,item.parent)
            _recordchange!(item.owner,item;before=legacy,origin=:component)
        end
    end
    item.inner = use(context, selected, item.spec.config; onconfig=commit, ondispose,
        transform=(ctx,raw) -> item.spec.group ? raw : _interpolate(raw,ctx))
    item.inner
end

function _scheduleentry!(loader, item)
    previous = item.task
    item.epoch += 1
    epoch = item.epoch
    task = runtask() do
        try
            previous isa Task && previous !== current_task() && !istaskdone(previous) && wait(previous)
            loader = item.owner
            item.registered && item.epoch == epoch || return
            _disposeentry!(item)
            item.registered && item.epoch == epoch || return
            !item.spec.group && item.spec.disabled === true && return
            !item.spec.group && _parentblocked(loader,item) && return
            name = item.spec.name
            component = item.spec.group ? :group : name in ("include","@cordisjs/include") ? :include : _importcomponent(loader,name)
            item.registered && item.epoch == epoch && isequal(name,item.spec.name) || return
            item.component = component
            _patchentrycontext!(loader,item)
            injections = _interpolate(item.spec.inject,_parentcontext(loader,item.parent))
            if isempty(injections)
                _startinner!(loader,item,item.ctx,component)
            else
                outercomponent = Component((ctx,_) -> begin
                    item.registered || return nothing
                    loaded = component in (:group,:include) ? component : _importcomponent(item.owner,item.spec.name)
                    _startinner!(item.owner,item,ctx,loaded)
                    () -> (item.verdict = nothing; nothing)
                end;name="loader:outer",inject=injections)
                item.outer = use(item.ctx,outercomponent)
            end
        catch error
            item.error = error
            item.verdict = true
            push!(loader.errors,error)
        end
    end
    item.task = task
    push!(loader.tasks,task)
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
function updateentry!(loader::Loader, id::AbstractString, changes; origin=:runtime)
    item = entry(loader,id)
    loader=item.owner
    legacy = item.spec
    following = changes isa EntrySpec ? changes : _mergespec(legacy,changes)
    following.id == legacy.id || throw(ArgumentError("changing an entry ID requires remove/create"))
    item.spec = following
    _syncgroup!(loader,item.parent)
    origin === :source || _recordchange!(loader,item;before=_entrydict(legacy),origin)
    rebuilding = !isequal(legacy.name,following.name) || !isequal(legacy.inject,following.inject)
    live = !isnothing(item.inner) && item.inner.uid !== nothing
    if rebuilding || !live || !isnothing(item.task) && !istaskdone(item.task)
        return _scheduleentry!(loader,item)
    end
    evaluation = isnothing(item.outer) ? item.ctx : item.outer.ctx
    try
        item.verdict = Bool(_interpolate(following.disabled,evaluation))
        if !following.group && (item.verdict || _parentblocked(loader,item))
            item.epoch += 1
            item.task = runtask(() -> _disposeentry!(item))
        else
            _patchentrycontext!(loader,item,evaluation)
            if !isequal(legacy.config,following.config) || following.group
                update(item.inner,following.config;no_save=true)
            end
        end
    catch error
        item.error = error
        item.verdict = true
        push!(loader.errors,error)
        item.task = runtask(() -> _disposeentry!(item))
    end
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

function reconcile!(loader::Loader, specifications; parent=nothing, origin=:source)
    specifications isa AbstractVector || throw(ArgumentError("entry configuration must be a list"))
    desired = map(EntrySpec,specifications)
    oldids = copy(_entrylist(loader,parent))
    newids = String[]
    for spec in desired
        item = if !isempty(spec.id) && haskey(loader.store,spec.id)
            existing = loader.store[spec.id]
            existing.parent == parent || moveentry!(loader,spec.id,parent;origin)
            updateentry!(loader,spec.id,spec;origin)
        else
            createentry!(loader,spec;parent,origin)
        end
        item.spec.id in newids && throw(ArgumentError("duplicate entry id: $(item.spec.id)"))
        push!(newids,item.spec.id)
    end
    foreach(id -> id in newids || haskey(loader.store,id) && removeentry!(loader,id;origin),oldids)
    list = _entrylist(loader,parent)
    empty!(list)
    append!(list,newids)
    _syncgroup!(loader,parent)
    loader
end
loadentries!(loader::Loader,specifications) = reconcile!(loader,specifications)
function moveentry!(loader::Loader,id::AbstractString,parent;position=typemax(Int),target=loader,origin=:runtime)
    item = entry(loader,id)
    previousparent=item.parent
    cursor = parent
    while !isnothing(cursor)
        target === loader && cursor == id && throw(ArgumentError("entry cannot contain itself"))
        cursor = entry(target,cursor).parent
    end
    legacy = _entrydict(item.spec)
    members = Entry[]
    if target !== loader
        function collectmembers(current)
            push!(members,current)
            foreach(child -> collectmembers(loader.store[child]),current.children)
        end
        collectmembers(item)
        any(member -> haskey(target.store,member.spec.id),members) && throw(ArgumentError("target tree has colliding IDs"))
        origin === :source || _recordchange!(loader,item;before=legacy,removed=true,origin)
    end
    filter!(!=(id),_entrylist(loader,item.parent))
    if target !== loader
        foreach(members) do member
            delete!(loader.store,member.spec.id)
            target.store[member.spec.id] = member
            member.owner = target
            for key in filter(key -> first(key)==member.spec.id,collect(keys(loader.localrealms)))
                target.localrealms[key] = pop!(loader.localrealms,key)
            end
        end
    end
    item.parent = parent
    list = _entrylist(target,parent)
    insert!(list,clamp(position,1,length(list)+1),item.spec.id)
    _syncgroup!(loader,previousparent)
    _syncgroup!(target,parent)
    _patchentrycontext!(target,item)
    _parentblocked(target,item) && !item.spec.group ? (item.task=runtask(() -> _disposeentry!(item))) :
        isnothing(item.inner) && _scheduleentry!(target,item)
    origin === :source || _recordchange!(target,item;before=target === loader ? legacy : nothing,origin,from=previousparent)
    item
end

"Wait current import and lifecycle tasks; missing future providers remain pending."
function loaderwait(loader::Loader)
    while true
        filter!(task -> !istaskdone(task),loader.tasks)
        pending = filter(task -> task !== current_task(),copy(loader.tasks))
        for item in entries(loader)
            for task in (item.task,isnothing(item.outer) ? nothing : item.outer.task,isnothing(item.inner) ? nothing : item.inner.task)
                task isa Task && task !== current_task() && !istaskdone(task) && push!(pending,task)
            end
        end
        isempty(pending) && return loader
        foreach(pending) do task
            try wait(task) catch error; push!(loader.errors,error) end
        end
    end
end
Base.wait(loader::Loader) = loaderwait(loader)

struct JournalRecord
    kind::Symbol
    created::Bool
    parent::Any
    position::Int
    changes::Dict{String,Any}
end
JournalRecord(kind::Symbol;created=false,parent=missing,position=typemax(Int),changes=Dict()) =
    JournalRecord(kind,created,parent,position,Dict{String,Any}(string(key)=>value for (key,value) in pairs(changes)))
mutable struct EntryJournal
    order::Vector{String}
    records::Dict{String,JournalRecord}
end
EntryJournal() = EntryJournal(String[],Dict{String,JournalRecord}())
Base.length(journal::EntryJournal) = length(journal.records)
Base.isempty(journal::EntryJournal) = isempty(journal.records)
Base.iterate(journal::EntryJournal,state=1) = state > length(journal.order) ? nothing : (journal.order[state]=>journal.records[journal.order[state]],state+1)
function _mergejournal!(journal,id,newer)
    older = get(journal.records,id,nothing)
    if newer.kind === :remove && !isnothing(older) && older.created
        delete!(journal.records,id)
        filter!(!=(id),journal.order)
        return journal
    end
    if !isnothing(older) && newer.kind !== :remove
        newer = JournalRecord(:upsert;created=older.kind === :remove ? false : older.created,
            parent=ismissing(newer.parent) ? older.parent : newer.parent,
            position=ismissing(newer.parent) ? older.position : newer.position,
            changes=merge(older.changes,newer.changes))
    end
    haskey(journal.records,id) || push!(journal.order,id)
    journal.records[id] = newer
    journal
end
function reducejournal(records)
    journal = EntryJournal()
    foreach(pair -> _mergejournal!(journal,string(first(pair)),last(pair)),records)
    journal
end
function _flatentries(data,parent=nothing,result=Dict{String,Any}())
    for (position,options) in enumerate(data)
        haskey(options,"id") && (result[String(options["id"])] = (parent=parent,position=position,options=options,list=data))
        get(options,"group",false) && get(options,"config",nothing) isa AbstractVector && _flatentries(options["config"],get(options,"id",nothing),result)
    end
    result
end
function _detach!(data,id)
    flat = get(_flatentries(data),id,nothing)
    isnothing(flat) && return nothing
    deleteat!(flat.list,flat.position)
    flat.options
end
function _place!(data,options,parent,position)
    list = data
    if !isnothing(parent)
        flat = get(_flatentries(data),parent,nothing)
        isnothing(flat) && return false
        get(flat.options,"group",false) || return false
        list = get!(flat.options,"config",Any[])
    end
    insert!(list,clamp(position,1,length(list)+1),options)
    true
end
function _applychanges!(options,changes)
    for (key,value) in changes
        ismissing(value) ? delete!(options,key) : (options[key]=deepcopy(value))
    end
    options
end
function _applyjournal(data,journal)
    result = deepcopy(data)
    for (id,record) in journal
        record.kind === :remove && (_detach!(result,id);continue)
        flat = get(_flatentries(result),id,nothing)
        if isnothing(flat)
            options = _applychanges!(Dict{String,Any}("id"=>id),record.changes)
            _place!(result,options,ismissing(record.parent) ? nothing : record.parent,record.position)
        else
            _applychanges!(flat.options,record.changes)
            if !ismissing(record.parent) && flat.parent != record.parent
                _detach!(result,id)
                _place!(result,flat.options,record.parent,record.position) || _place!(result,flat.options,flat.parent,flat.position)
            end
        end
    end
    result
end

const _fileowner = (:file,0,"")
_entryowner(overlay,id) = get(overlay.owners,id,_fileowner)
_keyowner(overlay,id,key) = get(overlay.keyowners,(id,String(key)),_entryowner(overlay,id))
function _ensureids!(data,used,counter=Ref(0))
    for options in data
        if !haskey(options,"id") || isempty(string(options["id"]))
            counter[]+=1
            id="patch-"*string(counter[];base=16)
            while id in used
                counter[]+=1;id="patch-"*string(counter[];base=16)
            end
            options["id"]=id
        end
        push!(used,String(options["id"]))
        get(options,"group",false) && get(options,"config",nothing) isa AbstractVector && _ensureids!(options["config"],used,counter)
    end
    data
end

"Ordered overlays return fresh data, normalized patches, and entry/key provenance."
function applyoverlay(data,patches=Any[])
    result=deepcopy(data)
    normalized=deepcopy(Any[patches...])
    owners=Dict{String,Any}()
    keyowners=Dict{Tuple{String,String},Any}()
    index=Dict{String,Any}()
    diagnostics=String[]
    used=Set(keys(_flatentries(result)))
    counter=Ref(0)
    function mount(list,owner)
        for (id,flat) in _flatentries(list)
            index[id]=flat.options
            owners[id]=owner
            foreach(key -> first(key)==id && delete!(keyowners,key),collect(keys(keyowners)))
        end
    end
    function unmount(list)
        for id in keys(_flatentries(list))
            delete!(index,id);delete!(owners,id)
            foreach(key -> first(key)==id && delete!(keyowners,key),collect(keys(keyowners)))
        end
    end
    mount(result,_fileowner)
    for (position,patch) in enumerate(normalized)
        id=get(patch,"id",nothing)
        target=isnothing(id) ? nothing : get(index,id,nothing)
        if haskey(patch,"insert")
            if !isnothing(id) && (isnothing(target) || !get(target,"group",false))
                push!(diagnostics,"insert target is not a group");continue
            end
            _ensureids!(patch["insert"],used,counter)
            inserted=deepcopy(patch["insert"])
            list=isnothing(target) ? result : get!(target,"config",Any[])
            list isa AbstractVector || (target["config"]=list=Any[])
            append!(list,inserted)
            mount(inserted,(:embedded,position,"insert"))
            continue
        end
        if isnothing(id) || isnothing(target)
            push!(diagnostics,"patch target is absent");continue
        end
        if haskey(patch,"name") && patch["name"]!=get(target,"name",nothing)
            push!(diagnostics,"patch name mismatch");continue
        end
        if haskey(patch,"config") && get(target,"group",false) && get(target,"config",nothing) isa AbstractVector
            unmount(target["config"])
        end
        if haskey(patch,"config") && get(target,"group",false) && patch["config"] isa AbstractVector
            _ensureids!(patch["config"],used,counter)
        end
        for (key,value) in patch
            key in ("id","name","insert") && continue
            target[key]=deepcopy(value)
            keyowners[(id,key)]=(:patch,position,key)
        end
        if haskey(patch,"config") && get(target,"group",false) && target["config"] isa AbstractVector
            mount(target["config"],(:embedded,position,"config"))
        end
    end
    (data=result,patches=normalized,owners=owners,keyowners=keyowners,diagnostics=diagnostics)
end

"Route each journal operation through its current file or patch owner, returning fresh values."
function routejournal(data,patches,journal)
    data=deepcopy(data)
    overlay=applyoverlay(data,patches)
    patches=overlay.patches
    diagnostics=copy(overlay.diagnostics)
    function container(owner)
        first(owner)===:file && return (list=data,parent=nothing)
        patch=patches[owner[2]]
        (list=patch[owner[3]],parent=get(patch,"id",nothing))
    end
    function children(parent)
        owner=_keyowner(overlay,parent,"config")
        first(owner)===:file && return nothing
        if first(owner)===:patch
            value=get(patches[owner[2]],"config",nothing)
            return value isa AbstractVector ? value : nothing
        end
        found=get(_flatentries(container(owner).list),parent,nothing)
        isnothing(found) ? nothing : get!(found.options,"config",Any[])
    end
    function place(options,parent,position)
        list=isnothing(parent) ? nothing : children(parent)
        if !isnothing(list)
            insert!(list,clamp(position,1,length(list)+1),options)
        elseif !_place!(data,options,parent,position)
            push!(diagnostics,"cannot place $(options["id"]): group is absent")
        end
    end
    for (id,record) in journal
        owner=_entryowner(overlay,id)
        storage=container(owner)
        if record.kind===:remove
            _detach!(storage.list,id)
            overlay=applyoverlay(data,patches);patches=overlay.patches
            continue
        end
        current=get(_flatentries(storage.list),id,nothing)
        if isnothing(current)
            options=_applychanges!(Dict{String,Any}("id"=>id),record.changes)
            place(options,ismissing(record.parent) ? nothing : record.parent,record.position)
            overlay=applyoverlay(data,patches);patches=overlay.patches
            continue
        end
        parent=isnothing(current.parent) ? storage.parent : current.parent
        if !ismissing(record.parent) && parent!=record.parent
            _detach!(storage.list,id)
            _applychanges!(current.options,record.changes)
            place(current.options,record.parent,record.position)
            overlay=applyoverlay(data,patches);patches=overlay.patches
            continue
        end
        for (key,value) in record.changes
            keyowner=_keyowner(overlay,id,key)
            destination=first(keyowner)===:patch ? patches[keyowner[2]] : current.options
            _applychanges!(destination,Dict(key=>value))
        end
    end
    (data=data,patches=patches,diagnostics=diagnostics)
end

mutable struct IncludeSource
    loader::Any
    path::String
    defaults::Any
    patches::Vector{Any}
    snapshot::Vector{Any}
    text::Union{Nothing,String}
    journal::EntryJournal
    invalid::Bool
    stopped::Bool
    mutex::ReentrantLock
    watcher::Any
    error::Any
    locations::Dict{Tuple,SourceLocation}
    nodes::Dict{Tuple,Any}
    anonymous::Dict{String,Any}
    writer::Any
    parententry::Any
end

function IncludeSource(loader::Loader,path::AbstractString;defaults=nothing,patches=Any[],watch=false,parententry=nothing)
    absolute = abspath(joinpath(loader.basepath,path))
    source = IncludeSource(loader,absolute,defaults,deepcopy(Any[patches...]),Any[],nothing,EntryJournal(),false,false,ReentrantLock(),nothing,nothing,Dict{Tuple,SourceLocation}(),Dict{Tuple,Any}(),Dict{String,Any}(),nothing,parententry)
    loader.source=source
    loader.basepath=dirname(absolute)
    loader.commit = change -> _includecommit!(source,change)
    if watch
        source.watcher = runtask() do
            while !source.stopped
                event = FileWatching.watch_file(source.path,0.1)
                event.timedout || source.stopped || refresh!(source)
            end
        end
    end
    effect(loader.ctx,() -> () -> stop!(source);label="loader.include")
    source
end
function _queuewrite!(source)
    source.stopped && return
    if isnothing(source.writer) || istaskdone(source.writer)
        source.writer=runtask() do
            yield()
            while !source.stopped
                journal=source.journal
                flush!(source)
                isempty(source.journal) && return
                source.journal===journal && return
                yield()
            end
        end
    end
    nothing
end
function _includecommit!(source,change)
    change.origin === :source && return
    if isnothing(change.after)
        _mergejournal!(source.journal,change.id,JournalRecord(:remove))
        _queuewrite!(source)
        return
    end
    changes = Dict{String,Any}()
    before = something(change.before,Dict{String,Any}())
    for key in union(Set(keys(before)),Set(keys(change.after)))
        key == "id" && continue
        isequal(get(before,key,missing),get(change.after,key,missing)) || (changes[key]=get(change.after,key,missing))
    end
    _mergejournal!(source.journal,change.id,JournalRecord(:upsert;created=isnothing(change.before),
        parent=isnothing(change.before) || !ismissing(change.from) ? change.parent : missing,position=change.position,changes))
    _queuewrite!(source)
end
function _stableids!(data,previous,counter=Ref(0);anonymous=Dict{String,Any}(),reserved=Set{String}())
    used=union(reserved,Set(keys(_flatentries(data))))
    previousids=Set(keys(_flatentries(previous)))
    candidates=copy(anonymous)
    following=Dict{String,Any}()
    function assign(list,parent=nothing)
        for options in list
            options isa AbstractDict || throw(ArgumentError("entry must be a mapping"))
            if !haskey(options,"id") || isempty(string(options["id"]))
                raw=deepcopy(options)
                candidate=findfirst(info -> info.parent==parent && !(info.id in used) && isequal(info.options,raw),candidates)
                if isnothing(candidate)
                    counter[] += 1
                    candidate = "anonymous-"*string(counter[];base=16)
                    while candidate in used || candidate in previousids
                        counter[] += 1
                        candidate = "anonymous-"*string(counter[];base=16)
                    end
                end
                delete!(candidates,candidate)
                following[candidate]=(id=candidate,parent=parent,options=raw)
                options["id"]=candidate
                push!(used,candidate)
            end
            EntrySpec(options)
            if get(options,"group",false) && get(options,"config",nothing) isa AbstractVector
                assign(options["config"],options["id"])
            end
        end
    end
    assign(data)
    empty!(anonymous)
    merge!(anonymous,following)
    data
end
_datatree(value) = value
_datatree(value::AbstractDict) = Dict{String,Any}(string(key)=>_datatree(item) for (key,item) in value)
_datatree(value::AbstractVector) = Any[_datatree(item) for item in value]
function _yaml_document(text)
    resolver=YAML.Resolver()
    filter!(pair -> !(first(pair) in ("tag:yaml.org,2002:timestamp","tag:yaml.org,2002:merge","tag:yaml.org,2002:value","tag:yaml.org,2002:yaml")),resolver.implicit_resolvers)
    for index in eachindex(resolver.implicit_resolvers)
        first(resolver.implicit_resolvers[index])=="tag:yaml.org,2002:int" || continue
        resolver.implicit_resolvers[index]=("tag:yaml.org,2002:int",r"^[-+]?(?:0o[0-7]+|0x[0-9a-fA-F]+|[0-9]+)$")
    end
    events=YAML.EventStream(YAML.TokenStream(IOBuffer(text)))
    node=YAML.compose(events,resolver)
    YAML.peek(events) isa YAML.DocumentStartEvent && throw(ArgumentError("config file must contain one YAML document"))
    node
end
function _yaml_integer(constructor,node)
    value=node.value
    sign=startswith(value,'-') ? -1 : 1
    digits=startswith(value,('+','-')) ? value[2:end] : value
    base=startswith(digits,"0x") ? 16 : startswith(digits,"0o") ? 8 : 10
    base==10 || (digits=digits[3:end])
    number=parse(BigInt,digits;base)*sign
    typemin(Int)<=number<=typemax(Int) ? Int(number) : number
end
function _parseconfig(path,text)
    extension = lowercase(splitext(path)[2])
    expression = (constructor,node) -> Dict("__juliaExpr"=>node.value)
    tags = Dict{String,Function}("!julia"=>expression,"tag:yaml.org,2002:julia"=>expression,
        "tag:yaml.org,2002:int"=>_yaml_integer,
        "tag:yaml.org,2002:map"=>(constructor,node)->YAML.construct_mapping(Dict{Any,Any},constructor,node;strict_unique_keys=true))
    parsed = extension == ".json" ? JSON3.read(text,Any) : extension == ".toml" ? get(TOML.parse(text),"entries",Any[]) :
        YAML.construct_document(YAML.SafeConstructor(tags),_yaml_document(text))
    parsed isa AbstractVector || throw(ArgumentError("config root must be a list"))
    _datatree(parsed)
end
function _configtext(path,data)
    extension = lowercase(splitext(path)[2])
    extension == ".json" && return JSON3.write(data)*"\n"
    extension == ".toml" && return sprint(output -> TOML.print(output,Dict("entries"=>data);sorted=true))
    YAML.write(data)
end
function _sourcelocations!(source,text,data)
    empty!(source.locations)
    empty!(source.nodes)
    lowercase(splitext(source.path)[2]) == ".toml" && return source
    syntax = _yaml_document(text)
    function locate(node)
        start,finish = node.start_mark,node.end_mark
        first = nextind(text,0,Int(start.index))
        last = max(first,prevind(text,nextind(text,0,Int(finish.index))))
        SourceLocation(source.path,Int(start.line),Int(start.column)+1,first,last)
    end
    function walk(node,path=(),anchor=node)
        source.nodes[path]=node
        selected=node isa YAML.ScalarNode ? node : anchor
        source.locations[path]=locate(selected)
        if node isa YAML.SequenceNode
            foreach(pair -> walk(last(pair),(path...,first(pair))),enumerate(node.value))
        elseif node isa YAML.MappingNode
            foreach(node.value) do pair
                key,value=pair
                walk(value,(path...,key.value),key)
            end
        end
    end
    walk(syntax)
    source
end
function sourcelocation(source::IncludeSource,path=())
    keys=Tuple(path)
    while !isempty(keys)
        haskey(source.locations,keys) && return source.locations[keys]
        keys=Base.front(keys)
    end
    SourceLocation(source.path,1,1,1,1)
end

function _entrypath(data,id,prefix=())
    for (index,options) in enumerate(data)
        get(options,"id",nothing)==id && return (prefix...,index)
        if get(options,"group",false) && get(options,"config",nothing) isa AbstractVector
            nested=_entrypath(options["config"],id,(prefix...,index,"config"))
            isnothing(nested) || return nested
        end
    end
    nothing
end
function _sourceroute(source,id,path)
    record=get(source.journal.records,id,nothing)
    if !isnothing(record)
        record.kind===:remove && return nothing
        isempty(path) || !haskey(record.changes,string(first(path))) || return nothing
    end
    overlay=applyoverlay(source.snapshot,source.patches)
    owner=isempty(path) ? _entryowner(overlay,id) : _keyowner(overlay,id,first(path))
    if first(owner)===:file
        prefix=_entrypath(source.snapshot,id)
        return isnothing(prefix) ? nothing : (entry=nothing,path=(prefix...,path...))
    end
    isnothing(source.parententry) && return nothing
    prefix=("config","patches",owner[2])
    if first(owner)===:embedded
        nested=_entrypath(source.patches[owner[2]][owner[3]],id)
        isnothing(nested) && return nothing
        prefix=(prefix...,owner[3],nested...)
    end
    (entry=source.parententry,path=(prefix...,path...))
end
function sourcelocation(source::IncludeSource,id::AbstractString,path=())
    route=_sourceroute(source,id,Tuple(path))
    isnothing(route) && return nothing
    isnothing(route.entry) ? sourcelocation(source,route.path) : sourcelocation(route.entry,route.path)
end
function sourcelocation(item::Entry,path=())
    source=item.owner.source
    isnothing(source) ? nothing : sourcelocation(source,item.spec.id,path)
end
function expressionlocation(source::IncludeSource,id::AbstractString,path,expression::AbstractString,offset::Integer=0)
    route=_sourceroute(source,id,Tuple(path))
    isnothing(route) && return nothing
    isnothing(route.entry) ? expressionlocation(source,route.path,expression,offset) : expressionlocation(route.entry,route.path,expression,offset)
end
function expressionlocation(item::Entry,path,expression::AbstractString,offset::Integer=0)
    source=item.owner.source
    isnothing(source) ? nothing : expressionlocation(source,item.spec.id,path,expression,offset)
end

"Map a zero-based decoded expression character offset through YAML/JSON quoting."
function expressionlocation(source::IncludeSource,path,expression::AbstractString,offset::Integer=0)
    keys=Tuple(path)
    node=get(source.nodes,keys,nothing)
    if node isa YAML.MappingNode
        pair=findfirst(pair -> first(pair).value=="__juliaExpr",node.value)
        isnothing(pair) || (node=last(node.value[pair]))
    end
    node isa YAML.ScalarNode && node.value==expression || return sourcelocation(source,keys)
    text=something(source.text,"")
    characters=collect(text)
    first,stop=Int(node.start_mark.index),Int(node.end_mark.index)-1
    style=node.style
    if style in ('|','>')
        newline=findnext(==('\n'),characters,first)
        isnothing(newline) && return sourcelocation(source,keys)
        first=newline+1
    elseif style in ('"','\'')
        opening=findnext(==(style),characters,first)
        isnothing(opening) && return sourcelocation(source,keys)
        first=opening+1;stop-=1
    end
    units=Int[]
    index=first
    escapes=Dict('0'=>'\0','a'=>'\a','b'=>'\b','t'=>'\t','n'=>'\n','v'=>'\v','f'=>'\f','r'=>'\r','e'=>'\e','N'=>'\u0085','_'=>'\u00a0','L'=>'\u2028','P'=>'\u2029')
    while index<=stop
        character=characters[index]
        if style=='"' && character=='\\' && index<stop
            following=characters[index+1]
            width=following=='x' ? 2 : following=='u' ? 4 : following=='U' ? 8 : 0
            decoded=width==0 ? get(escapes,following,following) : Char(parse(UInt32,String(characters[index+2:index+1+width]);base=16))
            isspace(decoded) || push!(units,index)
            index+=2+width
        elseif style=='\'' && character=='\'' && index<stop && characters[index+1]=='\''
            push!(units,index);index+=2
        else
            isspace(character) || push!(units,index)
            index+=1
        end
    end
    decoded=collect(expression)
    rank=count(!isspace,decoded[1:clamp(offset,0,length(decoded))])+1
    position=length(units)==count(!isspace,decoded) && rank<=length(units) ? units[rank] : Int(node.start_mark.index)
    line=count(==('\n'),characters[1:max(0,position-1)])+1
    preceding=findprev(==('\n'),characters,max(1,position-1))
    column=position-something(preceding,0)
    byte=nextind(text,0,position)
    SourceLocation(source.path,line,column,byte,byte)
end

function _deletejournal!(journal,id)
    delete!(journal.records,id)
    filter!(!=(id),journal.order)
end
function _reconcilejournal!(journal,base,fresh,patches=Any[])
    oldmap,newmap=_flatentries(base),_flatentries(fresh)
    overlay=applyoverlay(fresh,patches)
    for (id,record) in collect(journal)
        first(_entryowner(overlay,id))===:file || continue
        old=get(oldmap,id,nothing)
        new=get(newmap,id,nothing)
        if record.kind===:remove
            if isnothing(new) || isnothing(old) || !isequal(old.options,new.options)
                _deletejournal!(journal,id)
            end
            continue
        end
        if isnothing(new)
            isnothing(old) || _deletejournal!(journal,id)
            continue
        end
        changes=copy(record.changes)
        for key in keys(record.changes)
            first(_keyowner(overlay,id,key))===:file || continue
            before=isnothing(old) ? missing : get(old.options,key,missing)
            after=get(new.options,key,missing)
            isequal(before,after) || isequal(after,changes[key]) || delete!(changes,key)
        end
        parent=record.parent
        if !ismissing(parent) && !isnothing(old) && new.parent!=old.parent && new.parent!=parent
            parent=missing
        end
        transferred=!ismissing(parent) && parent!=new.parent
        if isempty(changes) && !transferred
            _deletejournal!(journal,id)
        else
            journal.records[id]=JournalRecord(:upsert;created=false,parent,position=record.position,changes)
        end
    end
    journal
end
function _applysource!(source)
    lock(source.mutex) do
        source.stopped && return source
        overlay=applyoverlay(source.snapshot,source.patches)
        source.patches=overlay.patches
        reconcile!(source.loader,_applyjournal(overlay.data,source.journal);origin=:source)
        source
    end
end
function _persistpatches!(source)
    item=source.parententry
    isnothing(item) && return
    configuration=merge(Dict{String,Any}(item.spec.config),Dict("patches"=>deepcopy(source.patches)))
    if isnothing(item.inner) || item.inner.uid===nothing
        legacy=_entrydict(item.spec)
        item.spec=_mergespec(item.spec,Dict("config"=>configuration))
        _syncgroup!(item.owner,item.parent)
        _recordchange!(item.owner,item;before=legacy,origin=:component)
    else
        update(item.inner,configuration)
    end
    nothing
end

function refresh!(source::IncludeSource)
    lock(source.mutex) do
        source.stopped && return source
        try
            if !isfile(source.path)
                if isnothing(source.text) && !isnothing(source.defaults)
                    initial=deepcopy(Any[source.defaults...])
                    _stableids!(initial,Any[])
                    atomicwrite(source.path,_configtext(source.path,initial))
                else
                    throw(SystemError("config file does not exist",2))
                end
            end
            text=read(source.path,String)
            data=try _parseconfig(source.path,text) catch error; throw(ConfigFileError(:parse,source.path,error,nothing)) end
            try _stableids!(data,source.snapshot;anonymous=source.anonymous) catch error; throw(ConfigFileError(:validate,source.path,error,nothing)) end
            _reconcilejournal!(source.journal,source.snapshot,data,source.patches)
            source.snapshot=data
            source.text=text
            source.invalid=false
            source.error=nothing
            _sourcelocations!(source,text,data)
            _applysource!(source)
            isempty(source.journal) || _queuewrite!(source)
        catch error
            source.invalid=true
            source.error=error
            push!(source.loader.errors,error)
        end
        source
    end
end
function _routejournal(source)
    result=routejournal(source.snapshot,source.patches,source.journal)
    (result.data,result.patches)
end

function flush!(source::IncludeSource)
    lock(source.mutex) do
        isempty(source.journal) && return source
        try
            isfile(source.path) || throw(SystemError("config file disappeared",2))
            actual=read(source.path,String)
            if source.invalid || actual != source.text
                refresh!(source)
                source.invalid && return source
            end
            data,patches=_routejournal(source)
            changedpatches=!isequal(source.patches,patches)
            text=isequal(data,source.snapshot) ? source.text : _configtext(source.path,data)
            text==source.text || atomicwrite(source.path,text;expected=source.text)
            source.snapshot=data
            source.text=text
            source.patches=patches
            source.journal=EntryJournal()
            source.error=nothing
            _sourcelocations!(source,text,data)
            _applysource!(source)
            changedpatches && _persistpatches!(source)
        catch error
            source.error=error
            push!(source.loader.errors,error)
        end
        source
    end
end
function stop!(source::IncludeSource)
    flush!(source)
    source.stopped=true
    foreach(id -> haskey(source.loader.store,id) && removeentry!(source.loader,id;origin=:source),copy(source.loader.roots))
    loaderwait(source.loader)
    isnothing(source.writer) || source.writer===current_task() || wait(source.writer)
    isnothing(source.watcher) || source.watcher === current_task() || wait(source.watcher)
    source
end

function moduleclosure(graph::ModuleGraph,roots;reverse=false,stop=Set{String}())
    edges=graph.edges
    if reverse
        edges=Dict{String,Set{String}}()
        for (parent,children) in graph.edges, child in children
            push!(get!(edges,child,Set{String}()),parent)
        end
    end
    result=Set{String}()
    pending=String.(collect(roots))
    while !isempty(pending)
        current=pop!(pending)
        current in result && continue
        current in stop && continue
        push!(result,current)
        append!(pending,get(edges,current,Set{String}()))
    end
    result
end
"Connected affected reload units; sharing an unchanged module does not merge units."
function reloadunits(oldgraph::ModuleGraph,newgraph::ModuleGraph,components,changed)
    roots=collect(components)
    changedset=Set(String.(collect(changed)))
    reaches=[union(intersect(moduleclosure(oldgraph,[root]),changedset),intersect(moduleclosure(newgraph,[root]),changedset)) for root in roots]
    remaining=Set(eachindex(roots))
    units=Vector{Vector{String}}()
    while !isempty(remaining)
        seed=first(remaining)
        delete!(remaining,seed)
        members=[seed]
        footprint=copy(reaches[seed])
        expanding=true
        while expanding
            expanding=false
            for candidate in collect(remaining)
                isempty(intersect(footprint,reaches[candidate])) && continue
                push!(members,candidate)
                union!(footprint,reaches[candidate])
                delete!(remaining,candidate)
                expanding=true
            end
        end
        push!(units,roots[members])
    end
    units
end
struct ReloadRequest
    operation::Any
    completion::Channel{Any}
end
const _reloadscope=Base.ScopedValues.ScopedValue{Any}(nothing)
mutable struct ReloadCoordinator
    loader::Any
    queue::Channel{ReloadRequest}
    worker::Task
    retry::Set{String}
    active::Bool
    stopped::Bool
    watchers::Vector{Any}
    watchtask::Any
    changed::Set{String}
    deadline::Float64
    guard::ReentrantLock
    lastresult::Any
end
function ReloadCoordinator(loader::Loader;watch=false,files=["**/*.jl","**/Project.toml","**/Manifest.toml"],debounce=0.1)
    queue=Channel{ReloadRequest}(32)
    coordinator=ReloadCoordinator(loader,queue,Task(() -> nothing),Set{String}(),false,false,
        Any[],nothing,Set{String}(),0.0,ReentrantLock(),nothing)
    coordinator.worker=runtask() do
        for request in queue
            result=try
                coordinator.active=true
                Base.ScopedValues.with(_reloadscope=>coordinator) do
                    values=_entry(request.operation)
                    values isa Task && (values=fetch(values))
                    roots=union(coordinator.retry,Set(abspath(joinpath(loader.basepath,path)) for path in values))
                    (ok=true,value=_reloadtransaction!(coordinator,roots))
                end
            catch error
                (ok=false,value=error)
            finally
                coordinator.active=false
            end
            put!(request.completion,result)
        end
    end
    effect(loader.ctx,() -> () -> stop!(coordinator);label="loader.reload")
    if watch
        filesystem=service(loader.ctx,"std:fs";strict=false,managed=false)
        isnothing(filesystem) && throw(ArgumentError("reload watching requires a filesystem service"))
        watchreload!(coordinator,filesystem;files,debounce)
    end
    coordinator
end

function _drainreloadwatch!(coordinator)
    while !coordinator.stopped
        remaining=lock(() -> coordinator.deadline-time(),coordinator.guard)
        if remaining>0
            sleep(min(remaining,0.05))
            continue
        end
        roots=lock(coordinator.guard) do
            result=sort!(collect(coordinator.changed))
            empty!(coordinator.changed)
            result
        end
        isempty(roots) && return
        try
            coordinator.lastresult=reload!(coordinator,roots)
        catch error
            push!(coordinator.loader.errors,error)
        end
        lock(() -> isempty(coordinator.changed),coordinator.guard) && return
    end
end
"Compose canonical changed roots, ordered filesystem filters and a trailing debounce."
function watchreload!(coordinator::ReloadCoordinator,filesystem::FileSystem;
                      root=coordinator.loader.basepath,files=["**/*.jl","**/Project.toml","**/Manifest.toml"],debounce=0.1)
    coordinator.stopped && throw(ArgumentError("reload coordinator is stopped"))
    watcher=fswatch(filesystem,root;filter=files)
    on(watcher,:change) do location
        path=_localpath(location)
        canonical=ispath(path) ? realpath(path) : abspath(path)
        lock(coordinator.guard) do
            coordinator.stopped && return
            push!(coordinator.changed,canonical)
            coordinator.deadline=time()+debounce
            if isnothing(coordinator.watchtask) || istaskdone(coordinator.watchtask)
                coordinator.watchtask=runtask(() -> _drainreloadwatch!(coordinator))
            end
        end
    end
    push!(coordinator.watchers,watcher)
    coordinator
end
function invalidate!(loader::Loader,paths)
    loader.graph.revision += 1
    roots=Set(abspath(joinpath(loader.basepath,path)) for path in paths)
    for (name,path) in collect(loader.graph.resolution)
        any(root -> path == root || startswith(path,root*string(Base.Filesystem.path_separator)) || basename(root) in ("Project.toml","Manifest.toml"),roots) || continue
        delete!(loader.cache,name)
        delete!(loader.graph.resolution,name)
    end
    loader
end
_underpath(path,root)=path==root || startswith(path,root*string(Base.Filesystem.path_separator))
function _reloadtransaction!(coordinator,roots)
    loader=coordinator.loader
    graph=loader.graph
    oldgraph=ModuleGraph(Dict(key=>copy(value) for (key,value) in graph.edges),copy(graph.hosts),copy(graph.native),
        copy(graph.generations),copy(graph.components),copy(graph.resolution),graph.revision)
    oldcache=copy(loader.cache)
    canonical=Set(ispath(root) ? realpath(root) : abspath(root) for root in roots)
    known=union(Set(keys(graph.edges)),Set(keys(graph.components)))
    changed=Set(path for path in known if any(root -> _underpath(path,root),canonical))
    union!(changed,canonical)
    requests=Dict{String,String}()
    for (name,previous) in oldgraph.resolution
        requests[previous]=name
        written=startswith(name,"file://") ? _localpath(Location(name)) : abspath(joinpath(loader.basepath,name))
        any(root -> _underpath(written,root) || basename(root) in ("Project.toml","Manifest.toml"),roots) || continue
        push!(changed,previous)
    end
    affected=moduleclosure(graph,changed;reverse=true)
    components=sort!(collect(intersect(Set(keys(graph.components)),affected)))
    skipped=Any[]
    hostaffected=intersect(affected,graph.hosts)
    isempty(hostaffected) || push!(skipped,(urls=sort!(collect(hostaffected)),reason="host-module"))
    nativeaffected=intersect(changed,graph.native)
    isempty(nativeaffected) || push!(skipped,(urls=sort!(collect(nativeaffected)),reason="native-addon"))
    components=filter(root -> isempty(intersect(moduleclosure(graph,[root]),union(hostaffected,nativeaffected))),components)
    invalidate!(loader,canonical)
    attempts=Dict{String,Any}()
    for root in components
        try
            request=get(requests,root,root)
            attempts[root]=(component=_importcomponent(loader,request;fresh=true),error=nothing)
        catch error
            attempts[root]=(component=nothing,error=error)
        end
    end
    newlyloaded=setdiff(Set(keys(graph.edges)),Set(keys(oldgraph.edges)))
    units=reloadunits(oldgraph,graph,components,union(affected,newlyloaded))
    aborted=Any[]
    settled=Any[]
    pending=Task[]
    empty!(coordinator.retry)
    for unit in units
        failure=findfirst(root -> !isnothing(attempts[root].error),unit)
        if !isnothing(failure)
            error=attempts[unit[failure]].error
            push!(aborted,(urls=unit,error=error))
            union!(coordinator.retry,canonical)
            for root in unit
                freshclosure=setdiff(moduleclosure(graph,[root]),Set(keys(oldgraph.edges)))
                foreach(path -> delete!(graph.edges,path),freshclosure)
                haskey(oldgraph.generations,root) && (graph.generations[root]=oldgraph.generations[root])
                haskey(oldgraph.components,root) && (graph.components[root]=oldgraph.components[root])
                graph.edges[root]=get(oldgraph.edges,root,Set{String}())
                for path in moduleclosure(oldgraph,[root])
                    haskey(oldgraph.edges,path) && (graph.edges[path]=copy(oldgraph.edges[path]))
                end
                for (name,path) in oldgraph.resolution
                    path==root || continue
                    haskey(oldcache,name) && (loader.cache[name]=oldcache[name])
                    graph.resolution[name]=path
                end
            end
            continue
        end
        for root in unit
            previous=oldgraph.components[root]
            following=attempts[root].component
            fibers=replace!(loader.ctx,previous,following)
            request=get(requests,root,root)
            replacement=get(graph.resolution,request,root)
            for (name,path) in oldgraph.resolution
                if path==root
                    loader.cache[name]=following
                    graph.resolution[name]=replacement
                end
            end
            if replacement!=root
                delete!(graph.generations,root)
                delete!(graph.components,root)
                delete!(graph.edges,root)
            end
            append!(settled,fibers)
            push!(pending,runtask(() -> foreach(fiber -> try wait(fiber) catch end,fibers)))
        end
    end
    foreach(wait,pending)
    (settled=filter(fiber -> fiber.uid !== nothing,settled),aborted=aborted,skipped=skipped)
end
function reload!(coordinator::ReloadCoordinator,operation::Function)
    _reloadscope[] === coordinator && coordinator.active && throw(ArgumentError("nested active reload transaction"))
    coordinator.stopped && throw(ArgumentError("reload coordinator is stopped"))
    completion=Channel{Any}(1)
    put!(coordinator.queue,ReloadRequest(operation,completion))
    result=take!(completion)
    result.ok ? result.value : throw(result.value)
end
reload!(coordinator::ReloadCoordinator,paths) = reload!(coordinator,() -> paths)
function stop!(coordinator::ReloadCoordinator)
    coordinator.stopped && return nothing
    coordinator.stopped=true
    foreach(watcher -> _awaitresult(dispose(watcher)),coordinator.watchers)
    empty!(coordinator.watchers)
    isnothing(coordinator.watchtask) || coordinator.watchtask===current_task() || wait(coordinator.watchtask)
    close(coordinator.queue)
    coordinator.worker===current_task() || wait(coordinator.worker)
    nothing
end
