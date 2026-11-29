import FileWatching
import JSON3
import URIs

public ishierarchical, decodename, directorylocation, resolvepath, containslocation,
       slicerange, fsinitialize!, matchversion, sameidentity, EntryRef

"""Provider-independent filesystem error. Codes are the symbols used by Cordis."""
struct FsError <: Exception
    code::Symbol
    location::Union{Nothing,String}
    message::String
    cause::Any
end
FsError(code::Symbol, location=nothing, message=String(code); cause=nothing) =
    FsError(code, location === nothing ? nothing : string(location), String(message), cause)
Base.showerror(io::IO, error::FsError) = print(io, error.code, ": ", error.message,
    error.location === nothing ? "" : " (" * error.location * ")")

"""An absolute URI naming a filesystem location; construction does no I/O."""
struct Location
    uri::URIs.URI
    url::String
    Location(uri::URIs.URI,::Val{:raw}) = new(uri,string(uri))
end
Base.string(location::Location) = location.url
Base.show(io::IO, location::Location) = print(io, "Location(", repr(string(location)), ")")
Base.:(==)(left::Location, right::Location) = string(left) == string(right)
Base.hash(location::Location, seed::UInt) = hash(string(location), seed)
ishierarchical(location::Location) = startswith(location.uri.path, "/") || occursin(r"^[^:]+://", string(location))

function decodename(value::AbstractString, location=nothing)
    occursin(r"%(?![0-9a-fA-F]{2})", value) && throw(FsError(:InvalidPath, location, "invalid percent encoding"))
    decoded = URIs.unescapeuri(String(value))
    isvalid(decoded) || throw(FsError(:InvalidPath, location, "invalid UTF-8 in name"))
    decoded
end

function _location(uri::URIs.URI)
    isempty(uri.scheme) && throw(FsError(:InvalidPath, string(uri), "expected an absolute URI"))
    location = Location(uri,Val(:raw))
    if ishierarchical(location)
        (!isempty(uri.query) || !isempty(uri.fragment) || (endswith(string(uri), '?') || endswith(string(uri), '#'))) &&
            throw(FsError(:InvalidPath, location, "locations cannot contain a query or fragment"))
        for segment in split(uri.path, '/')
            occursin(r"%2f"i, segment) && throw(FsError(:InvalidPath, location, "encoded separators are not names"))
            decodename(segment, location)
        end
    end
    location
end

function Location(value::AbstractString)
    try
        uri = URIs.URI(value)
        segments = split(uri.path,'/';keepempty=true)
        path = startswith(uri.path, "/") ? URIs.normpath(join(map(segments) do segment
            decoded = replace(segment,r"%2e"i=>".")
            decoded in (".","..") ? decoded : segment
        end,'/')) : uri.path
        _location(URIs.URI(uri; scheme=lowercase(uri.scheme), path))
    catch error
        error isa FsError && rethrow()
        throw(FsError(:InvalidPath, value, "invalid location"; cause=error))
    end
end
Location(uri::URIs.URI) = _location(uri)
Location(uri::URIs.URI, ::Val{:checked}) = _location(uri)

_encodename(name::AbstractString) = URIs.escapeuri(name, character ->
    isascii(character) && Int(character) > 0x20 && !(character in ('%', '?', '#', '\\')))
_isabsoluteurl(path::AbstractString) = occursin(r"^[a-zA-Z][a-zA-Z\d+.-]+:", path)
_urlkey(location::Location) = rstrip(string(location), '/')
containslocation(parent::Location, child::Location) = _urlkey(child) == _urlkey(parent) ||
    (ishierarchical(parent) && ishierarchical(child) && startswith(_urlkey(child), _urlkey(parent) * "/"))

function directorylocation(location::Location)
    ishierarchical(location) || throw(FsError(:InvalidPath, location, "expected a hierarchical directory"))
    endswith(location.uri.path, "/") ? location :
        _location(URIs.URI(location.uri; path=location.uri.path * "/", query=nothing, fragment=nothing))
end

