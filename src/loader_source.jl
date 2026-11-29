export SourceLocation, ConfigFileError, IncludeSource, refresh!, flush!, stop!
public parseconfiguration

struct SourceLocation
    filename::String
    line::Int
    column::Int
    first::Int
    last::Int
end
struct ConfigFileError{E,L} <: Exception
    stage::Symbol
    filename::String
    cause::E
    location::L
end
Base.showerror(io::IO, error::ConfigFileError) = begin
    print(io, "failed to ", error.stage, " config file ", error.filename, ": ")
    showerror(io, error.cause isa Exception ? error.cause : ErrorException(string(error.cause)))
    isnothing(error.location) || print(io, " (", error.location.line, ':', error.location.column, ')')
end

abstract type SourceStatus end
struct SourceReady <: SourceStatus end
struct SourceReadFailure{E} <: SourceStatus
    error::E
end
struct SourceWriteFailure{E} <: SourceStatus
    error::E
end
sourceerror(::SourceReady) = nothing
sourceerror(status::Union{SourceReadFailure,SourceWriteFailure}) = status.error
isrejected(::SourceStatus) = false
isrejected(::SourceReadFailure) = true
checksource(::SourceReady) = nothing
checksource(status::Union{SourceReadFailure,SourceWriteFailure}) = throw(status.error)

mutable struct IncludeSource{L,D,O}
    loader::L
    path::String
    defaults::D
    patches::Vector{Any}
    snapshot::Vector{Any}
    text::Union{Nothing,String}
    journal::EntryJournal
    status::SourceStatus
    stopped::Bool
    mutex::ReentrantLock
    watcher::Union{Nothing,Task}
    locations::Dict{Tuple,SourceLocation}
    nodes::Dict{Tuple,Any}
    anonymous::Dict{String,Any}
    writer::Union{Nothing,Task}
    origin::O
end
Base.getproperty(source::IncludeSource, key::Symbol) = sourceproperty(source, Val(key))
Base.propertynames(source::IncludeSource, private=false) = (fieldnames(typeof(source))..., :error, :invalid)
sourceproperty(source, ::Val{key}) where key = getfield(source, key)
sourceproperty(source, ::Val{:error}) = sourceerror(source.status)
sourceproperty(source, ::Val{:invalid}) = isrejected(source.status)

function watchsource!(source)
    while !source.stopped
        event = FileWatching.watch_file(source.path, 0.1)
        event.timedout || source.stopped || refresh!(source)
    end
end
function IncludeSource(loader::Loader, path::AbstractString; defaults=nothing, patches=(), watch=false, origin=nothing)
    absolute = only(modulepaths(loader, (path,)))
    source = IncludeSource(loader, absolute, defaults, deepcopy(Any[patches...]), Any[], nothing, EntryJournal(),
        SourceReady(), false, ReentrantLock(), nothing, Dict{Tuple,SourceLocation}(), Dict{Tuple,Any}(), Dict{String,Any}(), nothing, origin)
    attachsource!(loader, source, absolute, change -> _includecommit!(source, change))
    watch && (source.watcher = runtask(() -> watchsource!(source)))
    effect(contextof(loader), () -> () -> stop!(source); label="loader.include")
    source
end
function includesource(loader::Loader, configuration, origin::SourceOrigin)
    source = IncludeSource(loader, configuration["path"]; defaults=get(configuration, "initial", nothing),
        patches=get(Vector{Any}, configuration, "patches"), watch=get(configuration, "watch", false), origin)
    refresh!(source; strict=true)
end
function drainwrites!(source)
    yield()
    pending = !source.stopped
    while pending
        previous = source.journal
        flush!(source)
        pending = !source.stopped && !isempty(source.journal) && source.journal !== previous
        pending && yield()
    end
end
function _queuewrite!(source::IncludeSource)
    available = isnothing(source.writer) || istaskdone(source.writer)
    !source.stopped && available && (source.writer = runtask(() -> drainwrites!(source)))
    nothing
end
function journalchange(change)
    if isnothing(change.after)
        JournalRecord(:remove)
    else
        before = something(change.before, Dict{String,Any}())
        names = setdiff(keys(before) ∪ keys(change.after), ("id",))
        changes = Dict{String,Any}(key => get(change.after, key, missing) for key in names
            if !isequal(get(before, key, missing), get(change.after, key, missing)))
        parent = isnothing(change.before) || !ismissing(change.from) ? change.parent : missing
        JournalRecord(:upsert, isnothing(change.before), parent, change.position, changes)
    end
end
function _includecommit!(source::IncludeSource, change)
    if change.origin !== :source
        push!(source.journal, change.id => journalchange(change))
        _queuewrite!(source)
    end
end

struct AnonymousEntries
    used::Set{String}
    reserved::Set{String}
    candidates::Dict{String,Any}
    following::Dict{String,Any}
    counter::Base.RefValue{Int}
