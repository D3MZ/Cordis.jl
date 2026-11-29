export applyoverlay, routejournal, reducejournal, JournalRecord, EntryJournal
public entryids, configurationchildren, configurationpath, applyjournal, provenance, freshentryid, rebasejournal!

struct JournalRecord{P}
    kind::Symbol
    created::Bool
    parent::P
    position::Int
    changes::Dict{String,Any}
end
JournalRecord(kind::Symbol; created=false, parent=missing, position=typemax(Int), changes=()) =
    JournalRecord(kind, created, parent, position,
        mapfoldl(pair -> string(first(pair)) => last(pair), push!, pairs(changes); init=Dict{String,Any}()))
struct EntryJournal
    order::Vector{String}
    records::Dict{String,JournalRecord}
end
EntryJournal() = EntryJournal(String[], Dict{String,JournalRecord}())
Base.length(journal::EntryJournal) = length(journal.records)
Base.isempty(journal::EntryJournal) = isempty(journal.records)
Base.iterate(journal::EntryJournal, state=1) = state > length(journal.order) ? nothing : (journal.order[state] => journal.records[journal.order[state]], state + 1)
journalcomposition(::Nothing, newer) = newer
function journalcomposition(older::JournalRecord, newer)
    if newer.kind === :remove
        ifelse(older.created, nothing, newer)
    else
        JournalRecord(:upsert, (older.kind !== :remove) & older.created, coalesce(newer.parent, older.parent),
            ifelse(ismissing(newer.parent), older.position, newer.position), merge(older.changes, newer.changes))
    end
end
function Base.push!(journal::EntryJournal, change::Pair)
    id, newer = string(first(change)), last(change)
    record = journalcomposition(get(journal.records, id, nothing), newer)
    if isnothing(record)
        delete!(journal.records, id)
        filter!(!=(id), journal.order)
    else
        haskey(journal.records, id) || push!(journal.order, id)
        journal.records[id] = record
    end
    journal
end
reducejournal(records) = foldl(push!, records; init=EntryJournal())

configurationchildren(options) = get(options, "group", false) && get(options, "config", nothing) isa AbstractVector ? options["config"] : ()
function configurationindex(data, result=Dict{String,Any}())
    for options in data
        id = get(options, "id", nothing)
        isnothing(id) || (result[String(id)] = options)
        configurationindex(configurationchildren(options), result)
    end
    result
end
function _flatentries(data, parent=nothing, result=Dict{String,Any}())
    for (position, options) in enumerate(data)
        id = get(options, "id", nothing)
        isnothing(id) || (result[String(id)] = (; parent, position, options, list=data))
        _flatentries(configurationchildren(options), id, result)
    end
    result
end
function configurationentry(data, id, parent=nothing)
    found = nothing
    for (position, options) in enumerate(data)
        name = get(options, "id", nothing)
        found = !isnothing(name) && String(name) == id ? (; parent, position, options, list=data) : found
        nested = configurationentry(configurationchildren(options), id, name)
        found = ifelse(isnothing(nested), found, nested)
    end
    found
end
function _detach!(data, id)
    found = configurationentry(data, id)
    if isnothing(found)
        nothing
    else
        deleteat!(found.list, found.position)
        found.options
    end
end
function placementlist(data, parent)
    if isnothing(parent)
        data
    else
        found = configurationentry(data, parent)
        isnothing(found) || !get(found.options, "group", false) ? nothing : get!(Vector{Any}, found.options, "config")
    end
end
function _place!(data, options, parent, position)
    list = placementlist(data, parent)
    isnothing(list) || insert!(list, clamp(position, 1, length(list) + 1), options)
    !isnothing(list)
end
function _applychanges!(options, changes)
    for (key, value) in changes
        ismissing(value) ? delete!(options, key) : (options[key] = deepcopy(value))
    end
    options
end
function applyrecord!(data, id, record, ::Val{:upsert})
    found = configurationentry(data, id)
    if isnothing(found)
        options = _applychanges!(Dict{String,Any}("id" => id), record.changes)
        _place!(data, options, ismissing(record.parent) ? nothing : record.parent, record.position)
    else
        _applychanges!(found.options, record.changes)
        if !ismissing(record.parent) && found.parent != record.parent
            _detach!(data, id)
            _place!(data, found.options, record.parent, record.position) || _place!(data, found.options, found.parent, found.position)
        end
    end
end
applyrecord!(data, id, record, ::Val{:remove}) = _detach!(data, id)
function applyjournal(data, journal)
    result = deepcopy(data)
    foreach(pair -> applyrecord!(result, first(pair), last(pair), Val(last(pair).kind)), journal)
    result
end

