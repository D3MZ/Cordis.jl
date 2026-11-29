mutable struct WatchHook{F}
    callback::F
    removed::Bool
end
mutable struct FsWatcher{F}
    fs::FileSystem
    url::Location
    filter::F
    guard::ReentrantLock
    hooks::@NamedTuple{change::Vector{Any},ready::Vector{Any},error::Vector{Any}}
    ready::Bool
    closed::Bool
    connection::Union{Nothing,FsMount}
    disconnect::Any
    owner::EffectHandle
    function FsWatcher(fs,location,keep::F,initialmount) where F
        watcher = new{F}(fs,location,keep,ReentrantLock(),(change=Any[],ready=Any[],error=Any[]),false,false,nothing,nothing,EffectHandle(fs.ctx,"fs.watch"))
        effect(watcher.owner) do
            stop = onmountchange(fs) do
                reroutewatch!(watcher)
            end
            try
                _connectwatch!(watcher,initialmount;initial=true)
            catch
                stop()
                rethrow()
            end
            () -> begin
                lock(watcher.guard) do
                    watcher.closed = true
                end
                stop()
                _disconnectwatch!(watcher)
                nothing
            end
        end
        watcher
    end
end
struct WatchSubscription{F,W<:FsWatcher}
    watcher::W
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
watchfailure(watcher,error,errorhandler) = errorhandler ? _watchwarn(error) : emit(watcher,:error,error)
watchcompletion(watcher,result,errorhandler) = nothing
function watchcompletion(watcher,result::Task,errorhandler)
    runtask() do
        try
            fetch(result)
        catch error
            watchfailure(watcher,error,errorhandler)
        end
    end
    nothing
end
function watchcallback(watcher,callback,args,errorhandler)
    try
        watchcompletion(watcher,invokecallback(callback,args...),errorhandler)
    catch error
        watchfailure(watcher,error,errorhandler)
    end
    nothing
end
function _watchcall(watcher::FsWatcher,callback,args;errorhandler=false)
    watcher.closed || watchcallback(watcher,callback,args,errorhandler)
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
admitwatchevent!(watcher,event,args) = true
function admitwatchevent!(watcher,::Val{:ready},args)
    first=!watcher.ready
    watcher.ready=true
    first
end
function admitwatchevent!(watcher,::Val{:change},args)
    location=first(args)
    location==watcher.url || !occursin(r"^\.cordis-[a-fA-F0-9]{12}\.tmp$",last(split(location.uri.path,'/')))
end
function emit(watcher::FsWatcher,event::Union{Symbol,AbstractString},args...)
    name=Symbol(event)
    hooks=lock(watcher.guard) do
        admitted=!watcher.closed && admitwatchevent!(watcher,Val(name),args)
        admitted ? copy(get(watcher.hooks,name,())) : ()
    end
    name===:error && isempty(hooks) && !watcher.closed && _watchwarn(first(args))
    foreach(hooks) do hook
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
    if !watcher.closed
        watcher.connection=mounted
        try
            watcher.disconnect=fswatchprovider(mounted.provider,watcher.url,watcher)
        catch error
            watcher.connection=nothing
            initial && rethrow()
            emit(watcher,:error,error)
        end
    end
    nothing
end
function reroutewatch!(watcher)
    mounted=mountat(watcher.fs,watcher.url)
    if mounted!==watcher.connection
        try _disconnectwatch!(watcher) catch error
            emit(watcher,:error,error)
        end
        mounted === nothing || _connectwatch!(watcher,mounted)
    end
    nothing
end
watchfilter(::Nothing) = Returns(true)
watchfilter(filter) = createfilter(filter)
function fswatch(fs::FileSystem, path; filter=nothing)
    location = resolve(fs,path)
    FsWatcher(fs,location,watchfilter(filter),requiremount(fs,location))
end
fswatch(ref::EntryRef; kwargs...) = fswatch(ref.fs,ref;kwargs...)
dispose(watcher::FsWatcher) = dispose(watcher.owner)
Base.close(watcher::FsWatcher) = dispose(watcher)

