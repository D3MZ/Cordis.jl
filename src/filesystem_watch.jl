struct WatchRule
    negated::Bool
    expression::Regex
    base::String
    upward::Bool
end
struct WatchFilter
    rules::Vector{WatchRule}
end
_pathcontains(base::AbstractString, path::AbstractString) = isempty(base) || path == base || startswith(path, base * "/")

function _normalizepattern(pattern::AbstractString)
    startswith(pattern, "/") && throw(ArgumentError("filter patterns must remain relative to the watch"))
    segments = String[]
    for segment in split(pattern, '/')
        segment in ("", ".") && continue
        segment == ".." ? (isempty(segments) ? throw(ArgumentError("filter pattern leaves the watch")) : pop!(segments)) : push!(segments, segment)
    end
    isempty(segments) ? "." : join(segments, '/')
end
_regexliteral(character) = character in ('\\','.','^','\$','+','(',')','[',']','{','}','|','?','*') ? "\\" * string(character) : string(character)

function _globgroup(characters,start,opening,closing)
    depth=1;index=start;escaped=false
    while index<=length(characters)
        character=characters[index]
        if escaped
            escaped=false
        elseif character=='\\'
            escaped=true
        elseif character==opening
            depth+=1
        elseif character==closing
            depth-=1
            depth==0 && return index
        end
        index+=1
    end
    nothing
end
function _globalternatives(pattern,separator)
    pieces=String[];buffer=IOBuffer();depth=0;escaped=false
    for character in pattern
        if !escaped && character==separator && depth==0
            push!(pieces,String(take!(buffer)));continue
        end
        if escaped
            escaped=false
        elseif character=='\\'
            escaped=true
        elseif character in ('(','{','[')
            depth+=1
        elseif character in (')','}',']')
            depth-=1
        end
        print(buffer,character)
    end
    push!(pieces,String(take!(buffer)))
end

# Picomatch's POSIX classes are explicitly ASCII, including under a Unicode
# regexp engine. PCRE's named classes would also accept non-ASCII letters.
const _GLOB_POSIX_CLASSES = Dict(
    "alnum"=>raw"a-zA-Z0-9", "alpha"=>raw"a-zA-Z", "ascii"=>raw"\x00-\x7f",
    "blank"=>raw" \t", "cntrl"=>raw"\x00-\x1f\x7f", "digit"=>raw"0-9",
    "graph"=>raw"\x21-\x7e", "lower"=>raw"a-z", "print"=>raw"\x20-\x7e",
    "punct"=>raw"\x21-\x2f\x3a-\x40\x5b\x5d-\x60\x7b-\x7e",
    "space"=>raw" \t\r\n\x0b\f", "upper"=>raw"A-Z", "word"=>raw"A-Za-z0-9_",
    "xdigit"=>raw"A-Fa-f0-9",
)

function _globbracket(characters, start)
    output=IOBuffer();index=start+1;initial=true;negated=false;posix=false
    while index<=length(characters)
        character=characters[index]
        if initial && !negated && character in ('!','^')
            negated=true;print(output,'^');index+=1;continue
        elseif character=='\\' && index<length(characters)
            print(output,'\\',characters[index+1]);index+=2;initial=false;continue
        elseif character=='[' && index<length(characters) && characters[index+1]==':'
            ending=findnext(==(']'),characters,index+2)
            if ending!==nothing && characters[ending-1]==':'
                name=String(characters[index+2:ending-2]);replacement=get(_GLOB_POSIX_CLASSES,name,nothing)
                posix=true
                if replacement!==nothing
                    print(output,replacement);index=ending+1;initial=false;continue
                end
            end
            print(output,raw"\[")
        elseif character==']' && !initial
            body=String(take!(output))
            negated && !posix && !occursin('/',body) && (body*="/")
            expression="["*body*"]"
            # Bare [abc] accepts either a character or its literal bracket form.
            if !any(character->character in ('-','*','+','?','.','^','\$','{','}','(',')','|','[',']'),body)
                literal=join(_regexliteral.(characters[start:index]))
                expression="(?:"*literal*"|"*expression*")"
            end
            return expression,index
        elseif character in ('[',']') || (character=='-' && index<length(characters) && characters[index+1]==']')
            print(output,'\\',character)
        else
            print(output,character)
        end
        initial=false;index+=1
    end
    nothing