end
function anonymousentry!(state::AnonymousEntries, options, parent)
    raw = deepcopy(options)
    candidate = findfirst(info -> info.parent == parent && info.id ∉ state.used && isequal(info.options, raw), state.candidates)
    allocation = isnothing(candidate) ? freshentryid(state.counter[], state.reserved, "anonymous-") : (id=candidate, counter=state.counter[])
    id, state.counter[] = allocation.id, allocation.counter
    delete!(state.candidates, id)
    state.following[id] = (; id, parent, options=raw)
    options["id"] = id
    push!(state.used, id)
    push!(state.reserved, id)
end
function assignentryids!(data, state, parent=nothing)
    for options in data
        options isa AbstractDict || throw(ArgumentError("entry must be a mapping"))
        (!haskey(options, "id") || isempty(string(options["id"]))) && anonymousentry!(state, options, parent)
        EntrySpec(options)
        assignentryids!(configurationchildren(options), state, options["id"])
    end
end
function _stableids!(data, previous, counter=Ref(0); anonymous=Dict{String,Any}(), reserved=Set{String}())
    used = reserved ∪ entryids(data)
    state = AnonymousEntries(used, used ∪ entryids(previous), copy(anonymous), Dict{String,Any}(), counter)
    assignentryids!(data, state)
    empty!(anonymous)
    merge!(anonymous, state.following)
    data
end

_datatree(value) = value
_datatree(value::AbstractDict) = Dict{String,Any}(string(key)=>_datatree(item) for (key,item) in value)
_datatree(value::AbstractVector) = Any[_datatree(item) for item in value]
function _yaml_document(text)
    resolver=YAML.Resolver()
    filter!(pair -> !(first(pair) in ("tag:yaml.org,2002:timestamp","tag:yaml.org,2002:merge","tag:yaml.org,2002:value","tag:yaml.org,2002:yaml")),resolver.implicit_resolvers)
    for index in eachindex(resolver.implicit_resolvers)
        if first(resolver.implicit_resolvers[index]) == "tag:yaml.org,2002:int"
            resolver.implicit_resolvers[index] = ("tag:yaml.org,2002:int", r"^[-+]?(?:0o[0-7]+|0x[0-9a-fA-F]+|[0-9]+)$")
        end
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
function configformat(path)
    extension = lowercase(splitext(path)[2])
    extension == ".json" ? :json : extension == ".toml" ? :toml : :yaml
end
configdata(text, ::Val{:json}) = JSON3.read(text, Any)
configdata(text, ::Val{:toml}) = get(Vector{Any}, TOML.parse(text), "entries")
function configdata(text, ::Val{:yaml})
    expression = (constructor, node) -> Dict("__juliaExpr" => node.value)
    mapping = (constructor, node) -> YAML.construct_mapping(Dict{Any,Any}, constructor, node; strict_unique_keys=true)
    tags = Dict{String,Function}("!julia" => expression, "tag:yaml.org,2002:julia" => expression,
        "tag:yaml.org,2002:int" => _yaml_integer, "tag:yaml.org,2002:map" => mapping)
    YAML.construct_document(YAML.SafeConstructor(tags), _yaml_document(text))
end
function parseconfiguration(path, text)
    parsed = configdata(text, Val(configformat(path)))
    parsed isa AbstractVector || throw(ArgumentError("config root must be a list"))
    _datatree(parsed)
end
configencoding(data, ::Val{:json}) = JSON3.write(data) * "\n"
configencoding(data, ::Val{:toml}) = sprint(output -> TOML.print(output, Dict("entries" => data); sorted=true))
configencoding(data, ::Val{:yaml}) = YAML.write(data)
_configtext(path, data) = configencoding(data, Val(configformat(path)))

function nodelocation(source, text, node)
    start, finish = node.start_mark, node.end_mark
    first = nextind(text, 0, Int(start.index))
    last = max(first, prevind(text, nextind(text, 0, Int(finish.index))))
    SourceLocation(source.path, Int(start.line), Int(start.column) + 1, first, last)
end
function locatenode!(source::IncludeSource, text, node, path=(), anchor=node)
    source.nodes[path] = node
    source.locations[path] = nodelocation(source, text, node isa YAML.ScalarNode ? node : anchor)
    locatenodechildren!(source, text, node, path)
end
locatenodechildren!(source, text, node::YAML.ScalarNode, path) = nothing
function locatenodechildren!(source, text, node::YAML.SequenceNode, path)
    foreach(pair -> locatenode!(source, text, last(pair), (path..., first(pair))), enumerate(node.value))
end
function locatenodechildren!(source, text, node::YAML.MappingNode, path)
    foreach(pair -> locatenode!(source, text, last(pair), (path..., first(pair).value), first(pair)), node.value)
end

