"""A stream that defers an acquisition failure to the first read."""
mutable struct OwnedRead <: IO
    bytes::Vector{UInt8}
    offset::Int
    closed::Bool
end
OwnedRead(bytes::Vector{UInt8}) = OwnedRead(bytes,0,false)
Base.isopen(stream::OwnedRead) = !stream.closed
Base.eof(stream::OwnedRead) = stream.closed || stream.offset >= length(stream.bytes)
function Base.read(stream::OwnedRead,count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    eof(stream) && return UInt8[]
    count >= length(stream.bytes) && stream.offset == 0 && return read(stream)
    stop = min(stream.offset+Int(count),length(stream.bytes))
    result = copy(@view stream.bytes[stream.offset+1:stop])
    stream.offset = stop
    result
end
function Base.read(stream::OwnedRead)
    eof(stream) && return UInt8[]
    stream.offset > 0 && return read(stream,length(stream.bytes)-stream.offset)
    result = stream.bytes
    stream.bytes = UInt8[]
    result
end
Base.read(stream::OwnedRead,::Type{UInt8}) = isempty(bytes=read(stream,1)) ? throw(EOFError()) : only(bytes)
Base.seek(stream::OwnedRead,position::Integer) = (position >= 0 || throw(ArgumentError("negative seek"));stream.offset=position;stream)
Base.close(stream::OwnedRead) = (stream.closed=true;stream.bytes=UInt8[];nothing)

mutable struct FileReadStream <: IO
    source::Union{IO,Exception}
    closed::Bool
end
Base.isopen(stream::FileReadStream) = !stream.closed
function _readsource(stream::FileReadStream)
    stream.closed && throw(ArgumentError("stream is closed"))
    stream.source isa Exception && throw(stream.source)
    stream.source
end
Base.eof(stream::FileReadStream) = stream.closed || eof(_readsource(stream))
Base.read(stream::FileReadStream, count::Integer) = read(_readsource(stream), count)
Base.read(stream::FileReadStream, ::Type{UInt8}) = read(_readsource(stream), UInt8)
function Base.readbytes!(stream::FileReadStream,bytes::AbstractVector{UInt8},count::Integer=length(bytes);all=true)
    count>=0 || throw(ArgumentError("negative read length"))
    count>length(bytes) && resize!(bytes,count)
    source=_readsource(stream);copied=0
    while copied<count
        chunk=read(source,count-copied)
        isempty(chunk) && break
        copyto!(bytes,copied+1,chunk,1,length(chunk));copied+=length(chunk)
        all || break
    end
    copied
end
function Base.close(stream::FileReadStream)
    stream.closed && return
    stream.closed = true
    stream.source isa IO && close(stream.source)
    nothing
end

mutable struct RangeRead <: IO
    source::IO
    skip::Int
    remaining::Union{Nothing,Int}
    initialized::Bool
    closed::Bool
end
function _initializerange!(stream::RangeRead)
    stream.initialized && return
    stream.initialized = true
    skip = stream.skip
    if skip > 0
        try
            seek(stream.source, skip)
            skip = 0
        catch error
            error isa InterruptException && rethrow()
        end
    end
    while skip > 0 && !eof(stream.source)
        bytes = read(stream.source, min(skip, 65536))
        isempty(bytes) && break
        skip -= length(bytes)
    end
    stream.skip = 0
    nothing
end
Base.isopen(stream::RangeRead) = !stream.closed
function Base.eof(stream::RangeRead)
    stream.closed && return true
    _initializerange!(stream)
    stream.remaining === 0 || eof(stream.source)
end
function Base.read(stream::RangeRead, count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    eof(stream) && return UInt8[]
    requested = stream.remaining === nothing ? Int(count) : min(Int(count), stream.remaining)
    bytes = read(stream.source, requested)
    stream.remaining === nothing || (stream.remaining -= length(bytes))
    stream.remaining === 0 && close(stream.source)
    bytes
end
Base.read(stream::RangeRead, ::Type{UInt8}) = isempty(bytes = read(stream, 1)) ? throw(EOFError()) : only(bytes)
Base.close(stream::RangeRead) = (stream.closed = true; close(stream.source); nothing)

"""A negative-end slice with bounded look-behind, or a bounded tail capture."""
mutable struct TailRead <: IO
    source::IO
    range::ByteSlice
    pending::Vector{UInt8}
    ready::Vector{UInt8}
    initialized::Bool
    ended::Bool
    closed::Bool
end
function _tailfill!(stream::TailRead, count::Int)
    stream.closed && return
    range = stream.range
    if range.start < 0
        stream.initialized && return
        stream.initialized = true
        keep = -range.start
        total = 0
        while !eof(stream.source)
            chunk = read(stream.source, 65536)
            isempty(chunk) && break
            total += length(chunk)
            append!(stream.pending, chunk)
            length(stream.pending) > keep && deleteat!(stream.pending, 1:length(stream.pending)-keep)
        end
        start, stop = _slicerange((range,), total)
        offset = total - length(stream.pending)
        stream.ready = copy(@view stream.pending[max(start-offset+1, 1):max(stop-offset, 0)])
        empty!(stream.pending)
        stream.ended = true
        close(stream.source)
        return
    end
    if !stream.initialized
        stream.initialized = true
        skip = range.start
        while skip > 0 && !eof(stream.source)
            bytes = read(stream.source, min(skip, 65536))
            isempty(bytes) && break
            skip -= length(bytes)
        end
    end
    keep = -something(range.stop, 0)
    while length(stream.ready) < count && !stream.ended
        if eof(stream.source)
            stream.ended = true
            empty!(stream.pending)
            close(stream.source)
            break
        end
        chunk = read(stream.source, min(max(count - length(stream.ready), 1), 65536))
        append!(stream.pending, chunk)
        available = max(length(stream.pending) - keep, 0)
        append!(stream.ready, @view stream.pending[1:available])
        available > 0 && deleteat!(stream.pending, 1:available)
        isempty(chunk) && (stream.ended = true)
    end
end
Base.isopen(stream::TailRead) = !stream.closed
function Base.eof(stream::TailRead)
    stream.closed && return true
    _tailfill!(stream, 1)
    stream.ended && isempty(stream.ready)
end
function Base.read(stream::TailRead, count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    _tailfill!(stream, Int(count))
    available = min(Int(count), length(stream.ready))
    result = copy(@view stream.ready[1:available])
    available > 0 && deleteat!(stream.ready, 1:available)
    result
end
Base.read(stream::TailRead, ::Type{UInt8}) = isempty(bytes = read(stream, 1)) ? throw(EOFError()) : only(bytes)
Base.close(stream::TailRead) = (stream.closed = true; empty!(stream.pending); empty!(stream.ready); close(stream.source); nothing)

function _slicestream(source::IO, range::ByteSlice)
    range.start < 0 || (range.stop !== nothing && range.stop < 0) ?
        TailRead(source, range, UInt8[], UInt8[], false, false, false) :
        RangeRead(source, range.start, range.stop === nothing ? nothing : max(range.stop - range.start, 0), false, false)
end

function _readall(stream::IO)
    eof(stream) && return UInt8[]
    result = read(stream,65536)
    eof(stream) && return result
    while !eof(stream)
        chunk = read(stream, 65536)
        isempty(chunk) && break
        append!(result, chunk)
    end
    result
end
Base.read(stream::FileReadStream) = read(_readsource(stream))
Base.read(stream::Union{RangeRead,TailRead}) = _readall(stream)

_checkversion(value::Nothing) = nothing
_checkversion(value::AbstractString) = nothing
_checkversion(value) = throw(ArgumentError("ifmatch must be a version string"))
function _matchversion(stats::FsStats, expected::AbstractString, location::Location)
    stats.type === :file && stats.version == expected || throw(FsError(:VersionMismatch, location, "file version differs"))
    stats
end
function _versionstat(provider::FsProvider, location::Location, expected)
    try
        _matchversion(fsstat(provider, location; follow=true), expected, location)
    catch error
        error isa FsError && error.code in (:NotFound, :NotADirectory, :IsADirectory) &&
            throw(FsError(:VersionMismatch, location, "expected versioned file is absent"; cause=error))
        rethrow()
    end
end

function filestream(ref::FileRef; ifmatch=nothing)
    _checkversion(ifmatch)
    mounted = _route(ref.fs, ref.url)
    provider = mounted.provider
    promised = capabilities(provider)
    native = ifmatch !== nothing && promised.conditional_read
    ifmatch === nothing || native || promised.conditional_stat ||
        throw(FsError(:NotSupported, ref.url, "conditional reads need native checks or versioned stat"))
    try
        checked = ifmatch !== nothing && !native ? _versionstat(provider, ref.url, ifmatch) : nothing
        ranges = ref.slices
        firstnative = !isempty(ranges) && (promised.range === :signed ||
            (promised.range === :unsigned && first(ranges).start >= 0 && something(first(ranges).stop, 0) >= 0))
        if promised.range !== :none && !isempty(ranges)
            if firstnative && length(ranges) == 1
                range = first(ranges)
                return FileReadStream(fsread(provider, ref.url; start=range.start, stop=range.stop, ifmatch=native ? ifmatch : nothing).stream, false)
            end
            stats = checked
            if stats === nothing && (ifmatch === nothing || promised.conditional_stat)
                stats = try
                    ifmatch === nothing ? fsstat(provider, ref.url; follow=true) : _versionstat(provider, ref.url, ifmatch)
                catch error
                    ifmatch === nothing || rethrow()
                    nothing
                end
            end
            if stats !== nothing && stats.type === :file && stats.size >= 0
                start, stop = _slicerange(ranges, stats.size)
                return FileReadStream(fsread(provider, ref.url; start, stop, ifmatch=native ? ifmatch : nothing).stream, false)
            end
        end
        if firstnative
            range = first(ranges)
            source = fsread(provider, ref.url; start=range.start, stop=range.stop, ifmatch=native ? ifmatch : nothing).stream
            ranges = Base.tail(ranges)
        else
            source = fsread(provider, ref.url; ifmatch=native ? ifmatch : nothing).stream
        end
        FileReadStream(foldl(_slicestream, ranges; init=source), false)
    catch error
        error isa InterruptException && rethrow()
        FileReadStream(error, false)
    end
end

function Base.read(ref::FileRef; ifmatch=nothing)
    stream = filestream(ref; ifmatch)
    try
        read(stream)
    finally
        close(stream)
    end
end
function Base.read(ref::FileRef, ::Type{String}; ifmatch=nothing)
    bytes = read(ref; ifmatch)
    length(bytes) >= 3 && bytes[1:3] == UInt8[0xef,0xbb,0xbf] && deleteat!(bytes, 1:3)
    _decodetext(bytes)
end
function _decodetext(bytes::AbstractVector{UInt8})
    text = String(bytes isa Vector{UInt8} ? bytes : Vector{UInt8}(bytes))
    isvalid(text) && return text
    bytes = codeunits(text)
    output = IOBuffer()
    index = 1
    while index <= length(bytes)
        leading = bytes[index]
        if leading < 0x80
            write(output,leading);index+=1;continue
        end
        count, lower, upper = leading in 0xc2:0xdf ? (2,0x80,0xbf) : leading == 0xe0 ? (3,0xa0,0xbf) :
            leading in 0xe1:0xec || leading in 0xee:0xef ? (3,0x80,0xbf) : leading == 0xed ? (3,0x80,0x9f) :
            leading == 0xf0 ? (4,0x90,0xbf) : leading in 0xf1:0xf3 ? (4,0x80,0xbf) : leading == 0xf4 ? (4,0x80,0x8f) : (1,0x00,0x00)
        consumed = 1
        while consumed < count && index+consumed <= length(bytes)
            byte = bytes[index+consumed]
            (consumed == 1 ? lower <= byte <= upper : 0x80 <= byte <= 0xbf) || break
            consumed += 1
        end
        count > 1 && consumed == count ? write(output,@view(bytes[index:index+count-1])) : print(output,'\ufffd')
        index += consumed
    end
    String(take!(output))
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
function _collectsource(source)
    result = UInt8[]
    for chunk in source
        chunk isa AbstractVector{UInt8} || throw(ArgumentError("stream chunks must be bytes"))
        append!(result, chunk)
    end
    result
end
_collectsource(source::AbstractVector{UInt8}) = copy(source)
_collectsource(source::AbstractString) = Vector{UInt8}(codeunits(source))
_collectsource(source::IO) = _readall(source)

fsidentity(provider::FsProvider, location::Location) = fsstat(provider, location; follow=false).version
function _sameidentity(provider, location, identity)
    identity === nothing && return false
    try
        fsidentity(provider, location) == identity
    catch error
        error isa FsError && error.code === :NotFound || rethrow()
        false
    end
end
function _writetarget(fs::FileSystem, mounted::FsMount, location::Location; exclusive=false, atomic=false)
    (exclusive || atomic) || return (mounted, location)
    target = try
        fsrealpath(mounted.provider, location; allowmissing=true)
    catch error
        error isa FsError && error.code === :NotSupported || rethrow()
        location
    end
    destination = _matchmount(fs, target)
    if destination !== mounted && !isempty(mounted.prefix) && !endswith(mounted.prefix, ":")
        base = Location(mounted.prefix)
        canonical = fsrealpath(mounted.provider, base; allowmissing=true)
        if _contains(canonical, target)
            suffix = string(target)[nextind(string(target),lastindex(_urlkey(canonical))):end]
            target = Location(rstrip(mounted.prefix,'/') * suffix)
            destination = _matchmount(fs,target)
        end
    end
    destination === mounted || throw(FsError(:CrossesDevices, location, "write follows a link into another mount"))
    mounted, target
end

function _atomicwrite(fs::FileSystem, mounted::FsMount, location::Location, source; mode=nothing, ifmatch=nothing)
    provider = mounted.provider
    promised = capabilities(provider)
    promised.exclusive || throw(FsError(:NotSupported, location, "atomic fallback needs exclusive creation"))
    previous = try fsstat(provider, location; follow=true) catch error
        error isa FsError && error.code === :NotFound || rethrow()
        nothing
    end
    selectedmode = mode === nothing && previous !== nothing ? previous.mode : mode
    parent = _directorylocation(_location(URIs.URI(location.uri; path=replace(location.uri.path, r"[^/]+/?$" => ""))))
    temporary = nothing
    identity = nothing
    for attempt in 1:2
        candidate = _resolvepath(".cordis-" * first(replace(string(uuid4()), "-" => ""), 12) * ".tmp", parent)
        try
            fswrite(provider, candidate, UInt8[]; exclusive=true, mode=selectedmode)
            temporary = candidate
            identity = fsidentity(provider, candidate)
            break
        catch error
            error isa FsError && error.code === :AlreadyExists && attempt == 1 || rethrow()
        end
    end
    try
        fswrite(provider, temporary, source; mode=selectedmode)
        identity = fsidentity(provider, temporary)
        for attempt in 1:11
            ifmatch === nothing || _versionstat(provider, location, ifmatch)
            try
                fsrename(provider, temporary, location)
                temporary = nothing
                return FsWrite(try fsstat(provider, location; follow=true).version catch; nothing end)
            catch error
                error isa FsError && error.code === :Busy && attempt <= 10 || rethrow()
                sleep(0.02 * attempt)
            end
        end
    finally
        temporary === nothing || !_sameidentity(provider, temporary, identity) || fsremove(provider, temporary; force=true)
    end
end

function Base.write(ref::FileRef, data; mode=nothing, exclusive=false, atomic=false, ifmatch=nothing)
    ref.sliced && throw(ArgumentError("a sliced reference is read-only"))
    _checkversion(ifmatch)
    exclusive && ifmatch !== nothing && throw(ArgumentError("exclusive and ifmatch cannot be combined"))
    mounted = _route(ref.fs, ref.url)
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
        return _atomicwrite(ref.fs, mounted, target, source; mode, ifmatch)
    end
    ifmatch === nothing || native || _versionstat(provider, target, ifmatch)
    fswrite(provider, target, source; mode, exclusive, atomic, ifmatch=native ? ifmatch : nothing)
end
Base.write(fs::FileSystem, path, data; kwargs...) = write(file(fs, path), data; kwargs...)
Base.write(ref::DirEntryRef{<:FileRef},data;kwargs...) = write(ref.reference,data;kwargs...)

function Base.stat(fs::FileSystem, path; follow=true)
    location = _aslocation(fs, path)
    fsstat(_route(fs, location).provider, location; follow)
end
Base.stat(ref::EntryRef; kwargs...) = stat(ref.fs, ref; kwargs...)
function access(fs::FileSystem, path; mode=nothing)
    mode in (nothing, :write, "write") || throw(ArgumentError("the only access mode is :write"))
    location = _aslocation(fs, path)
    fsaccess(_route(fs, location).provider, location; mode)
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
    location = _aslocation(fs, path)
    fsmkdir(_route(fs, location).provider, location; recursive, mode)
end
Base.mkdir(ref::DirRef; kwargs...) = mkdir(ref.fs, ref; kwargs...)
function Base.readdir(fs::FileSystem, path=".")
    location = _directorylocation(_aslocation(fs, path))
    map(fsreaddir(_route(fs, location).provider, location)) do entry
        child = _resolvepath([entry.name],location)
        reference = entry.type === :file ? FileRef(fs,child,(),false) : entry.type === :directory ?
            DirRef(fs,_directorylocation(child)) : OtherRef(fs,child)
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
    location = _aslocation(fs, path)
    fsremove(_route(fs, location).provider, location; recursive, force)
end
Base.rm(ref::EntryRef; kwargs...) = rm(ref.fs, ref; kwargs...)
function Base.mv(fs::FileSystem, source, destination)
    from, to = _aslocation(fs, source), _aslocation(fs, destination)
    mounted = _route(fs, from)
    mounted === _route(fs, to) || throw(FsError(:CrossesDevices, to, "rename requires the same mount"))
    fsrename(mounted.provider, from, to)
end
Base.mv(source::EntryRef, destination) = mv(source.fs, source, destination)
function Base.symlink(fs::FileSystem, target::AbstractString, path; type=nothing)
    location = _aslocation(fs, path)
    fssymlink(_route(fs, location).provider, location, target; type)
end
function Base.readlink(fs::FileSystem, path)
    location = _aslocation(fs, path)
    fsreadlink(_route(fs, location).provider, location)
end
Base.readlink(ref::EntryRef) = readlink(ref.fs, ref)
function Base.realpath(fs::FileSystem, path; allowmissing=false)
    location = _aslocation(fs, path)
    fsrealpath(_route(fs, location).provider, location; allowmissing)
end

function Base.cp(fs::FileSystem, source, destination; recursive=false, dereference=false,
                 exclusive=false, atomic=false, mode=nothing, ifmatch=nothing)
    ifmatch === nothing || throw(ArgumentError("copy does not accept ifmatch"))
    from, to = _aslocation(fs, source), _aslocation(fs, destination)
    _contains(from, to) && throw(FsError(:InvalidPath, to, "cannot copy an entry into itself or its descendants"))
    sourcemount, targetmount = _route(fs, from), _route(fs, to)
    stats = fsstat(sourcemount.provider, from; follow=dereference)
    stats.type !== :file && atomic && throw(FsError(:NotSupported, to, "atomic copying requires a file"))
    if sourcemount === targetmount && stats.type === :file
        _,target = _writetarget(fs,targetmount,to;exclusive,atomic)
        try
            return fscopy(sourcemount.provider, from, target; recursive, dereference, exclusive, atomic, mode)
        catch error
            error isa FsError && error.code === :NotSupported || rethrow()
        end
    end
    _copyentry(fs, from, to, stats; recursive, dereference, exclusive, atomic, mode)
end
Base.cp(source::EntryRef, destination; kwargs...) = cp(source.fs, source, destination; kwargs...)
function _copyentry(fs, from, to, stats; recursive, dereference, exclusive, atomic, mode)
    if stats.type === :directory
        recursive || throw(FsError(:IsADirectory, from, "directory copy needs recursive=true"))
        listing = readdir(fs, from)
        try
            mkdir(fs, to; mode=something(mode, stats.mode, 0o777))
        catch error
            error isa FsError && error.code === :AlreadyExists || rethrow()
            stat(fs,to).type === :directory || throw(FsError(:NotADirectory,to,"cannot copy a directory onto a non-directory"))
        end
        for entry in listing
            cp(fs, _resolvepath([entry.name], _directorylocation(from)), _resolvepath([entry.name], _directorylocation(to));
                recursive, dereference, exclusive, atomic=false, mode)
        end
        return FsWrite()
    elseif stats.type === :symlink
        target = readlink(fs, from)
        existing = try stat(fs,to;follow=false) catch error
            error isa FsError && error.code === :NotFound || rethrow()
            nothing
        end
        existing !== nothing && existing.type === :directory && throw(FsError(:IsADirectory,to,"cannot copy a link onto a directory"))
        if !exclusive
            try rm(fs, to) catch error
                error isa FsError && error.code === :NotFound || rethrow()
            end
        end
        symlink(fs, target, to)
        return FsWrite()
    elseif stats.type !== :file
        throw(FsError(:NotSupported, from, "copying special files is unsupported"))
    end
    source = filestream(file(fs, from))
    try
        # Open and check the source before a target is truncated.
        initial = read(source, 65536)
        write(file(fs, to), Iterators.flatten(((initial,), Iterators.Stateful(StreamChunks(source))));
            mode=mode === nothing ? stats.mode : mode, exclusive, atomic)
    finally
        close(source)
    end
end
struct StreamChunks{I<:IO}
    stream::I
end
Base.IteratorSize(::Type{<:StreamChunks}) = Base.SizeUnknown()
Base.iterate(chunks::StreamChunks, state=nothing) = eof(chunks.stream) ? nothing : (read(chunks.stream, 65536), nothing)

export FsError, Location, FsCapabilities, FsProvider, FsStats, FsRead, FsWrite, FsEntry,
       FileSystem, FileRef, DirRef, DirEntryRef, mount, file, directory, resolve, baseurl,
       entryname, entryjson, entries, slice, filestream, readjson, access, exists,
       capabilities, fsread, fswrite, fsstat, fsaccess, fsmkdir, fsreaddir, fsremove,
       fsrename, fscopy, fssymlink, fsreadlink, fsrealpath, fswatchprovider, fsidentity
