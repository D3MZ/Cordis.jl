public filelocation, filesystemerror, nativestat, nativeversion, entrypath

struct LocalFileSystem <: FsProvider end
function LocalFileSystem(ctx::Context; prefix="file:")
    provider = LocalFileSystem()
    mount(service(ctx, Symbol("std:fs")), prefix, provider)
    provider
end
capabilities(::LocalFileSystem) = FsCapabilities(; range=:unsigned, exclusive=true,
    conditional_stat=true, conditional_read=true, conditional_write=true)

function localpath(location::Location)
    uri = location.uri
    uri.scheme == "file" || throw(FsError(:InvalidPath, location, "local paths require file URLs"))
    isempty(uri.userinfo) && isempty(uri.port) || throw(FsError(:InvalidPath, location, "file URL cannot contain credentials or port"))
    path = decodename(uri.path, location)
    occursin('\0', path) && throw(FsError(:InvalidPath, location, "path contains NUL"))
    platformpath(Val(Sys.iswindows()),uri,path,location)
end
function platformpath(::Val{true},uri,path,location)
    if uri.host ∈ ("","localhost")
        occursin(r"^/[A-Za-z]:/", path) || throw(FsError(:InvalidPath, location, "expected an absolute drive path"))
        replace(path[2:end],'/' =>'\\')
    else
        "\\\\"*uri.host*replace(path,'/' =>'\\')
    end
end
function platformpath(::Val{false},uri,path,location)
    uri.host in ("", "localhost") || throw(FsError(:InvalidPath, location, "remote file hosts are unsupported on this platform"))
    startswith(path, "/") || throw(FsError(:InvalidPath, location, "expected an absolute path"))
    path
end

function filelocation(path::AbstractString)
    native = abspath(path)
    Sys.iswindows() && (native = replace(native,'\\'=>'/'))
    Sys.iswindows() && !startswith(native, "/") && (native = "/" * native)
    Location(URIs.URI(; scheme="file", host="", path=URIs.escapepath(native)))
end

const _fserrorcodes = Dict(
    Base.UV_ENOENT => :NotFound, Base.UV_EEXIST => :AlreadyExists,
    Base.UV_ENOTDIR => :NotADirectory, Base.UV_EISDIR => :IsADirectory,
    Base.UV_ENOTEMPTY => :DirectoryNotEmpty, Base.UV_EACCES => :PermissionDenied,
    Base.UV_EPERM => :PermissionDenied, Base.UV_EBUSY => :Busy,
    Base.UV_EXDEV => :CrossesDevices, Base.UV_ELOOP => :InvalidPath,
    Base.UV_ENAMETOOLONG => :InvalidPath, Base.UV_EINVAL => :InvalidPath,
    Base.UV_ENOSYS => :NotSupported, Base.UV_ENOTSUP => :NotSupported,
)
filesystemerror(error::FsError,location,operation) = error
localerrorcode(error::Base.IOError) = error.code
localerrorcode(error::SystemError) = -Int32(error.errnum)
localerrorcode(error) = 0
function filesystemerror(error, location, operation)
    code=localerrorcode(error)
    mapped = get(_fserrorcodes, code, :Unknown)
    operation === :readlink && code == Base.UV_EINVAL && (mapped = :NotALink)
    Sys.iswindows() && operation in (:write, :rename, :remove) && code == Base.UV_EPERM && (mapped = :Busy)
    FsError(mapped, location, sprint(showerror, error); cause=error)
end
function _localcall(callback, location, operation)
    try
        callback(localpath(location))
    catch error
        error isa InterruptException && rethrow()
        throw(filesystemerror(error, location, operation))
    end
end
function nativestat(path; follow=true)
    stats = follow ? Base.stat(path) : Base.lstat(path)
    stats.ioerrno == 0 || Base.uv_error("stat", stats.ioerrno)
    stats
end
_localtype(stats) = isfile(stats) ? :file : isdir(stats) ? :directory : islink(stats) ? :symlink : :other
nativeversion(stats) = string(stats.device, '-', stats.inode, '-', reinterpret(UInt64, stats.mtime), '-',
    reinterpret(UInt64, stats.ctime), '-', stats.size)
_localstats(stats) = FsStats(; type=_localtype(stats), size=stats.size, mtime=stats.mtime,
    version=isfile(stats) ? nativeversion(stats) : nothing, mode=stats.mode & 0o7777,
    inode=stats.inode,device=stats.device)