end

function _globrange(body)
    # The pinned upstream parser sorts range fields into one character class.
    # It does not implement numeric padding or a numerical step argument.
    fields=sort!(split(body,".."));expression="["*join(fields,'-')*"]"
    try
        Regex(expression)
        expression
    catch error
        error isa ErrorException || rethrow()
        join((join(_regexliteral.(collect(field))) for field in fields),raw"\.\.")
    end
end

function _globbody(pattern::AbstractString,startsegment::Bool=true;dot::Bool=false,branch::Bool=false)
    characters = collect(pattern)
    output = IOBuffer()
    index = 1
    while index <= length(characters)
        character = characters[index]
        if character == '\\' && index < length(characters)
            index += 1
            print(output, _regexliteral(characters[index]))
        elseif character in ('*','?','@','+','!') && index < length(characters) && characters[index+1] == '('
            ending=_globgroup(characters,index+2,'(',')')
            ending===nothing && throw(ArgumentError("unclosed extglob"))
            choices=_globalternatives(String(characters[index+2:ending-1]),'|')
            body=join((_globbody(choice,startsegment;dot,branch=true) for choice in choices),'|')
            quantifier=character=='*' ? "*" : character=='?' ? "?" : character=='+' ? "+" : ""
            boundary=ending==length(characters) || characters[ending+1]=='/' ? "(?:/|\$)" : ""
            print(output,character=='!' ? "(?!(?:$body)$boundary)[^/]*" : "(?:$body)"*quantifier)
            index=ending
        elseif character == '*'
            starstar = index < length(characters) && characters[index+1] == '*'
            if starstar
                index += 1
                if index < length(characters) && characters[index+1] == '/'
                    guard=dot ? raw"(?!\.{1,2}(?:/|$))" : raw"(?!\.)"
                    print(output, "(?:",guard,"[^/]+/)*")
                    index += 1
                    startsegment = true
                    index += 1
                    continue
                end
                globstar=startsegment && (index==length(characters) || (index==2 && characters[index+1]=='.'))
                guard=dot ? raw"(?!\.{1,2}(?:/|$))" : raw"(?!\.)"
                print(output,globstar ? "(?:"*guard*"[^/]+(?:/"*guard*"[^/]+)*)?" : (startsegment ? guard*"[^/]*" : "[^/]*"))
            else
                # A group opener is not a path boundary for a single wildcard.
                # A slash inside the branch reinstates the ordinary dot guard.
                startsegment && !(branch && index==1) && print(output,dot ? raw"(?!\.{1,2}(?:/|$))" : raw"(?!\.)")
                print(output, "[^/]*")
            end
        elseif character == '?'
            startsegment && !(branch && index==1) && !dot && print(output, "(?!\\.)")
            print(output, "[^/]")
        elseif character == '['
            bracket = _globbracket(characters,index)
            if bracket === nothing
                print(output, "\\[")
            else
                expression,index=bracket
                print(output,expression)
            end
        elseif character == '{'
            ending = _globgroup(characters,index+1,'{','}')
            if ending === nothing
                print(output, "\\{")
            else
                body = String(characters[index+1:ending-1])
                alternatives=_globalternatives(body, ',')
                if length(alternatives)==1 && occursin("..",body) && !occursin(r"[{}]",body)
                    print(output,_globrange(body))
                elseif length(alternatives)==1
                    print(output,raw"\{",_globbody(body,startsegment;dot,branch=true),raw"\}")
                else
                    print(output, "(?:", join((_globbody(alternative,startsegment;dot,branch=true) for alternative in alternatives), '|'), ')')
                end
                index = ending
            end
        else
            print(output, _regexliteral(character))
        end
        startsegment = character == '/'
        index += 1
    end
    String(take!(output))