const _fileowner = (:file, 0, "")
_entryowner(overlay, id) = get(overlay.owners, id, _fileowner)
_keyowner(overlay, id, key) = get(overlay.keyowners, (id, String(key)), _entryowner(overlay, id))
function freshentryid(counter::Integer, used, prefix)
    following = counter + 1
    id = prefix * string(following; base=16)
    while id in used
        following += 1
        id = prefix * string(following; base=16)
    end
    (; id, counter=following)
end
function _ensureids!(data, used, counter=Ref(0))
    for options in data
        if !haskey(options, "id") || isempty(string(options["id"]))
            allocation = freshentryid(counter[], used, "patch-")
            options["id"], counter[] = allocation.id, allocation.counter
        end
        push!(used, String(options["id"]))
        _ensureids!(configurationchildren(options), used, counter)
    end
    data
end

struct OverlayState{D}
    data::D
    patches::Vector{Any}
    owners::Dict{String,Tuple{Symbol,Int,String}}
    keyowners::Dict{Tuple{String,String},Tuple{Symbol,Int,String}}
    index::Dict{String,Any}
    diagnostics::Vector{String}
    used::Set{String}
    counter::Base.RefValue{Int}
end
function mountoverlay!(state, list, owner)
    index = configurationindex(list)
    ids = keys(index)
    filter!(pair -> first(first(pair)) ∉ ids, state.keyowners)
    for (id, options) in index
        state.index[id], state.owners[id] = options, owner
    end
end
function unmountoverlay!(state, list)
    ids = entryids(list)
    foreach(id -> (delete!(state.index, id); delete!(state.owners, id)), ids)
    filter!(pair -> first(first(pair)) ∉ ids, state.keyowners)
end
function patchaction(patch, target)
    if haskey(patch, "insert")
        isnothing(get(patch, "id", nothing)) || !isnothing(target) && get(target, "group", false) ? :insert : :invalidgroup
    elseif isnothing(target)
        :absent
    elseif haskey(patch, "name") && patch["name"] != get(target, "name", nothing)
        :mismatch
    else
        :update
    end
end
applypatch!(state, patch, target, position, ::Val{:invalidgroup}) = push!(state.diagnostics, "insert target is not a group")
applypatch!(state, patch, target, position, ::Val{:absent}) = push!(state.diagnostics, "patch target is absent")
applypatch!(state, patch, target, position, ::Val{:mismatch}) = push!(state.diagnostics, "patch name mismatch")
function applypatch!(state, patch, target, position, ::Val{:insert})
    _ensureids!(patch["insert"], state.used, state.counter)
    inserted = deepcopy(patch["insert"])
    list = isnothing(target) ? state.data : get!(Vector{Any}, target, "config")
    list isa AbstractVector || (target["config"] = list = Any[])
    append!(list, inserted)
    mountoverlay!(state, inserted, (:embedded, position, "insert"))
end
function applypatch!(state, patch, target, position, ::Val{:update})
    id = patch["id"]
    replacing = haskey(patch, "config") && get(target, "group", false)
    replacing && unmountoverlay!(state, configurationchildren(target))
    replacing && patch["config"] isa AbstractVector && _ensureids!(patch["config"], state.used, state.counter)
    for (key, value) in patch
        if key ∉ ("id", "name", "insert")
            target[key] = deepcopy(value)
            state.keyowners[(id, key)] = (:patch, position, key)
        end
    end
    replacing && mountoverlay!(state, configurationchildren(target), (:embedded, position, "config"))
end
function applyoverlay!(data, patches)
    index = configurationindex(data)
    state = OverlayState(data, patches, Dict(id => _fileowner for id in keys(index)),
        Dict{Tuple{String,String},Tuple{Symbol,Int,String}}(), index, String[], Set(keys(index)), Ref(0))
    for (position, patch) in enumerate(patches)
        target = get(state.index, get(patch, "id", nothing), nothing)
        applypatch!(state, patch, target, position, Val(patchaction(patch, target)))
    end
    (; data=state.data, patches=state.patches, owners=state.owners, keyowners=state.keyowners, diagnostics=state.diagnostics)
end
applyoverlay(data, patches=()) = applyoverlay!(deepcopy(data), deepcopy(Any[patches...]))

mutable struct JournalRouting{D,O}
    data::D
    patches::Vector{Any}
    overlay::O
    diagnostics::Vector{String}
end
function journalcontainer(routing, owner)
    if first(owner) === :file
        (list=routing.data, parent=nothing)
    else
        patch = routing.patches[owner[2]]
        (list=patch[owner[3]], parent=get(patch, "id", nothing))
    end
end
function journalchildren(routing, parent)
    owner = _keyowner(routing.overlay, parent, "config")
    if first(owner) === :file
        nothing
    elseif first(owner) === :patch
        value = get(routing.patches[owner[2]], "config", nothing)
        value isa AbstractVector ? value : nothing
    else
        found = configurationentry(journalcontainer(routing, owner).list, parent)
        isnothing(found) ? nothing : get!(Vector{Any}, found.options, "config")
    end