function fswatchprovider(provider::MemoryFileSystem, location::Location, watcher::FsWatcher)
    stop=onmemorychange(provider,location) do change
        notifymemorywatch!(watcher,change)
    end
    emit(watcher,:ready)
    stop
end
function notifymemorywatch!(watcher,change)
    try
        names=change.names
        kept=all(position->invokecallback(watcher.filter,join(names[1:position],'/'),position<length(names)),eachindex(names))
        kept && emit(watcher,:change,change.location)
    catch error
        emit(watcher,:error,error)
    end
    nothing
end

mutable struct LocalWatchTree{W<:FsWatcher}
    watcher::W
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
    !tree.directory || path==tree.root || invokecallback(tree.watcher.filter,_watchrelative(tree,path),directory)
end
function watchstat(path)
    try
        nativestat(path)
    catch error
        error isa Base.IOError && error.code ∈ (Base.UV_ENOENT,Base.UV_ENOTDIR,Base.UV_ELOOP) || rethrow()
        nothing
    end
end
visitwatch!(snapshot,tree,path,::Nothing) = nothing
function visitwatch!(snapshot,tree,path,stats)
    identity=(stats.device,stats.inode)
    traverse=isdir(stats) && _localkept(tree,path,true) && identity ∉ snapshot.visited
    if traverse
        push!(snapshot.visited,identity)
        push!(snapshot.directories,path)
        foreach(readdir(path;sort=false)) do name
            isvalid(name) || throw(FsError(:InvalidPath,filelocation(path),"directory contains a non-UTF-8 name"))
            child=joinpath(path,name)
            visitwatch!(snapshot,tree,child,watchstat(child))
        end
    elseif isfile(stats) && _localkept(tree,path,false)
        snapshot.files[path]=nativeversion(stats)
    end
    nothing
end
function watchparent(path)
    parent=dirname(path)
    while !isdir(parent) && dirname(parent) != parent
        parent=dirname(parent)
    end
    parent
end
function _scanwatch(tree::LocalWatchTree)
    snapshot=(directories=Set{String}(),files=Dict{String,String}(),visited=Set{Tuple{UInt,UInt}}())
    if tree.directory
        visitwatch!(snapshot,tree,tree.root,watchstat(tree.root))
    else
        stats=watchstat(tree.root)
        stats===nothing || !isfile(stats) || (snapshot.files[tree.root]=nativeversion(stats))
    end
    parent=watchparent(tree.root)
    isdir(parent) && push!(snapshot.directories,parent)
    snapshot.directories,snapshot.files
end
function watchplan(previous,proposed,monitored,directories)
    changed=(path for path in keys(proposed) if haskey(previous,path) && previous[path]≠proposed[path])
    (;changed,removed=setdiff(keys(monitored),directories),added=setdiff(directories,keys(monitored)))
end
function runwatchmonitor!(tree,path,monitor)
    running=true
    while running && tree.active && isopen(monitor)
        try
            take!(monitor)
            tree.active && _refreshwatch!(tree;report=true)
        catch error
            tree.active && isopen(monitor) && emit(tree.watcher,:error,filesystemerror(error,filelocation(path),:watch))
            running=false
        end
    end
    nothing
end
function addwatchmonitor!(tree,path)
    monitor=FileWatching.FolderMonitor(path)
    tree.monitors[path]=monitor
    runtask(()->runwatchmonitor!(tree,path,monitor))
    nothing
end
function reconcilewatch!(tree,directories,files,report)
    if tree.active
        plan=watchplan(tree.known,files,tree.monitors,directories)
        tree.known=files
        foreach(path->close(pop!(tree.monitors,path)),plan.removed)
        foreach(path->addwatchmonitor!(tree,path),plan.added)
        report ? collect(plan.changed) : String[]
    else
        String[]
    end
end
function _refreshwatch!(tree::LocalWatchTree;report=false)
    if tree.active
        directories,files=_scanwatch(tree)
        changes=lock(tree.guard) do
            reconcilewatch!(tree,directories,files,report)
        end
        foreach(path->tree.active && emit(tree.watcher,:change,filelocation(path)),changes)
    end
    nothing
end
function fswatchprovider(::LocalFileSystem, location::Location, watcher::FsWatcher)
    path = entrypath(localpath(location))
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