end
function _globbase(pattern::AbstractString)
    parts = String[]
    for segment in split(pattern, '/')
        occursin(r"(?<!\\)[*?\[\{(]", segment) && break
        push!(parts, replace(segment, r"\\(.)" => s"\1"))
    end
    result = join(parts, '/')
    result == "." ? "" : result
end
createfilter(filter::Function) = filter
createfilter(filter::WatchFilter) = filter
createfilter(patterns::Tuple{Vararg{AbstractString}}) = createfilter(collect(patterns))
createfilter(filter) = applicable(filter,"",false) ? filter : throw(ArgumentError("expected patterns or a callable path predicate"))
function createfilter(patterns::AbstractVector{<:AbstractString})
    normalized = map(patterns) do entry
        negated = startswith(entry, '!')
        pattern = _normalizepattern(negated ? entry[2:end] : entry)
        (negated, pattern)
    end
    lastincluding = findlast(value -> !first(value), normalized)
    rules = map(enumerate(normalized)) do (index, (negated, pattern))
        # Picomatch accepts exact input equality before evaluating its regexp.
        literal=join(_regexliteral.(collect(pattern)))
        WatchRule(negated, Regex(pattern == "." ? "(?s)^.*\$" : "^(?:" * literal * "|" * _globbody(pattern) * ")\$"),
            _globbase(pattern), !negated || (lastincluding !== nothing && index < lastincluding))
    end
    WatchFilter(rules)
end
function _matchesupward(rule::WatchRule, path::String)
    occursin(rule.expression, path) && return true
    rule.upward || return false
    parent = path
    while occursin('/', parent)
        parent = parent[1:prevind(parent, findlast(==('/'),parent))]
        occursin(rule.expression, parent) && return true
    end
    false
end
function (filter::WatchFilter)(path::AbstractString, directory::Bool)
    index = findlast(rule -> _matchesupward(rule, String(path)), filter.rules)
    index !== nothing && !filter.rules[index].negated && return true
    directory || return false
    lower = something(index, 0)
    any(enumerate(filter.rules)) do (position, rule)
        position > lower && !rule.negated && (_pathcontains(rule.base, path) || _pathcontains(path, rule.base))
    end
end

mutable struct WatchHook{F}
    callback::F
    removed::Bool
end
mutable struct FsWatcher
    fs::FileSystem
    url::Location
    filter::Any
    guard::ReentrantLock
    hooks::Dict{Symbol,Vector{Any}}
    ready::Bool
    closed::Bool
    connection::Union{Nothing,FsMount}
    disconnect::Any
    owner::Any
end
struct WatchSubscription{F}
    watcher::FsWatcher
    event::Symbol
    hook::WatchHook{F}
end
function (subscription::WatchSubscription)()
    lock(subscription.watcher.guard) do
        subscription.hook.removed = true
        filter!(hook -> hook !== subscription.hook, subscription.watcher.hooks[subscription.event])
    end
    nothing
end
dispose(subscription::WatchSubscription) = subscription()
function _watchwarn(error)
    @warn "filesystem watcher callback failed" exception=error
    nothing
end
function _watchcall(watcher::FsWatcher, callback, args; errorhandler=false)
    watcher.closed && return
    try
        result = callback(args...)
        if result isa Task
            runtask() do
                try fetch(result) catch error
                    errorhandler ? _watchwarn(error) : emit(watcher, :error, error)
                end
            end
        end
    catch error
        errorhandler ? _watchwarn(error) : emit(watcher, :error, error)
    end
    nothing
end
function on(watcher::FsWatcher, event::Union{Symbol,AbstractString}, callback)
    name = Symbol(event)
    name in (:ready,:change,:error) || throw(ArgumentError("unknown watch event $event"))
    hook = WatchHook(callback,false)
    late = lock(watcher.guard) do
        push!(watcher.hooks[name], hook)
        name === :ready && watcher.ready
    end
    if late
        runtask() do
            yield()
            hook.removed || watcher.closed || _watchcall(watcher, callback, ())
        end
    end
    WatchSubscription(watcher,name,hook)