entrypath(path::AbstractString) = something(findlast(!=('/'), path), 0) == 0 ? "/" : String(rstrip(path, Sys.iswindows() ? ('/', '\\') : ('/',)))

function fsstat(::LocalFileSystem, location::Location; follow=true)
    _localcall(location, :stat) do path
        entry = follow ? path : entrypath(path)
        stats = nativestat(entry; follow)
        if (endswith(path, '/') || endswith(path, '\\')) && !isdir(stats)
            followed = islink(stats) ? nativestat(entry) : stats
            isdir(followed) || throw(FsError(:NotADirectory, location, "trailing separator requires a directory"))
        end
        _localstats(stats)
    end
end
fsidentity(::LocalFileSystem, location::Location) = _localcall(location, :stat) do path
    stats = nativestat(entrypath(path); follow=false)
    (stats.device, stats.inode)
end
function fsaccess(::LocalFileSystem, location::Location; mode=nothing)
    _localcall(location, :access) do path
        nativestat(path)
        requested = mode === nothing ? 0 : 2
        result = ccall(:jl_fs_access, Cint, (Cstring, Cint), path, requested)
        result == 0 || Base.uv_error("access", result)
        nothing
    end
end

mutable struct LocalRead{P,R<:Union{Nothing,Int}} <: IO
    handle::Base.Filesystem.File
    location::Location
    poller::P
    remaining::R
    buffered::Vector{UInt8}
    ended::Bool
    closed::Bool
end
Base.isopen(stream::LocalRead) = !stream.closed
function _localread(stream::LocalRead, count::Int)
    stream.closed || count==0 ? UInt8[] : readlocalhandle!(stream,Vector{UInt8}(undef,count))
end
@inline function readlocaldata!(stream,buffer,count)
    received=Base.UV_EAGAIN
    while received==Base.UV_EAGAIN && !stream.closed
        stream.poller === nothing || wait(stream.poller)
        if !stream.closed
            received=ccall(:jl_fs_read,Int32,(Base.OS_HANDLE,Ptr{UInt8},Csize_t),Base.fd(stream.handle),buffer,count)
        end
    end
    received=stream.closed ? 0 : received
    received>=0 || throw(filesystemerror(Base.IOError("read",received),stream.location,:read))
    stream.remaining===nothing || (stream.remaining-=received)
    received==0 && (stream.ended=true)
    received
end
readlocalhandle!(stream,bytes) = resize!(bytes,readlocaldata!(stream,bytes,length(bytes)))
function Base.eof(stream::LocalRead)
    finished=stream.closed || stream.ended || stream.remaining===0
    probe=!finished && isempty(stream.buffered) && stream.remaining===nothing
    probe && (stream.buffered=_localread(stream,1))
    finished || (isempty(stream.buffered) && stream.remaining===nothing)
