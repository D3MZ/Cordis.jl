abstract type MemoryEntry end
mutable struct MemoryFile <: MemoryEntry
    content::Vector{UInt8}
    mtime::Float64
    version::String
end
mutable struct MemoryDirectory <: MemoryEntry
    children::Dict{String,MemoryEntry}
    mtime::Float64
end
MemoryDirectory() = MemoryDirectory(Dict{String,MemoryEntry}(), time())
_entrytype(::MemoryFile) = :file
_entrytype(::MemoryDirectory) = :directory

"""In-memory provider with owned bytes and exact, synchronized revision checks."""
mutable struct MemoryFileSystem <: FsProvider
    guard::ReentrantLock
    roots::Dict{String,MemoryDirectory}
    revision::UInt64
    initial::Any
    initialized::Set{String}
    subscriptions::Vector{Any}
end
MemoryFileSystem(; files=Dict()) = MemoryFileSystem(ReentrantLock(), Dict{String,MemoryDirectory}(), 0,
    files, Set{String}(), Any[])
function MemoryFileSystem(ctx::Context; files=Dict(), prefix="memory:")
    provider = MemoryFileSystem(; files)
    mount(service(ctx, Symbol("std:fs")), prefix, provider)
    provider
end
capabilities(::MemoryFileSystem) = FsCapabilities(; range=:signed, atomic=true, exclusive=true,
    conditional_stat=true, conditional_read=true, conditional_write=true)

public onmemorychange

mutable struct MemorySubscription{F}
    callback::F
    root::String
    names::Vector{String}
    active::Bool
end
"Subscribe to writes below a memory location; changes carry an immutable relative-name tuple."
function onmemorychange(callback,provider::MemoryFileSystem,location::Location)
    root,names=_memorylocation(location)
    subscription=MemorySubscription(callback,root,names,true)
    lock(provider.guard) do
        push!(provider.subscriptions,subscription)
    end
    ()->lock(provider.guard) do
        subscription.active=false
        filter!(candidate->candidate!==subscription,provider.subscriptions)
        nothing
    end
end
function memorysubscriptionmatches(subscription,root,names)
    base=subscription.names
    subscription.active && subscription.root==root && length(base)<=length(names) && view(names,1:length(base))==base
end
function memorychange(subscription,location,names)
    relative=Tuple(@view names[length(subscription.names)+1:end])
    (;location,names=relative)
end
function _memorynotify!(provider::MemoryFileSystem,location::Location)
    root,names=_memorylocation(location)
    subscriptions=lock(()->copy(provider.subscriptions),provider.guard)
    matching=Iterators.filter(subscription->memorysubscriptionmatches(subscription,root,names),subscriptions)
    foreach(subscription->invokecallback(subscription.callback,memorychange(subscription,location,names)),matching)
    nothing
end

function _memorylocation(location::Location)
    ishierarchical(location) || throw(FsError(:InvalidPath, location, "memory entries need a hierarchy"))
    root = string(URIs.URI(location.uri; path="", query=nothing, fragment=nothing))
    names = [decodename(name, location) for name in split(location.uri.path, '/') if !isempty(name)]
    root, names
end

memorychild(::Nothing,name,location,parents) = nothing
memorychild(::MemoryFile,name,location,parents) = throw(FsError(:NotADirectory,location,"an ancestor is not a directory"))
function memorychild(directory::MemoryDirectory,name,location,parents)
    child=get(directory.children,name,nothing)
    if child===nothing && parents
        child=MemoryDirectory()
        directory.children[name]=child
        directory.mtime=time()
    end
    child
end
memoryentry(::Nothing,name,location) = nothing
memoryentry(directory::MemoryDirectory,name,location) = get(directory.children,name,nothing)
memoryentry(::MemoryFile,name,location) = throw(FsError(:NotADirectory,location,"an ancestor is not a directory"))
function memoryprobe(provider,location;parents=false)
    root,names=_memorylocation(location)
    directory=get!(MemoryDirectory,provider.roots,root)
    if isempty(names)
        (nothing,nothing,directory)
    else
        parent=foldl((parent,name)->memorychild(parent,name,location,parents),@view(names[1:end-1]);init=directory)
        parent,last(names),memoryentry(parent,last(names),location)
    end
end
function _memorylookup(provider::MemoryFileSystem,location::Location;parents=false)
    parent,name,entry=memoryprobe(provider,location;parents)
    parent!==nothing || name===nothing || throw(FsError(:NotFound,location,"parent directory does not exist"))
    parent,name,entry
end

