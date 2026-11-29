_checkversion(value::Nothing) = nothing
_checkversion(value::AbstractString) = nothing
_checkversion(value) = throw(ArgumentError("ifmatch must be a version string"))
function _versionstat(provider::FsProvider, location::Location, expected)
    try
        matchversion(fsstat(provider, location; follow=true), expected, location)
    catch error
        error isa FsError && error.code in (:NotFound, :NotADirectory, :IsADirectory) &&
            throw(FsError(:VersionMismatch, location, "expected versioned file is absent"; cause=error))
        rethrow()
    end
end

nativefirstslice(ranges::Tuple{},promised) = false
nativefirstslice(ranges,promised) = promised.range===:signed ||
    (promised.range===:unsigned && first(ranges).start>=0 && something(first(ranges).stop,0)>=0)
rangesize(::Nothing) = nothing
rangesize(stats::FsStats) = isfile(stats) && stats.size>=0 ? stats.size : nothing
function rangestats(provider,location,ifmatch)
    try
        ifmatch===nothing ? fsstat(provider,location;follow=true) : _versionstat(provider,location,ifmatch)
    catch error
        ifmatch===nothing || rethrow()
        nothing
    end
end
readplan(ranges,firstnative,::Nothing) = firstnative ? (first(ranges),Base.tail(ranges)) : (ByteSlice(0,nothing),ranges)
readplan(ranges,firstnative,size::Int) = (ByteSlice(slicerange(ranges,size)...),())
function readsource(ref,provider,promised,ifmatch,native)
    checked=ifmatch!==nothing && !native ? _versionstat(provider,ref.url,ifmatch) : nothing
    firstnative=nativefirstslice(ref.slices,promised)
    composed=promised.range!==:none && !isempty(ref.slices) && !(firstnative && length(ref.slices)==1)
    query=composed && checked===nothing && (ifmatch===nothing || promised.conditional_stat)
    stats=query ? rangestats(provider,ref.url,ifmatch) : checked
    range,remaining=readplan(ref.slices,firstnative,composed ? rangesize(stats) : nothing)
    version=native ? ifmatch : nothing
    requested=firstnative || (composed && rangesize(stats)!==nothing)
    source=requested ? fsread(provider,ref.url;start=range.start,stop=range.stop,ifmatch=version).stream : fsread(provider,ref.url;ifmatch=version).stream
    foldl(_slicestream,remaining;init=source)
end
function filestream(ref::FileRef; ifmatch=nothing)
    _checkversion(ifmatch)
    provider=requiremount(ref.fs,ref.url).provider
    promised=capabilities(provider)
    native=ifmatch!==nothing && promised.conditional_read
    ifmatch===nothing || native || promised.conditional_stat || throw(FsError(:NotSupported,ref.url,"conditional reads need native checks or versioned stat"))
    try
        FileReadStream(readsource(ref,provider,promised,ifmatch,native),false)
    catch error
        error isa InterruptException && rethrow()
        FileReadStream(error,false)
    end
end
function Base.open(callback::Function,ref::FileRef;kwargs...)
    stream=filestream(ref;kwargs...)
    try
        callback(stream)
    finally
        close(stream)
    end
end
Base.read(ref::FileRef;kwargs...) = open(read,ref;kwargs...)
function Base.read(ref::FileRef, ::Type{String}; ifmatch=nothing)
    bytes = read(ref; ifmatch)
    length(bytes) >= 3 && bytes[1:3] == UInt8[0xef,0xbb,0xbf] && deleteat!(bytes, 1:3)
    decodetext!(bytes)
end
readjson(ref::FileRef; kwargs...) = JSON3.read(read(ref, String; kwargs...))
Base.read(ref::DirEntryRef{<:FileRef},args...;kwargs...) = read(ref.reference,args...;kwargs...)
filestream(ref::DirEntryRef{<:FileRef};kwargs...) = filestream(ref.reference;kwargs...)
slice(ref::DirEntryRef{<:FileRef},args...) = slice(ref.reference,args...)
readjson(ref::DirEntryRef{<:FileRef};kwargs...) = readjson(ref.reference;kwargs...)
Base.read(fs::FileSystem, path; kwargs...) = read(file(fs, path); kwargs...)
Base.read(fs::FileSystem, path, ::Type{String}; kwargs...) = read(file(fs, path), String; kwargs...)