end
function Base.read(stream::LocalRead, count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    count==0 || stream.closed || stream.ended ? UInt8[] : readlocalrange!(stream,Int(count))
end
function readlocalrange!(stream,count)
    copied = min(count,length(stream.buffered))
    requested = min(count-copied,something(stream.remaining,count))
    if copied == 0
        _localread(stream,requested)
    else
        result = splice!(stream.buffered,1:copied)
        requested > 0 && append!(result,_localread(stream,requested))
        result
    end
end
Base.read(stream::LocalRead) = readall(stream)
function Base.read(stream::LocalRead, ::Type{UInt8})
    eof(stream) && throw(EOFError())
    isempty(stream.buffered) ? readlocalbyte!(stream) : popfirst!(stream.buffered)
end
@inline function readlocalbyte!(stream)
    value = Ref{UInt8}()
    readlocaldata!(stream,value,1) == 1 || throw(EOFError())
    value[]
end
function Base.readbytes!(stream::LocalRead,bytes::Vector{UInt8},count::Integer=length(bytes);all=true)
    count >= 0 || throw(ArgumentError("negative read length"))
    requested = stream.closed || stream.ended ? 0 : Int(count)
    requested > length(bytes) && resize!(bytes,requested)
    copied = min(requested,length(stream.buffered))
    copyto!(bytes,1,stream.buffered,1,copied)
    deleteat!(stream.buffered,1:copied)
    while copied < requested && !stream.closed && !stream.ended && stream.remaining !== 0
        wanted = min(requested-copied,something(stream.remaining,requested))
        received = GC.@preserve bytes readlocaldata!(stream,pointer(bytes,copied+1),wanted)
        copied += received
        all || break
    end
    copied
end
readstreambytes!(source::LocalRead,bytes::Vector{UInt8},count,all) = readbytes!(source,bytes,count;all)
function Base.seek(stream::LocalRead, position::Integer)
    stream.remaining === nothing && throw(ArgumentError("special files are not seekable"))
    seek(stream.handle, position)
    stream.remaining = max(Int(stat(stream.handle).size) - position, 0)
    empty!(stream.buffered)
    stream
end
function Base.close(stream::LocalRead)
    if !stream.closed
        stream.closed=true
        stream.poller===nothing || close(stream.poller)
        close(stream.handle)
        empty!(stream.buffered)
    end
    nothing
end

function fsread(::LocalFileSystem, location::Location; start=0, stop=nothing, ifmatch=nothing)
    _localcall(location, :read) do path
        (endswith(path, '/') || endswith(path, '\\')) && throw(FsError(:IsADirectory, location, "cannot read a directory location"))
        flags = Base.Filesystem.JL_O_RDONLY | (Sys.iswindows() ? 0 : Base.Filesystem.JL_O_NONBLOCK)
        handle = try Base.Filesystem.open(path, flags) catch error
            ifmatch !== nothing && error isa Base.IOError && error.code in (Base.UV_ENOENT, Base.UV_ENXIO) &&
                throw(FsError(:VersionMismatch, location, "expected versioned file is absent"; cause=error))
            rethrow()
        end
        try
            stats = stat(handle)
            ifmatch === nothing || matchversion(_localstats(stats), ifmatch, location)
            isdir(stats) && throw(FsError(:IsADirectory, location, "cannot read a directory"))
            regular = isfile(stats)
            poller = regular || Sys.iswindows() ? nothing : FileWatching.FDWatcher(Base.fd(handle), true, false)
            source = LocalRead(handle, location, poller, regular ? Int(stats.size) : nothing, UInt8[], false, false)
            regular && start > 0 && seek(source,Int(start))
            range = start != 0 || stop !== nothing ? RangeRead(source,regular ? 0 : Int(start),stop===nothing ? nothing : max(Int(stop)-Int(start),0)) : source
            FsRead(range; version=regular ? nativeversion(stats) : nothing)
        catch
            close(handle)
            rethrow()
        end
    end
end

_handlechmod(handle,path,::Nothing) = nothing
function _handlechmod(handle, path, mode)
    if Sys.iswindows()
        chmod(path, mode)
    else
        result = ccall(:fchmod, Cint, (Cint, Cuint), Base.fd(handle), mode)
        Base.systemerror("fchmod", result != 0)
    end
    nothing
end
function _writebody(handle::IO, source::IO)
    while !eof(source)
        bytes = read(source, 65536)
        isempty(bytes) && break
        write(handle, bytes)
    end
end
_writebody(handle::IO, source::AbstractVector{UInt8}) = write(handle, source)
_writebody(handle::IO, source) = foreach(bytes -> write(handle,bytes),source)
function fswrite(provider::LocalFileSystem, location::Location, source; mode=nothing, exclusive=false, atomic=false, ifmatch=nothing)
    atomic && throw(FsError(:NotSupported, location, "atomic local writes compose through staging"))
    _localcall(location, :write) do path
        (endswith(path, '/') || endswith(path, '\\')) && throw(FsError(:IsADirectory, location, "a file target cannot end with a separator"))
        flags = Base.Filesystem.JL_O_WRONLY
        if ifmatch === nothing
            flags |= Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_TRUNC
            exclusive && (flags |= Base.Filesystem.JL_O_EXCL)
        else
            Sys.iswindows() || (flags |= Base.Filesystem.JL_O_NONBLOCK)
        end
        handle = try Base.Filesystem.open(path, flags, something(mode, 0o666)) catch error
            ifmatch !== nothing && error isa Base.IOError && error.code in (Base.UV_ENOENT,Base.UV_ENXIO,Base.UV_EISDIR) &&
                throw(FsError(:VersionMismatch, location, "expected versioned file is absent"; cause=error))
            rethrow()
        end
        identity = let stats=stat(handle); (stats.device,stats.inode) end
        completed = false
        try
            ifmatch === nothing || matchversion(_localstats(stat(handle)), ifmatch, location)
            _handlechmod(handle, path, mode)
            ifmatch === nothing || truncate(handle, 0)
            _writebody(handle, source)
            version = nativeversion(stat(handle))
            completed = true
            FsWrite(version)
        finally
            close(handle)
            if !completed && exclusive && sameidentity(provider, location, identity)
                fsremove(provider, location; force=true)
            end
        end
    end
end

function fsmkdir(::LocalFileSystem, location::Location; recursive=false, mode=0o777)
    _localcall(location, :mkdir) do path
        recursive ? mkpath(path; mode) : mkdir(path; mode)
        nothing
    end
end
function fsreaddir(::LocalFileSystem, location::Location)
    _localcall(location, :readdir) do path
        names = readdir(path; sort=false)
        map(names) do name
            FsEntry(isvalid(name) ? name : decodetext(codeunits(name)), _localtype(nativestat(joinpath(path,name); follow=false)))
        end
    end
end
function fsremove(::LocalFileSystem, location::Location; recursive=false, force=false)
    _localcall(location, :remove) do path
        entry = entrypath(path)
        info = try nativestat(entry; follow=false) catch error
            force && error isa Base.IOError && error.code === Base.UV_ENOENT || rethrow()
            nothing
        end
        info===nothing || (islink(info) ? rm(entry) : rm(entry;recursive,force=false))
        nothing
    end
end
function fsrename(::LocalFileSystem, source::Location, destination::Location)
    _localcall(destination, :rename) do target
        Base.Filesystem.rename(entrypath(localpath(source)), entrypath(target))
        nothing
    end
end
function localcopy!(provider, source, destination, input, target, stats, exclusive, mode)
    flags = Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_TRUNC
    exclusive && (flags |= Base.Filesystem.JL_O_EXCL)
    output = Base.Filesystem.open(target,flags,mode)
    try
        targetstats = stat(output)
        identity = (targetstats.device,targetstats.inode)
        try
            _handlechmod(output,target,mode)
            Base.Filesystem.sendfile(output,input,Int64(0),Int(stats.size))
            FsWrite(nativeversion(stat(output)))
        catch
            close(output)
            exclusive && sameidentity(provider,destination,identity) && fsremove(provider,destination;force=true)
            rethrow()
        end
    finally
        close(output)
    end
end
function fscopy(provider::LocalFileSystem, source::Location, destination::Location;
                recursive=false, dereference=false, exclusive=false, atomic=false, mode=nothing)
    atomic && throw(FsError(:NotSupported,destination,"atomic local copies compose through staging"))
    _localcall(destination,:copy) do target
        input = Base.Filesystem.open(localpath(source),Base.Filesystem.JL_O_RDONLY)
        try
            stats = stat(input)
            isfile(stats) || throw(FsError(isdir(stats) ? :IsADirectory : :NotSupported,source,"native copying requires a regular file"))
            localcopy!(provider,source,destination,input,target,stats,exclusive,something(mode,stats.mode & 0o7777))
        finally
            close(input)
        end
    end
end
function fssymlink(::LocalFileSystem, location::Location, target::AbstractString; type=nothing)
    _localcall(location, :symlink) do path
        if entrypath(path) != path
            nativestat(entrypath(path);follow=false)
            throw(FsError(:AlreadyExists,location,"a trailing separator cannot name a new link"))
        end
        type === nothing ? symlink(target, entrypath(path)) : symlink(target, entrypath(path); dir_target=type in (:directory,"directory"))
        nothing
    end
end
function fsreadlink(::LocalFileSystem, location::Location)
    _localcall(location, :readlink) do path
        if entrypath(path) != path
            isdir(nativestat(entrypath(path))) || throw(FsError(:NotADirectory,location,"trailing separator requires a directory"))
            throw(FsError(:NotALink,location,"trailing separator names the target directory"))
        end
        target = readlink(entrypath(path))
        isvalid(target) || throw(FsError(:InvalidPath, location, "link target is not valid UTF-8"))
        target
    end
end

function _realpathmissing(path::String, remaining::Int=40)
    remaining > 0 || throw(FsError(:InvalidPath, path, "too many symbolic links"))
    if islink(path)
        target=readlink(path)
        _realpathmissing(isabspath(target) ? target : joinpath(dirname(path),target),remaining-1)
    elseif ispath(path)
        realpath(path)
    else
        parent=dirname(path)
        parent==path ? path : joinpath(_realpathmissing(parent,remaining),basename(path))
    end
end
function fsrealpath(::LocalFileSystem, location::Location; allowmissing=false)
    _localcall(location, :realpath) do path
        filelocation(allowmissing ? _realpathmissing(entrypath(path)) : realpath(path))
    end
end

export LocalFileSystem
