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

function _memorylocation(location::Location)
    _hierarchical(location) || throw(FsError(:InvalidPath, location, "memory entries need a hierarchy"))
    root = string(URIs.URI(location.uri; path="", query=nothing, fragment=nothing))
    names = [_decodecomponent(name, location) for name in split(location.uri.path, '/') if !isempty(name)]
    root, names
end

function _memorylookup(provider::MemoryFileSystem, location::Location; parents=false)
    root, names = _memorylocation(location)
    directory = get!(MemoryDirectory, provider.roots, root)
    isempty(names) && return (nothing, nothing, directory)
    for name in @view names[1:end-1]
        child = get(directory.children, name, nothing)
        if child === nothing && parents
            child = MemoryDirectory()
            directory.children[name] = child
            directory.mtime = time()
        end
        child === nothing && throw(FsError(:NotFound, location, "parent directory does not exist"))
        child isa MemoryDirectory || throw(FsError(:NotADirectory, location, "an ancestor is not a directory"))
        directory = child
    end
    name = last(names)
    directory, name, get(directory.children, name, nothing)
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
    if ifmatch !== nothing
        entry = try last(_memorylookup(provider, location)) catch error
            error isa FsError && error.code === :NotFound || rethrow()
            nothing
        end
        entry isa MemoryFile && entry.version == ifmatch ||
            throw(FsError(:VersionMismatch, location, "file version differs"))
    end
    parent, name, entry = _memorylookup(provider, location)
    parent === nothing && throw(FsError(:IsADirectory, location, "cannot replace a root with a file"))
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

function fsinitialize!(provider::MemoryFileSystem, prefix::String)
    prefix in provider.initialized && return
    base = isempty(prefix) ? nothing : endswith(prefix, ":") ? Location(prefix * "///") : Location(prefix)
    mounted = FsMount(prefix, provider)
    function insert(tree, directory)
        for (name, value) in pairs(tree)
            location = _resolvepath(String(name), directory)
            _matches(mounted, location) || throw(FsError(:InvalidPath, location, "initial entry is outside its mount"))
            parent, key, old = _memorylookup(provider, location; parents=true)
            if value isa AbstractDict || value isa NamedTuple
                entry = old === nothing ? MemoryDirectory() : old
                entry isa MemoryDirectory || throw(FsError(:NotADirectory, location, "initial directory replaces a file"))
                parent === nothing || _memoryplace!(parent, key, entry)
                insert(value, _directorylocation(location))
            else
                parent === nothing && throw(FsError(:IsADirectory, location, "initial file replaces a root"))
                _memoryplace!(parent, key, _memoryfile!(provider, _collectsource(value)))
            end
        end
    end
    lock(provider.guard) do
        insert(provider.initial, base)
        push!(provider.initialized, prefix)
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
        lower, upper = _slicerange((ByteSlice(start, stop),), length(entry.content))
        FsRead(OwnedRead(copy(@view entry.content[lower+1:upper])); version=entry.version)
    end
end

function fswrite(provider::MemoryFileSystem, location::Location, source; mode=nothing, exclusive=false, atomic=false, ifmatch=nothing)
    lock(provider.guard) do
        _memorytarget(provider, location; exclusive, ifmatch)
    end
    content = _collectsource(source)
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
        lookup = try _memoryfind(provider, location) catch error
            force && error isa FsError && error.code === :NotFound || rethrow()
            return
        end
        parent, name, entry = lookup
        parent === nothing && throw(FsError(:PermissionDenied, location, "cannot remove a root"))
        entry isa MemoryDirectory && !recursive && !isempty(entry.children) &&
            throw(FsError(:DirectoryNotEmpty, location, "directory is not empty"))
        delete!(parent.children, name)
        parent.mtime = time()
    end
    nothing
end
function fsrename(provider::MemoryFileSystem, source::Location, destination::Location)
    entry = lock(provider.guard) do
        sourceparent, sourcename, entry = _memoryfind(provider, source)
        targetparent, targetname, previous = _memorylookup(provider, destination)
        sourceparent === nothing && throw(FsError(:PermissionDenied, source, "cannot rename a root"))
        targetparent === nothing && throw(FsError(:PermissionDenied, destination, "cannot replace a root"))
        entry === previous && return nothing
        _contains(source, destination) && throw(FsError(:InvalidPath, destination, "cannot move a directory into itself"))
        endswith(destination.uri.path, "/") && !(entry isa MemoryDirectory) &&
            throw(FsError(:NotADirectory, destination, "destination requires a directory"))
        previous isa MemoryDirectory && entry isa MemoryFile && throw(FsError(:IsADirectory, destination, "target is a directory"))
        previous isa MemoryFile && entry isa MemoryDirectory && throw(FsError(:NotADirectory, destination, "target is a file"))
        previous isa MemoryDirectory && !isempty(previous.children) && throw(FsError(:DirectoryNotEmpty, destination, "target directory is not empty"))
        delete!(sourceparent.children, sourcename)
        sourceparent.mtime = time()
        targetparent.children[targetname] = entry
        targetparent.mtime = time()
        entry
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
        _memorynotifytree!(provider, _resolvepath([name], _directorylocation(location)), child)
    end
end

export MemoryFileSystem