function _memoryfind(provider::MemoryFileSystem, location::Location)
    parent, name, entry = _memorylookup(provider, location)
    entry === nothing && throw(FsError(:NotFound, location, "entry does not exist"))
    endswith(location.uri.path, "/") && !(entry isa MemoryDirectory) &&
        throw(FsError(:NotADirectory, location, "entry is not a directory"))
    parent, name, entry
end

function _memorytarget(provider::MemoryFileSystem, location::Location; exclusive=false, ifmatch=nothing)
    endswith(location.uri.path, "/") && throw(FsError(:IsADirectory, location, "a file target cannot end with a separator"))
    parent,name,entry=memoryprobe(provider,location)
    ifmatch===nothing || (entry isa MemoryFile && entry.version==ifmatch) || throw(FsError(:VersionMismatch,location,"file version differs"))
    parent!==nothing || throw(FsError(name===nothing ? :IsADirectory : :NotFound,location,"file target needs an existing parent directory"))
    exclusive && entry !== nothing && throw(FsError(:AlreadyExists, location, "exclusive target exists"))
    entry isa MemoryDirectory && throw(FsError(:IsADirectory, location, "target is a directory"))
    parent, name
end

function _memoryfile!(provider::MemoryFileSystem, content::Vector{UInt8})
    provider.revision += 1
    MemoryFile(content, time(), string(provider.revision))
end
function _memoryplace!(parent::MemoryDirectory, name::String, entry::MemoryEntry)
    previous = get(parent.children, name, nothing)
    parent.children[name] = entry
    previous isa MemoryFile && entry isa MemoryFile || (parent.mtime = time())
    entry
end

function seedmemoryentry!(provider,prefix,location,parent,key,old,value::Union{AbstractDict,NamedTuple})
    entry=old===nothing ? MemoryDirectory() : old
    entry isa MemoryDirectory || throw(FsError(:NotADirectory,location,"initial directory replaces a file"))
    parent===nothing || _memoryplace!(parent,key,entry)
    seedmemory!(provider,prefix,directorylocation(location),value)
end
function seedmemoryentry!(provider,prefix,location,parent,key,old,value)
    parent===nothing && throw(FsError(:IsADirectory,location,"initial file replaces a root"))
    _memoryplace!(parent,key,_memoryfile!(provider,materializebytes(value)))
end
function seedmemory!(provider,prefix,directory,tree)
    foreach(pairs(tree)) do (name,value)
        location=resolvepath(String(name),directory)
        mountcontains(prefix,location) || throw(FsError(:InvalidPath,location,"initial entry is outside its mount"))
        parent,key,old=_memorylookup(provider,location;parents=true)
        seedmemoryentry!(provider,prefix,location,parent,key,old,value)
    end
    nothing
end
function fsinitialize!(provider::MemoryFileSystem,prefix::String)
    lock(provider.guard) do
        if prefix ∉ provider.initialized
            base=isempty(prefix) ? nothing : endswith(prefix,":") ? Location(prefix*"///") : Location(prefix)
            seedmemory!(provider,prefix,base,provider.initial)
            push!(provider.initialized,prefix)
        end
    end
    nothing
end

function fsread(provider::MemoryFileSystem, location::Location; start=0, stop=nothing, ifmatch=nothing)
    lock(provider.guard) do
        _, _, entry = _memoryfind(provider, location)
        if ifmatch !== nothing
            entry isa MemoryFile && entry.version == ifmatch || throw(FsError(:VersionMismatch, location, "file version differs"))
        end
        entry isa MemoryFile || throw(FsError(:IsADirectory, location, "cannot read a directory"))
        lower, upper = slicerange(start,stop,length(entry.content))
        FsRead(OwnedRead(copy(@view entry.content[lower+1:upper])); version=entry.version)
    end
end

function fswrite(provider::MemoryFileSystem, location::Location, source; mode=nothing, exclusive=false, atomic=false, ifmatch=nothing)
    lock(provider.guard) do
        _memorytarget(provider, location; exclusive, ifmatch)
    end
    content = materializebytes(source)
    version = lock(provider.guard) do
        parent, name = _memorytarget(provider, location; exclusive, ifmatch)
        entry = _memoryfile!(provider, content)
        _memoryplace!(parent, name, entry)
        entry.version
    end
    _memorynotify!(provider, location)
    FsWrite(version)
end

function fsstat(provider::MemoryFileSystem, location::Location; follow=true)
    lock(provider.guard) do
        _, _, entry = _memoryfind(provider, location)
        entry isa MemoryFile ? FsStats(; type=:file, size=length(entry.content), mtime=entry.mtime, version=entry.version) :
            FsStats(; type=:directory, mtime=entry.mtime)
    end