function pathorigin(::Nothing,path,scheme)
    drive=occursin(r"^[A-Za-z]:/",path)
    prefix=drive ? (scheme=="file" ? "///" : "/") : startswith(path,"/") ? "/" : "./"
    prefix,path
end
pathorigin(network::RegexMatch,path,scheme) = "//"*network[1]*"/",SubString(path,nextind(path,lastindex(network.match)))
function pathreference(path,scheme)
    normalized=replace(String(path),'\\'=>'/')
    prefix,remainder=pathorigin(match(r"^//([^/]+)",normalized),normalized,scheme)
    names=split(remainder,'/';keepempty=true)
    encoded=map(_encodename,filter(name->name ∉ ("","."),names))
    trailing=!isempty(encoded) && last(names) ∈ ("",".","..") ? "/" : ""
    prefix*join(encoded,'/')*trailing
end
function relativefilesystempath(path,base)
    base === nothing && throw(FsError(:InvalidPath, path, "a relative path needs a base URL"))
    ishierarchical(base) || throw(FsError(:InvalidPath, base, "an opaque URL cannot resolve paths"))
    reference=pathreference(path,base.uri.scheme)
    try
        _location(URIs.resolvereference(directorylocation(base).uri, reference))
    catch error
        error isa FsError && rethrow()
        throw(FsError(:InvalidPath, path, "cannot resolve path"; cause=error))
    end
end
resolvepath(path::AbstractString,base::Union{Nothing,Location}) = _isabsoluteurl(path) ? Location(path) : relativefilesystempath(path,base)

function resolvepath(names::Union{AbstractVector{<:AbstractString},Tuple{Vararg{AbstractString}}}, base::Union{Nothing,Location})
    base === nothing && throw(FsError(:InvalidPath, nothing, "literal names need a base URL"))
    all(name -> !isempty(name) && !(name in (".", "..")) && !occursin('/', name), names) ||
        throw(FsError(:InvalidPath, nothing, "expected nonempty literal entry names"))
    ishierarchical(base) || throw(FsError(:InvalidPath, base, "an opaque URL cannot resolve names"))
    _location(URIs.resolvereference(directorylocation(base).uri, "./" * join(_encodename.(names), '/')))
end
resolvepath(location::Location, base) = location
resolvepath(uri::URIs.URI, base) = _location(uri)

"""Provider promises, selected at the I/O boundary rather than in composition code."""
Base.@kwdef struct FsCapabilities
    range::Symbol = :none
    atomic::Bool = false
    exclusive::Bool = false
    conditional_stat::Bool = false
    conditional_read::Bool = false
    conditional_write::Bool = false
end

abstract type FsProvider end
capabilities(::FsProvider) = FsCapabilities()

Base.@kwdef struct FsStats
    type::Symbol
    size::Int = 0
    mtime::Float64 = 0.0
    version::Union{Nothing,String} = nothing
    mode::Union{Nothing,UInt} = nothing
    inode::Union{Nothing,UInt} = nothing
    device::Union{Nothing,UInt} = nothing
end
Base.isfile(stats::FsStats) = stats.type === :file
Base.isdir(stats::FsStats) = stats.type === :directory
Base.islink(stats::FsStats) = stats.type === :symlink

struct FsRead{I<:IO}
    stream::I
    version::Union{Nothing,String}
end
FsRead(stream::IO; version=nothing) = FsRead(stream, version)
struct FsWrite
    version::Union{Nothing,String}
end
FsWrite() = FsWrite(nothing)
struct FsEntry
    name::String
    type::Symbol
end

for operation in (:fsread, :fswrite, :fsstat, :fsaccess, :fsmkdir, :fsreaddir,
                  :fsremove, :fsrename, :fscopy, :fssymlink, :fsreadlink, :fsrealpath, :fswatchprovider)
    @eval $operation(provider::FsProvider, location::Location, args...; kwargs...) =
        throw(FsError(:NotSupported, location, $(string(operation)) * " is not supported by this provider"))
end
fsinitialize!(::FsProvider, prefix::String) = nothing