function _sourcelocations!(source::IncludeSource, text, data)
    empty!(source.locations)
    empty!(source.nodes)
    configformat(source.path) === :toml || locatenode!(source, text, _yaml_document(text))
    source
end
function sourcelocation(source::IncludeSource, path=())
    keys = Tuple(path)
    while !isempty(keys) && !haskey(source.locations, keys)
        keys = Base.front(keys)
    end
    isempty(keys) ? SourceLocation(source.path, 1, 1, 1, 1) : source.locations[keys]
end
function sourceroute(source, id, path, owner)
    if first(owner) === :file
        prefix = configurationpath(source.snapshot, id)
        isnothing(prefix) ? nothing : (origin=nothing, path=(prefix..., path...))
    elseif isnothing(source.origin)
        nothing
    else
        prefix = ("config", "patches", owner[2])
        nested = first(owner) === :embedded ? configurationpath(source.patches[owner[2]][owner[3]], id) : ()
        prefix = first(owner) === :embedded && !isnothing(nested) ? (prefix..., owner[3], nested...) : prefix
        isnothing(nested) ? nothing : (origin=source.origin, path=(prefix..., path...))
    end
end
function _sourceroute(source, id, path)
    record = get(source.journal, id, nothing)
    modified = !isnothing(record) && (record.kind === :remove || !isempty(path) && haskey(record.changes, string(first(path))))
    if modified
        nothing
    else
        overlay = applyoverlay(source.snapshot, source.patches)
        owner = provenance(overlay, id, path)
        sourceroute(source, id, path, owner)
    end
end
function sourcelocation(source::IncludeSource, id::AbstractString, path=())
    route = _sourceroute(source, id, Tuple(path))
    isnothing(route) ? nothing : isnothing(route.origin) ? sourcelocation(source, route.path) : invokecallback(route.origin.location, route.path)
end
function expressionlocation(source::IncludeSource, id::AbstractString, path, expression::AbstractString, offset::Integer=0)
    route = _sourceroute(source, id, Tuple(path))
    isnothing(route) ? nothing : isnothing(route.origin) ? expressionlocation(source, route.path, expression, offset) : invokecallback(route.origin.expression, route.path, expression, offset)
end
const yamlescapes = Dict('0'=>'\0', 'a'=>'\a', 'b'=>'\b', 't'=>'\t', 'n'=>'\n', 'v'=>'\v', 'f'=>'\f', 'r'=>'\r', 'e'=>'\e',
    'N'=>'\u0085', '_'=>'\u00a0', 'L'=>'\u2028', 'P'=>'\u2029')
expressionscalar(node) = node
function expressionscalar(node::YAML.MappingNode)
    pair = findfirst(pair -> first(pair).value == "__juliaExpr", node.value)
    isnothing(pair) ? node : last(node.value[pair])
end
function scalarbounds(characters, node)
    first, stop = Int(node.start_mark.index), Int(node.end_mark.index) - 1
    style = node.style
    opening = style in ('|', '>') ? findnext(==('\n'), characters, first) : style in ('"', '\'') ? findnext(==(style), characters, first) : first - 1
    start = isnothing(opening) ? nothing : opening + 1
    (; start, stop=style in ('"', '\'') ? stop - 1 : stop)
end
function quotedcharacter(characters, index, stop, style)
    character = characters[index]
    if style == '"' && character == '\\' && index < stop
        following = characters[index + 1]
        width = following == 'x' ? 2 : following == 'u' ? 4 : following == 'U' ? 8 : 0
        decoded = width == 0 ? get(yamlescapes, following, following) : Char(parse(UInt32, String(characters[index+2:index+1+width]); base=16))
        (; character=decoded, following=index + 2 + width)
    else
        doubled = style == '\'' && character == '\'' && index < stop && characters[index + 1] == '\''
        (; character, following=index + (doubled ? 2 : 1))
    end
end
function scalarunits(characters, bounds, style)
    units = Int[]
    index = bounds.start
    while index <= bounds.stop
        decoded = quotedcharacter(characters, index, bounds.stop, style)
        isspace(decoded.character) || push!(units, index)
        index = decoded.following
    end
    units
end
function characterlocation(source, text, characters, position)
    line = count(==('\n'), @view(characters[1:max(0, position - 1)])) + 1
    preceding = findprev(==('\n'), characters, max(1, position - 1))
    byte = nextind(text, 0, position)
    SourceLocation(source.path, line, position - something(preceding, 0), byte, byte)
end
function scalarexpressionlocation(source, path, expression, offset, node)
    text = something(source.text, "")
    characters = collect(text)
    bounds = scalarbounds(characters, node)
    if isnothing(bounds.start)
        sourcelocation(source, path)
    else
        units = scalarunits(characters, bounds, node.style)
        decoded = collect(expression)
        rank = count(!isspace, @view(decoded[1:clamp(offset, 0, length(decoded))])) + 1
        position = length(units) == count(!isspace, decoded) && rank <= length(units) ? units[rank] : Int(node.start_mark.index)
        characterlocation(source, text, characters, position)
    end