end
function placejournal!(routing, options, parent, position)
    list = isnothing(parent) ? nothing : journalchildren(routing, parent)
    if !isnothing(list)
        insert!(list, clamp(position, 1, length(list) + 1), options)
    elseif !_place!(routing.data, options, parent, position)
        push!(routing.diagnostics, "cannot place $(options["id"]): group is absent")
    end
end
function routeaction(record, current, storage)
    parent = isnothing(current) ? nothing : (isnothing(current.parent) ? storage.parent : current.parent)
    record.kind === :remove ? :remove : isnothing(current) ? :create :
        !ismissing(record.parent) && parent != record.parent ? :move : :change
end
function routerecord!(routing, id, record, current, storage, ::Val{:remove})
    isnothing(current) || deleteat!(current.list, current.position)
end
function routerecord!(routing, id, record, current, storage, ::Val{:create})
    options = _applychanges!(Dict{String,Any}("id" => id), record.changes)
    placejournal!(routing, options, ismissing(record.parent) ? nothing : record.parent, record.position)
end
function routerecord!(routing, id, record, current, storage, ::Val{:move})
    deleteat!(current.list, current.position)
    _applychanges!(current.options, record.changes)
    placejournal!(routing, current.options, record.parent, record.position)
end
function routerecord!(routing, id, record, current, storage, ::Val{:change})
    for (key, value) in record.changes
        owner = _keyowner(routing.overlay, id, key)
        destination = first(owner) === :patch ? routing.patches[owner[2]] : current.options
        ismissing(value) ? delete!(destination, key) : (destination[key] = deepcopy(value))
    end
end
function routejournal(data, patches, journal)
    data = deepcopy(data)
    overlay = applyoverlay(data, patches)
    routing = JournalRouting(data, overlay.patches, overlay, copy(overlay.diagnostics))
    for (id, record) in journal
        storage = journalcontainer(routing, _entryowner(routing.overlay, id))
        current = configurationentry(storage.list, id)
        action = routeaction(record, current, storage)
        routerecord!(routing, id, record, current, storage, Val(action))
        if action !== :change
            routing.overlay = applyoverlay!(deepcopy(routing.data), routing.patches)
        end
    end
    (; data=routing.data, patches=routing.patches, diagnostics=routing.diagnostics)
end

Base.get(journal::EntryJournal, id, default) = get(journal.records, string(id), default)
function entryids(data, result=Set{String}())
    for options in data
        id = get(options, "id", nothing)
        isnothing(id) || push!(result, String(id))
        entryids(configurationchildren(options), result)
    end
    result
end
provenance(overlay, id, path=()) = isempty(path) ? _entryowner(overlay, id) : _keyowner(overlay, id, first(path))

function configurationpath(data, id, prefix=())
    found = nothing
    for (index, options) in enumerate(data)
        if isnothing(found)
            path = (prefix..., index)
            found = get(options, "id", nothing) == id ? path : configurationpath(configurationchildren(options), id, (path..., "config"))
        end
    end
    found
end
function journalconflicts(record, old, new, overlay, id)
    changes = Dict{String,Any}(key => value for (key, value) in record.changes if
        first(_keyowner(overlay, id, key)) !== :file ||
        isequal(isnothing(old) ? missing : get(old.options, key, missing), get(new.options, key, missing)) ||
        isequal(get(new.options, key, missing), value))
    displaced = !ismissing(record.parent) && !isnothing(old) && new.parent != old.parent && new.parent != record.parent
    parent = displaced ? missing : record.parent
    transferred = !ismissing(parent) && parent != new.parent
    isempty(changes) && !transferred ? nothing : JournalRecord(:upsert, false, parent, record.position, changes)
end
function reconciledrecord(record, old, new, overlay, id)
    if first(_entryowner(overlay, id)) !== :file
        record
    elseif record.kind === :remove
        isnothing(new) || isnothing(old) || !isequal(old.options, new.options) ? nothing : record
    elseif isnothing(new)
        isnothing(old) ? record : nothing
    else
        journalconflicts(record, old, new, overlay, id)
    end
end
function rebasejournal!(journal::EntryJournal, base, fresh; patches=())
    previous, following = _flatentries(base), _flatentries(fresh)
    overlay = applyoverlay(fresh, patches)
    for (id, record) in journal.records
        updated = reconciledrecord(record, get(previous, id, nothing), get(following, id, nothing), overlay, id)
        isnothing(updated) ? delete!(journal.records, id) : (journal.records[id] = updated)
    end
    filter!(in(keys(journal.records)), journal.order)
    journal
end