function matchversion(stats::FsStats, expected::AbstractString, location::Location)
    stats.type === :file && stats.version == expected || throw(FsError(:VersionMismatch, location, "file version differs"))
    stats
end
fsidentity(provider::FsProvider, location::Location) = fsstat(provider, location; follow=false).version
function sameidentity(provider, location, identity)
    identity!==nothing && matchingidentity(provider,location,identity)
end
function matchingidentity(provider,location,identity)
    try
        fsidentity(provider, location) == identity
    catch error
        error isa FsError && error.code === :NotFound || rethrow()
        false
    end
end

public FsMount, mountat, requiremount, mountcontains, onmountchange

struct FsMount
    prefix::String
    provider::FsProvider
end
mutable struct FileSystemState
    mounts::Vector{FsMount}
    changes::Vector{Any}
end
struct FileSystem
    ctx::Context
    state::Base.Lockable{FileSystemState,ReentrantLock}
    base::Union{Nothing,Location}
end

function FileSystem(ctx::Context; baseurl=missing, publish=true)
    native = abspath(pwd())
    Sys.iswindows() && (native = "/" * replace(native,'\\'=>'/'))
    working = _location(URIs.URI(; scheme="file", host="", path=URIs.escapepath(native * "/")))
    base = baseurl === missing ? working : baseurl === nothing ? nothing : directorylocation(resolvepath(baseurl, working))
    fs = FileSystem(ctx, Base.Lockable(FileSystemState(FsMount[], Any[])), base)
    publish && provide(ctx, Symbol("std:fs"), fs)
    fs
end
scoped(fs::FileSystem, ctx::Context) = FileSystem(ctx, fs.state, fs.base)
effect(acquire,fs::FileSystem;label="filesystem") = effect(acquire,fs.ctx;label)

_basevalue(value::NamedTuple) = get(value, :baseurl, get(value, :baseUrl, nothing))
_basevalue(value::AbstractDict) = get(value, :baseurl, get(value, :baseUrl, get(value, "baseUrl", nothing)))
_basevalue(value) = nothing
function baseurl(fs::FileSystem)
    foldl(interceptionchain(fs.ctx, Symbol("std:fs")); init=fs.base) do base, value
        path = _basevalue(value)
        path === nothing ? base : directorylocation(resolvepath(path, base))
    end
end
resolve(fs::FileSystem, path, base=baseurl(fs)) = resolvepath(path, base)

function _prefix(prefix)
    value = string(prefix)
    scheme=occursin(r"^[a-zA-Z][a-zA-Z\d+.-]*:$",value)
    isempty(value) || scheme ? lowercase(value) : string(directorylocation(Location(value)))
end
mountcontains(prefix::AbstractString,location::Location) = endswith(prefix,":") ?
    location.uri.scheme*":"==prefix : startswith(string(location),prefix) || string(location)*"/"==prefix
_matches(mount::FsMount,location::Location) = mountcontains(mount.prefix,location)

longerprefix(::Nothing,mount::FsMount) = mount
longerprefix(previous::FsMount,mount::FsMount) = ncodeunits(mount.prefix)>ncodeunits(previous.prefix) ? mount : previous
function mountat(fs::FileSystem, location::Location)
    lock(fs.state) do state
        foldl(longerprefix,Iterators.filter(mount->_matches(mount,location),state.mounts);init=nothing)
    end
end
function requiremount(fs::FileSystem, location::Location)
    mounted = mountat(fs, location)
    mounted === nothing && throw(FsError(:NoProvider, location, "no provider is mounted"))
    mounted
end

mutable struct MountListener{F}
    callback::F
    active::Bool
end
"Subscribe to completed mount changes; callbacks run outside the registry lock."
function onmountchange(callback,fs::FileSystem)
    listener=MountListener(callback,true)
    lock(fs.state) do state
        push!(state.changes,listener)
    end
    ()->lock(fs.state) do state
        listener.active=false
        filter!(candidate->candidate!==listener,state.changes)
        nothing
    end