end
on(callback, watcher::FsWatcher, event::Union{Symbol,AbstractString}) = on(watcher,event,callback)
function emit(watcher::FsWatcher, event::Union{Symbol,AbstractString}, args...)
    name = Symbol(event)
    hooks = lock(watcher.guard) do
        watcher.closed && return Any[]
        if name === :ready
            watcher.ready && return Any[]
            watcher.ready = true
        elseif name === :change
            location = first(args)
            location == watcher.url || !occursin(r"^\.cordis-[a-fA-F0-9]{12}\.tmp$", last(split(location.uri.path, '/'))) || return Any[]
        end
        copy(get(watcher.hooks,name,Any[]))
    end
    name === :error && isempty(hooks) && !watcher.closed && return _watchwarn(first(args))
    for hook in hooks
        hook.removed || watcher.closed || _watchcall(watcher,hook.callback,args; errorhandler=name === :error)
    end
    nothing
end

function _disconnectwatch!(watcher::FsWatcher)
    stop = lock(watcher.guard) do
        callback = watcher.disconnect
        watcher.connection = nothing
        watcher.disconnect = nothing
        callback
    end
    stop === nothing || stop()
    nothing
end
function _connectwatch!(watcher::FsWatcher, mounted::FsMount; initial=false)
    watcher.closed && return
    watcher.connection = mounted
    try
        watcher.disconnect = fswatchprovider(mounted.provider, watcher.url, watcher)
    catch error
        watcher.connection = nothing
        initial && rethrow()
        emit(watcher,:error,error)
    end
    nothing
end
function _reroutewatches!(fs::FileSystem)
    watchers = lock(() -> copy(fs.state.watchers),fs.state.guard)
    for watcher in watchers
        mounted = _matchmount(fs,watcher.url)
        mounted === watcher.connection && continue
        try _disconnectwatch!(watcher) catch error
            emit(watcher,:error,error)
        end
        mounted === nothing || _connectwatch!(watcher,mounted)
    end
    nothing
end
function fswatch(fs::FileSystem, path; filter=nothing)
    location = _aslocation(fs,path)
    initialmount = _route(fs,location)
    keep = filter === nothing ? nothing : createfilter(filter)
    watcher = FsWatcher(fs,location,keep,ReentrantLock(),Dict(name=>Any[] for name in (:change,:ready,:error)),
        false,false,nothing,nothing,nothing)
    watcher.owner = effect(fs.ctx; label="fs.watch") do
        lock(fs.state.guard) do
            push!(fs.state.watchers,watcher)
        end
        try
            _connectwatch!(watcher,initialmount;initial=true)
        catch
            lock(fs.state.guard) do
                filter!(item -> item !== watcher,fs.state.watchers)
            end
            rethrow()
        end
        () -> begin
            lock(watcher.guard) do
                watcher.closed = true
            end
            lock(fs.state.guard) do
                filter!(item -> item !== watcher,fs.state.watchers)
            end
            _disconnectwatch!(watcher)
            nothing
        end
    end
    watcher
end
fswatch(ref::EntryRef; kwargs...) = fswatch(ref.fs,ref;kwargs...)
dispose(watcher::FsWatcher) = dispose(watcher.owner)
Base.close(watcher::FsWatcher) = dispose(watcher)

mutable struct MemorySubscription
    watcher::FsWatcher
    root::String
    names::Vector{String}
    active::Bool
end
function fswatchprovider(provider::MemoryFileSystem, location::Location, watcher::FsWatcher)
    root,names = _memorylocation(location)
    subscription = MemorySubscription(watcher,root,names,true)
    lock(provider.guard) do
        push!(provider.subscriptions,subscription)
    end
    emit(watcher,:ready)
    () -> lock(provider.guard) do
        subscription.active = false
        filter!(item -> item !== subscription,provider.subscriptions)
        nothing
    end
end
function _memorynotify!(provider::MemoryFileSystem, location::Location)
    root,names = _memorylocation(location)
    subscriptions = lock(() -> copy(provider.subscriptions),provider.guard)
    for subscription in subscriptions
        subscription.active || continue
        subscription.root == root || continue
        base = subscription.names
        length(base) <= length(names) && names[1:length(base)] == base || continue
        watcher = subscription.watcher
        try
            if watcher.filter !== nothing
                all(position -> watcher.filter(join(names[length(base)+1:position],'/'),position < length(names)),
                    length(base)+1:length(names)) || continue
            end
            subscription.active && emit(watcher,:change,location)
        catch error
            emit(watcher,:error,error)
        end
    end
    nothing