_writesource(value::AbstractString) = Vector{UInt8}(codeunits(value))
_writesource(value::AbstractVector{UInt8}) = copy(value)
_writesource(value::IO) = value
_writesource(value) = value
function _writetarget(fs::FileSystem, mounted::FsMount, location::Location; exclusive=false, atomic=false)
    exclusive || atomic ? canonicalwritetarget(fs,mounted,location) : (mounted,location)
end
function canonicalwritetarget(fs,mounted,location)
    target = try
        fsrealpath(mounted.provider, location; allowmissing=true)
    catch error
        error isa FsError && error.code === :NotSupported || rethrow()
        location
    end
    destination = mountat(fs, target)
    if destination !== mounted && !isempty(mounted.prefix) && !endswith(mounted.prefix, ":")
        base = Location(mounted.prefix)
        canonical = fsrealpath(mounted.provider, base; allowmissing=true)
        if containslocation(canonical, target)
            suffix = string(target)[nextind(string(target),lastindex(_urlkey(canonical))):end]
            target = Location(rstrip(mounted.prefix,'/') * suffix)
            destination = mountat(fs,target)
        end
    end
    destination === mounted || throw(FsError(:CrossesDevices, location, "write follows a link into another mount"))
    mounted, target
end
function optionalstat(provider,location;follow=true)
    try
        fsstat(provider,location;follow)
    catch error
        error isa FsError && error.code === :NotFound || rethrow()
        nothing
    end
end
function temporaryentry(provider,parent,mode)
    candidate=resolvepath(".cordis-"*first(replace(string(uuid4()),"-"=>""),12)*".tmp",parent)
    fswrite(provider,candidate,UInt8[];exclusive=true,mode)
    candidate,fsidentity(provider,candidate)
end
function committedversion(provider,location)
    try
        fsstat(provider,location;follow=true).version
    catch
        nothing
    end
end
retryfilesystem(code) = (state,error)->error isa FsError && error.code===code
function commitreplacement(provider,temporary,location,ifmatch)
    ifmatch===nothing || _versionstat(provider,location,ifmatch)
    fsrename(provider,temporary,location)
end
function _atomicwrite(fs::FileSystem,mounted::FsMount,location::Location,source;mode=nothing,ifmatch=nothing)
    provider=mounted.provider
    capabilities(provider).exclusive || throw(FsError(:NotSupported,location,"atomic fallback needs exclusive creation"))
    previous=optionalstat(provider,location)
    selectedmode=mode===nothing && previous!==nothing ? previous.mode : mode
    parent=directorylocation(_location(URIs.URI(location.uri;path=replace(location.uri.path,r"[^/]+/?$"=>""))))
    temporary,identity=Base.retry(()->temporaryentry(provider,parent,selectedmode);delays=(0.0,),check=retryfilesystem(:AlreadyExists))()
    committed=false
    try
        fswrite(provider,temporary,source;mode=selectedmode)
        identity=fsidentity(provider,temporary)
        Base.retry(()->commitreplacement(provider,temporary,location,ifmatch);delays=(0.02*attempt for attempt in 1:10),check=retryfilesystem(:Busy))()
        committed=true
        FsWrite(committedversion(provider,location))
    finally
        committed || !sameidentity(provider,temporary,identity) || fsremove(provider,temporary;force=true)
    end
end

function Base.write(ref::FileRef, data; mode=nothing, exclusive=false, atomic=false, ifmatch=nothing)
    ref.sliced && throw(ArgumentError("a sliced reference is read-only"))
    _checkversion(ifmatch)
    exclusive && ifmatch !== nothing && throw(ArgumentError("exclusive and ifmatch cannot be combined"))
    mounted = requiremount(ref.fs, ref.url)
    provider = mounted.provider
    promised = capabilities(provider)
    exclusive && !promised.exclusive && throw(FsError(:NotSupported, ref.url, "exclusive creation is not supported"))
    native = ifmatch !== nothing && promised.conditional_write
    ifmatch === nothing || native || promised.conditional_stat ||
        throw(FsError(:NotSupported, ref.url, "conditional writes need native checks or versioned stat"))
    source = _writesource(data)
    mounted, target = _writetarget(ref.fs, mounted, ref.url; exclusive, atomic)
    if atomic && !promised.atomic
        exclusive && throw(FsError(:NotSupported, target, "atomic exclusive fallback is unsupported"))
        _atomicwrite(ref.fs,mounted,target,source;mode,ifmatch)
    else
        ifmatch===nothing || native || _versionstat(provider,target,ifmatch)
        fswrite(provider,target,source;mode,exclusive,atomic,ifmatch=native ? ifmatch : nothing)
    end