end
function notifymountchange!(fs)
    listeners=lock(state->copy(state.changes),fs.state)
    foreach(listener->listener.active && invokecallback(listener.callback),listeners)
    nothing
end

function mount(fs::FileSystem, prefix, provider::FsProvider)
    key = _prefix(prefix)
    mounted = FsMount(key, provider)
    effect(fs.ctx; label="fs.mount") do
        lock(fs.state) do state
            any(item -> item.prefix == key, state.mounts) && throw(ArgumentError("a provider is already mounted at $key"))
            fsinitialize!(provider, key)
            push!(state.mounts, mounted)
        end
        notifymountchange!(fs)
        () -> begin
            lock(fs.state) do state
                filter!(item -> item !== mounted, state.mounts)
            end
            notifymountchange!(fs)
            nothing
        end
    end
end

abstract type EntryRef end
struct FileRef{S<:Tuple} <: EntryRef
    fs::FileSystem
    url::Location
    slices::S
    sliced::Bool
end
struct DirRef <: EntryRef
    fs::FileSystem
    url::Location
end
struct DirEntryRef{R<:EntryRef} <: EntryRef
    reference::R
    type::Symbol
end
struct OtherRef <: EntryRef
    fs::FileSystem
    url::Location
end
Base.getproperty(ref::EntryRef,name::Symbol) = name===:name ? entryname(ref) : getfield(ref,name)
Base.getproperty(ref::DirEntryRef,name::Symbol) = name ∈ (:reference,:type) ? getfield(ref,name) : getproperty(getfield(ref,:reference),name)
file(fs::FileSystem, path) = FileRef(fs, resolve(fs, path), (), false)
directory(fs::FileSystem, path=".") = DirRef(fs, directorylocation(resolve(fs, path)))
file(ref::DirRef, path) = FileRef(ref.fs, resolve(ref.fs, path, ref.url), (), false)
directory(ref::DirRef, path=".") = DirRef(ref.fs, directorylocation(resolve(ref.fs, path, ref.url)))
entryname(ref::EntryRef) = decodename(last(split(rstrip(ref.url.uri.path, '/'), '/')), ref.url)
entryjson(ref::EntryRef) = (url=string(ref.url), name=entryname(ref))
entryjson(ref::DirEntryRef) = (url=string(ref.url), name=entryname(ref), type=String(ref.type))
file(ref::DirEntryRef{DirRef},path) = file(ref.reference,path)
directory(ref::DirEntryRef{DirRef},path=".") = directory(ref.reference,path)
Base.show(io::IO, ref::EntryRef) = print(io, nameof(typeof(ref)), "(", repr(string(ref.url)), ")")
resolve(fs::FileSystem,ref::EntryRef) = ref.url

struct ByteSlice
    start::Int
    stop::Union{Nothing,Int}
end
_byteindex(value::Nothing) = nothing
_byteindex(value::Real) = isnan(value) ? 0 : round(Int, clamp(value, -(2^53-1), 2^53-1), RoundNearest)
slice(ref::FileRef, start::Real=0, stop::Union{Nothing,Real}=nothing) =
    FileRef(ref.fs, ref.url, (ref.slices..., ByteSlice(_byteindex(start), _byteindex(stop))), true)
_bound(value::Int, size::Int) = value < 0 ? max(size + value, 0) : min(value, size)
_bound(::Nothing, size::Int) = size
function slicerange(slices, size::Int)
    foldl(slices; init=(0, size)) do (start, stop), range
        length = stop - start
        lower = _bound(range.start, length)
        upper = max(lower, _bound(range.stop, length))
        (start + lower, start + upper)
    end
end
"The clamped half-open interval selected by one signed byte range."
function slicerange(start,stop,size::Int)
    lower=_bound(Int(start),size)
    lower,max(lower,_bound(stop===nothing ? nothing : Int(stop),size))
end

include("filesystem_streams.jl")
include("filesystem_io.jl")
include("filesystem_publication.jl")
include("filesystem_memory.jl")
include("filesystem_local.jl")
include("filesystem_glob.jl")
include("filesystem_watch.jl")