end

mutable struct LocalWatchTree
    watcher::FsWatcher
    root::String
    directory::Bool
    guard::ReentrantLock
    active::Bool
    monitors::Dict{String,FileWatching.FolderMonitor}
    known::Dict{String,String}
end
function _watchrelative(tree::LocalWatchTree,path::String)
    relative = relpath(path,tree.root)
    Sys.iswindows() ? replace(relative,'\\'=>'/') : relative
end
function _localkept(tree::LocalWatchTree,path::String,directory::Bool)
    tree.watcher.filter === nothing && return true
    !tree.directory && return true
    path == tree.root && return true
    tree.watcher.filter(_watchrelative(tree,path),directory)
end
function _scanwatch(tree::LocalWatchTree)
    directories = Set{String}()
    files = Dict{String,String}()
    visited = Set{Tuple{UInt,UInt}}()
    function visit(path)
        stats = try _checkedstat(path) catch error
            error isa Base.IOError && error.code in (Base.UV_ENOENT,Base.UV_ENOTDIR,Base.UV_ELOOP) && return
            rethrow()
        end
        if isdir(stats)
            _localkept(tree,path,true) || return
            identity = (stats.device,stats.inode)
            identity in visited && return
            push!(visited,identity)
            push!(directories,path)
            for name in readdir(path;sort=false)
                isvalid(name) || throw(FsError(:InvalidPath,_filelocation(path),"directory contains a non-UTF-8 name"))
                visit(joinpath(path,name))
            end
        elseif isfile(stats) && _localkept(tree,path,false)
            files[path] = _localversion(stats)
        end
    end
    if tree.directory
        visit(tree.root)
    else
        stats = try _checkedstat(tree.root) catch; nothing end
        stats === nothing || !isfile(stats) || (files[tree.root]=_localversion(stats))
    end
    parent = dirname(tree.root)
    while !isdir(parent) && dirname(parent) != parent
        parent = dirname(parent)
    end
    isdir(parent) && push!(directories,parent)
    directories,files
end
function _refreshwatch!(tree::LocalWatchTree; report=false)
    tree.active || return
    directories,files = _scanwatch(tree)
    changes = String[]
    lock(tree.guard) do
        tree.active || return
        if report
            for (path,version) in files
                haskey(tree.known,path) && tree.known[path] != version && push!(changes,path)
            end
        end
        tree.known = files
        for path in collect(keys(tree.monitors))
            path in directories && continue
            close(pop!(tree.monitors,path))
        end
        for path in directories
            haskey(tree.monitors,path) && continue
            monitor = FileWatching.FolderMonitor(path)
            tree.monitors[path] = monitor
            runtask() do
                while tree.active && isopen(monitor)
                    try
                        take!(monitor)
                        tree.active || break
                        _refreshwatch!(tree;report=true)
                    catch error
                        tree.active && isopen(monitor) && emit(tree.watcher,:error,_localerror(error,_filelocation(path),:watch))
                        break
                    end
                end
            end
        end
    end
    foreach(path -> tree.active && emit(tree.watcher,:change,_filelocation(path)),changes)
    nothing
end
function fswatchprovider(::LocalFileSystem, location::Location, watcher::FsWatcher)
    path = _entrypath(_localpath(location))
    tree = LocalWatchTree(watcher,path,isdir(path) || endswith(location.uri.path,"/"),ReentrantLock(),
        true,Dict{String,FileWatching.FolderMonitor}(),Dict{String,String}())
    _refreshwatch!(tree)
    emit(watcher,:ready)
    () -> lock(tree.guard) do
        tree.active = false
        foreach(close,values(tree.monitors))
        empty!(tree.monitors)
        nothing
    end
end

export WatchFilter, FsWatcher, createfilter, fswatch