end
fsidentity(provider::MemoryFileSystem, location::Location) = lock(() -> objectid(last(_memoryfind(provider, location))), provider.guard)
function fsaccess(provider::MemoryFileSystem, location::Location; mode=nothing)
    lock(provider.guard) do
        _memoryfind(provider, location)
    end
    nothing
end
function fsmkdir(provider::MemoryFileSystem, location::Location; recursive=false, mode=0o777)
    lock(provider.guard) do
        parent, name, entry = _memorylookup(provider, location; parents=recursive)
        entry !== nothing && (!recursive || !(entry isa MemoryDirectory)) &&
            throw(FsError(:AlreadyExists, location, "entry already exists"))
        entry === nothing && _memoryplace!(parent, name, MemoryDirectory())
    end
    nothing
end
function fsreaddir(provider::MemoryFileSystem, location::Location)
    lock(provider.guard) do
        _, _, entry = _memoryfind(provider, location)
        entry isa MemoryDirectory || throw(FsError(:NotADirectory, location, "entry is not a directory"))
        [FsEntry(name, _entrytype(child)) for (name, child) in entry.children]
    end
end
function fsremove(provider::MemoryFileSystem, location::Location; recursive=false, force=false)
    lock(provider.guard) do
        parent,name,entry=memoryprobe(provider,location)
        if entry===nothing
            force || throw(FsError(:NotFound,location,"entry does not exist"))
        else
            endswith(location.uri.path,"/") && !(entry isa MemoryDirectory) && throw(FsError(:NotADirectory,location,"entry is not a directory"))
            parent===nothing && throw(FsError(:PermissionDenied,location,"cannot remove a root"))
            entry isa MemoryDirectory && !recursive && !isempty(entry.children) && throw(FsError(:DirectoryNotEmpty,location,"directory is not empty"))
            delete!(parent.children,name)
            parent.mtime=time()
        end
    end
    nothing
end
function movememoryentry!(source,destination,sourceparent,sourcename,entry,targetparent,targetname,previous)
    sourceparent===nothing && throw(FsError(:PermissionDenied,source,"cannot rename a root"))
    targetparent===nothing && throw(FsError(:PermissionDenied,destination,"cannot replace a root"))
    if entry!==previous
        containslocation(source,destination) && throw(FsError(:InvalidPath,destination,"cannot move a directory into itself"))
        endswith(destination.uri.path, "/") && !(entry isa MemoryDirectory) &&
            throw(FsError(:NotADirectory, destination, "destination requires a directory"))
        previous isa MemoryDirectory && entry isa MemoryFile && throw(FsError(:IsADirectory, destination, "target is a directory"))
        previous isa MemoryFile && entry isa MemoryDirectory && throw(FsError(:NotADirectory, destination, "target is a file"))
        previous isa MemoryDirectory && !isempty(previous.children) && throw(FsError(:DirectoryNotEmpty, destination, "target directory is not empty"))
        delete!(sourceparent.children, sourcename)
        sourceparent.mtime = time()
        targetparent.children[targetname] = entry
        targetparent.mtime = time()
    end
    entry===previous ? nothing : entry
end
function fsrename(provider::MemoryFileSystem,source::Location,destination::Location)
    entry=lock(provider.guard) do
        sourceparent,sourcename,entry=_memoryfind(provider,source)
        targetparent,targetname,previous=_memorylookup(provider,destination)
        movememoryentry!(source,destination,sourceparent,sourcename,entry,targetparent,targetname,previous)
    end
    entry === nothing || _memorynotifytree!(provider, destination, entry)
    nothing
end
function fscopy(provider::MemoryFileSystem, source::Location, destination::Location;
                recursive=false, dereference=false, exclusive=false, atomic=false, mode=nothing)
    version = lock(provider.guard) do
        _, _, entry = _memoryfind(provider, source)
        entry isa MemoryFile || throw(FsError(:NotSupported, source, "directory copies compose through the filesystem"))
        parent, name = _memorytarget(provider, destination; exclusive)
        copied = _memoryfile!(provider, entry.content)
        _memoryplace!(parent, name, copied)
        copied.version
    end
    _memorynotify!(provider, destination)
    FsWrite(version)
end
fsrealpath(provider::MemoryFileSystem, location::Location; allowmissing=false) =
    (allowmissing || fsaccess(provider, location); location)

function _memorynotifytree!(provider, location, entry::MemoryFile)
    _memorynotify!(provider, location)
end
function _memorynotifytree!(provider, location, entry::MemoryDirectory)
    foreach(collect(entry.children)) do (name, child)
        _memorynotifytree!(provider, resolvepath([name], directorylocation(location)), child)
    end
end

export MemoryFileSystem