end
Base.write(fs::FileSystem, path, data; kwargs...) = write(file(fs, path), data; kwargs...)
Base.write(ref::DirEntryRef{<:FileRef},data;kwargs...) = write(ref.reference,data;kwargs...)

function Base.stat(fs::FileSystem, path; follow=true)
    location = resolve(fs, path)
    fsstat(requiremount(fs, location).provider, location; follow)
end
Base.stat(ref::EntryRef; kwargs...) = stat(ref.fs, ref; kwargs...)
function access(fs::FileSystem, path; mode=nothing)
    mode in (nothing, :write, "write") || throw(ArgumentError("the only access mode is :write"))
    location = resolve(fs, path)
    fsaccess(requiremount(fs, location).provider, location; mode)
end
access(ref::EntryRef; kwargs...) = access(ref.fs, ref; kwargs...)
function exists(fs::FileSystem, path)
    try
        access(fs, path)
        true
    catch error
        error isa FsError && error.code in (:NotFound, :NotADirectory) || rethrow()
        false
    end
end
exists(ref::EntryRef) = exists(ref.fs, ref)
function Base.mkdir(fs::FileSystem, path; recursive=false, mode=0o777)
    location = resolve(fs, path)
    fsmkdir(requiremount(fs, location).provider, location; recursive, mode)
end
Base.mkdir(ref::DirRef; kwargs...) = mkdir(ref.fs, ref; kwargs...)
function Base.readdir(fs::FileSystem, path=".")
    location = directorylocation(resolve(fs, path))
    map(fsreaddir(requiremount(fs, location).provider, location)) do entry
        child = resolvepath([entry.name],location)
        reference = entry.type === :file ? FileRef(fs,child,(),false) : entry.type === :directory ?
            DirRef(fs,directorylocation(child)) : OtherRef(fs,child)
        DirEntryRef(reference,entry.type)
    end
end
Base.readdir(ref::DirRef) = readdir(ref.fs, ref)
Base.readdir(ref::DirEntryRef{DirRef}) = readdir(ref.reference)
struct DirectoryEntries
    reference::DirRef
end
Base.IteratorSize(::Type{DirectoryEntries}) = Base.SizeUnknown()
function Base.iterate(entries::DirectoryEntries)
    items = readdir(entries.reference)
    isempty(items) ? nothing : (first(items),(items,2))
end
Base.iterate(::DirectoryEntries,(items,index)) = index > length(items) ? nothing : (items[index],(items,index+1))
entries(ref::DirRef) = DirectoryEntries(ref)
entries(ref::DirEntryRef{DirRef}) = entries(ref.reference)
function Base.rm(fs::FileSystem, path; recursive=false, force=false)
    location = resolve(fs, path)
    fsremove(requiremount(fs, location).provider, location; recursive, force)
end
Base.rm(ref::EntryRef; kwargs...) = rm(ref.fs, ref; kwargs...)
function Base.mv(fs::FileSystem, source, destination)
    from, to = resolve(fs, source), resolve(fs, destination)
    mounted = requiremount(fs, from)
    mounted === requiremount(fs, to) || throw(FsError(:CrossesDevices, to, "rename requires the same mount"))
    fsrename(mounted.provider, from, to)
end
Base.mv(source::EntryRef, destination) = mv(source.fs, source, destination)
function Base.symlink(fs::FileSystem, target::AbstractString, path; type=nothing)
    location = resolve(fs, path)
    fssymlink(requiremount(fs, location).provider, location, target; type)
end
function Base.readlink(fs::FileSystem, path)
    location = resolve(fs, path)
    fsreadlink(requiremount(fs, location).provider, location)
end
Base.readlink(ref::EntryRef) = readlink(ref.fs, ref)
function Base.realpath(fs::FileSystem, path; allowmissing=false)
    location = resolve(fs, path)
    fsrealpath(requiremount(fs, location).provider, location; allowmissing)