end
function expressionlocation(source::IncludeSource, path, expression::AbstractString, offset::Integer=0)
    keys = Tuple(path)
    node = expressionscalar(get(source.nodes, keys, nothing))
    node isa YAML.ScalarNode && node.value == expression ? scalarexpressionlocation(source, keys, expression, offset, node) : sourcelocation(source, keys)
end

function _applysource!(source::IncludeSource)
    lock(source.mutex) do
        if !source.stopped
            overlay = applyoverlay(source.snapshot, source.patches)
            source.patches = overlay.patches
            reconcile!(source.loader, applyjournal(overlay.data, source.journal); origin=:source)
        end
        source
    end
end
function patchsource!(source::IncludeSource, patches)
    lock(source.mutex) do
        source.patches = deepcopy(Any[patches...])
        _applysource!(source)
    end
    source
end
function _persistpatches!(source)
    isnothing(source.origin) || invokecallback(source.origin.publish, deepcopy(source.patches))
    nothing
end
function configboundary(operation, stage, path)
    try
        operation()
    catch error
        throw(ConfigFileError(stage, path, error, nothing))
    end
end
sourcefailure(status, error, constructor) = constructor(error)
sourcefailure(::SourceReadFailure, error, ::Type{SourceWriteFailure}) = SourceReadFailure(error)
function sourceboundary!(operation, source::IncludeSource, constructor=SourceWriteFailure)
    try
        operation()
    catch error
        source.status = sourcefailure(source.status, error, constructor)
        reporterror!(source.loader, error)
    end
    source
end
function readsource!(source)
    if isnothing(source.text) && !isnothing(source.defaults) && !isfile(source.path)
        initial = deepcopy(Any[source.defaults...])
        _stableids!(initial, ())
        atomicwrite(source.path, _configtext(source.path, initial))
    end
    text = read(source.path, String)
    data = configboundary(() -> parseconfiguration(source.path, text), :parse, source.path)
    configboundary(() -> _stableids!(data, source.snapshot; anonymous=source.anonymous), :validate, source.path)
    (; text, data)
end
function acceptsource!(source::IncludeSource, document)
    rebasejournal!(source.journal, source.snapshot, document.data; patches=source.patches)
    source.snapshot, source.text = document.data, document.text
    source.status = SourceReady()
    _sourcelocations!(source, document.text, document.data)
    _applysource!(source)
    isempty(source.journal) || _queuewrite!(source)
end
function refresh!(source::IncludeSource; strict=false)
    lock(source.mutex) do
        source.stopped || sourceboundary!(() -> acceptsource!(source, readsource!(source)), source, SourceReadFailure)
        strict && checksource(source.status)
        source
    end
end
function sourcepublication(source)
    routed = routejournal(source.snapshot, source.patches, source.journal)
    text = isequal(routed.data, source.snapshot) ? source.text : _configtext(source.path, routed.data)
    (; data=routed.data, patches=routed.patches, text, changedpatches=!isequal(source.patches, routed.patches))
end
function publishsource!(source::IncludeSource)
    publication = sourcepublication(source)
    publication.text == source.text || atomicwrite(source.path, publication.text; expected=source.text)
    source.snapshot, source.text, source.patches = publication.data, publication.text, publication.patches
    source.journal, source.status = EntryJournal(), SourceReady()
    _sourcelocations!(source, source.text, source.snapshot)
    _applysource!(source)
    publication.changedpatches && _persistpatches!(source)
end
publishsource!(source, ::SourceReadFailure) = source
publishsource!(source, ::Union{SourceReady,SourceWriteFailure}) = publishsource!(source)
refreshsource!(source, ::SourceReadFailure, actual) = refresh!(source)
refreshsource!(source, ::Union{SourceReady,SourceWriteFailure}, actual) = actual == source.text || refresh!(source)
function mergesource!(source)
    actual = read(source.path, String)
    refreshsource!(source, source.status, actual)
    publishsource!(source, source.status)
end
function flush!(source::IncludeSource)
    lock(source.mutex) do
        isempty(source.journal) || sourceboundary!(() -> mergesource!(source), source)
        source
    end
end
function Base.close(source::IncludeSource)
    flush!(source)
    source.stopped = true
    reconcile!(source.loader, Any[]; origin=:source)
    loaderwait(source.loader)
    foreach(task -> isnothing(task) || task === current_task() || wait(task), (source.writer, source.watcher))
    source
end

stop!(source::IncludeSource) = close(source)

function Base.wait(source::IncludeSource)
    checksource(source.status)
    loaderwait(source.loader)
    source
end