end

function providercopy(provider,source,target;kwargs...)
    try
        fscopy(provider,source,target;kwargs...)
    catch error
        error isa FsError && error.code===:NotSupported || rethrow()
        nothing
    end
end
function Base.cp(fs::FileSystem, source, destination; recursive=false, dereference=false,
                 exclusive=false, atomic=false, mode=nothing, ifmatch=nothing)
    ifmatch === nothing || throw(ArgumentError("copy does not accept ifmatch"))
    from, to = resolve(fs, source), resolve(fs, destination)
    containslocation(from, to) && throw(FsError(:InvalidPath, to, "cannot copy an entry into itself or its descendants"))
    sourcemount, targetmount = requiremount(fs, from), requiremount(fs, to)
    stats = fsstat(sourcemount.provider, from; follow=dereference)
    stats.type !== :file && atomic && throw(FsError(:NotSupported, to, "atomic copying requires a file"))
    result=if sourcemount===targetmount && stats.type===:file
        _,target = _writetarget(fs,targetmount,to;exclusive,atomic)
        providercopy(sourcemount.provider,from,target;recursive,dereference,exclusive,atomic,mode)
    else
        nothing
    end
    result===nothing ? _copyentry(fs,from,to,stats;recursive,dereference,exclusive,atomic,mode) : result
end
Base.cp(source::EntryRef, destination; kwargs...) = cp(source.fs, source, destination; kwargs...)
_copyentry(fs,from,to,stats;kwargs...) = copyentry(Val(stats.type),fs,from,to,stats;kwargs...)
copyentry(kind,fs,from,to,stats;kwargs...) = throw(FsError(:NotSupported,from,"copying special files is unsupported"))
function copydirectory(fs,to,mode)
    try
        mkdir(fs,to;mode)
    catch error
        error isa FsError && error.code===:AlreadyExists || rethrow()
        isdir(stat(fs,to)) || throw(FsError(:NotADirectory,to,"cannot copy a directory onto a non-directory"))
    end
end
function copyentry(::Val{:directory},fs,from,to,stats;recursive,dereference,exclusive,atomic,mode)
    recursive || throw(FsError(:IsADirectory,from,"directory copy needs recursive=true"))
    listing=readdir(fs,from)
    copydirectory(fs,to,something(mode,stats.mode,0o777))
    source,target=directorylocation(from),directorylocation(to)
    foreach(listing) do entry
        cp(fs,resolvepath([entry.name],source),resolvepath([entry.name],target);recursive,dereference,exclusive,atomic=false,mode)
    end
    FsWrite()
end
function copyentry(::Val{:symlink},fs,from,to,stats;recursive,dereference,exclusive,atomic,mode)
    target=readlink(fs,from)
    existing=optionalstat(requiremount(fs,to).provider,to;follow=false)
    existing!==nothing && isdir(existing) && throw(FsError(:IsADirectory,to,"cannot copy a link onto a directory"))
    exclusive || rm(fs,to;force=true)
    symlink(fs,target,to)
    FsWrite()
end
function copyentry(::Val{:file},fs,from,to,stats;recursive,dereference,exclusive,atomic,mode)
    open(file(fs,from)) do source
        # Open and check the source before a target is truncated.
        initial = read(source, 65536)
        write(file(fs, to), Iterators.flatten(((initial,), Iterators.Stateful(StreamChunks(source))));
            mode=mode === nothing ? stats.mode : mode, exclusive, atomic)
    end
end
struct StreamChunks{I<:IO}
    stream::I
end
Base.IteratorSize(::Type{<:StreamChunks}) = Base.SizeUnknown()
Base.iterate(chunks::StreamChunks, state=nothing) = eof(chunks.stream) ? nothing : (read(chunks.stream, 65536), nothing)

export FsError, Location, FsCapabilities, FsProvider, FsStats, FsRead, FsWrite, FsEntry,
       FileSystem, FileRef, DirRef, DirEntryRef, mount, file, directory, resolve, baseurl,
       entryname, entryjson, entries, slice, filestream, readjson, access, exists, localpath,
       capabilities, fsread, fswrite, fsstat, fsaccess, fsmkdir, fsreaddir, fsremove,
       fsrename, fscopy, fssymlink, fsreadlink, fsrealpath, fswatchprovider, fsidentity
