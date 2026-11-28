import FileWatching
import JSON3
import URIs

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
    Location(uri::URIs.URI,::Val{:raw}) = new(uri)
end
Base.string(location::Location) = string(location.uri)
Base.show(io::IO, location::Location) = print(io, "Location(", repr(string(location)), ")")
Base.:(==)(left::Location, right::Location) = string(left) == string(right)
Base.hash(location::Location, seed::UInt) = hash(string(location), seed)
_hierarchical(location::Location) = startswith(location.uri.path, "/") || occursin(r"^[^:]+://", string(location))

function _decodecomponent(value::AbstractString, location=nothing)
    occursin(r"%(?![0-9a-fA-F]{2})", value) && throw(FsError(:InvalidPath, location, "invalid percent encoding"))
    decoded = URIs.unescapeuri(String(value))
    isvalid(decoded) || throw(FsError(:InvalidPath, location, "invalid UTF-8 in name"))
    decoded
end

function _location(uri::URIs.URI)
    isempty(uri.scheme) && throw(FsError(:InvalidPath, string(uri), "expected an absolute URI"))
    location = Location(uri,Val(:raw))
    if _hierarchical(location)
        (!isempty(uri.query) || !isempty(uri.fragment) || (endswith(string(uri), '?') || endswith(string(uri), '#'))) &&
            throw(FsError(:InvalidPath, location, "locations cannot contain a query or fragment"))
        for segment in split(uri.path, '/')
            occursin(r"%2f"i, segment) && throw(FsError(:InvalidPath, location, "encoded separators are not names"))
            _decodecomponent(segment, location)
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
_contains(parent::Location, child::Location) = _urlkey(child) == _urlkey(parent) ||
    (_hierarchical(parent) && _hierarchical(child) && startswith(_urlkey(child), _urlkey(parent) * "/"))

function _directorylocation(location::Location)
    _hierarchical(location) || throw(FsError(:InvalidPath, location, "expected a hierarchical directory"))
    path = endswith(location.uri.path, "/") ? location.uri.path : location.uri.path * "/"
    _location(URIs.URI(location.uri; path, query=nothing, fragment=nothing))
end

function _resolvepath(path::AbstractString, base::Union{Nothing,Location})
    _isabsoluteurl(path) && return Location(path)
    base === nothing && throw(FsError(:InvalidPath, path, "a relative path needs a base URL"))
    _hierarchical(base) || throw(FsError(:InvalidPath, base, "an opaque URL cannot resolve paths"))
    normalized = replace(String(path), '\\' => '/')
    prefix = "./"
    network = match(r"^//([^/]+)", normalized)
    if network !== nothing
        prefix = "//" * network.captures[1] * "/"
        normalized = normalized[nextind(normalized, lastindex(network.match)):end]
    elseif occursin(r"^[A-Za-z]:/", normalized)
        prefix = base.uri.scheme == "file" ? "///" : "/"
    elseif startswith(normalized, "/")
        prefix = "/"
    end
    names = split(normalized, '/'; keepempty=true)
    encoded = [_encodename(name) for name in names if !(name in ("", "."))]
    trailing = !isempty(encoded) && last(names) in ("", ".", "..") ? "/" : ""
    reference = prefix * join(encoded, '/') * trailing
    try
        _location(URIs.resolvereference(_directorylocation(base).uri, reference))
    catch error
        error isa FsError && rethrow()
        throw(FsError(:InvalidPath, path, "cannot resolve path"; cause=error))
    end
end

function _resolvepath(names::Union{AbstractVector{<:AbstractString},Tuple{Vararg{AbstractString}}}, base::Union{Nothing,Location})
    base === nothing && throw(FsError(:InvalidPath, nothing, "literal names need a base URL"))
    all(name -> !isempty(name) && !(name in (".", "..")) && !occursin('/', name), names) ||
        throw(FsError(:InvalidPath, nothing, "expected nonempty literal entry names"))
    _hierarchical(base) || throw(FsError(:InvalidPath, base, "an opaque URL cannot resolve names"))
    _location(URIs.resolvereference(_directorylocation(base).uri, "./" * join(_encodename.(names), '/')))
end
_resolvepath(location::Location, base) = location
_resolvepath(uri::URIs.URI, base) = _location(uri)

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

mutable struct FsMount
    prefix::String
    provider::FsProvider
end
mutable struct FileSystemState
    guard::ReentrantLock
    mounts::Vector{FsMount}
    watchers::Vector{Any}
end
struct FileSystem
    ctx::Context
    state::FileSystemState
    base::Union{Nothing,Location}
end

function FileSystem(ctx::Context; baseurl=missing, publish=true)
    native = abspath(pwd())
    Sys.iswindows() && (native = "/" * replace(native,'\\'=>'/'))
    working = _location(URIs.URI(; scheme="file", host="", path=URIs.escapepath(native * "/")))
    base = baseurl === missing ? working : baseurl === nothing ? nothing : _directorylocation(_resolvepath(baseurl, working))
    fs = FileSystem(ctx, FileSystemState(ReentrantLock(), FsMount[], Any[]), base)
    publish && provide(ctx, Symbol("std:fs"), fs)
    fs
end
scoped(fs::FileSystem, ctx::Context) = FileSystem(ctx, fs.state, fs.base)

_basevalue(value::NamedTuple) = get(value, :baseurl, get(value, :baseUrl, nothing))
_basevalue(value::AbstractDict) = get(value, :baseurl, get(value, :baseUrl, get(value, "baseUrl", nothing)))
_basevalue(value) = nothing
function baseurl(fs::FileSystem)
    foldl(interceptionchain(fs.ctx, Symbol("std:fs")); init=fs.base) do base, value
        path = _basevalue(value)
        path === nothing ? base : _directorylocation(_resolvepath(path, base))
    end
end
resolve(fs::FileSystem, path, base=baseurl(fs)) = _resolvepath(path, base)

function _prefix(prefix)
    value = string(prefix)
    isempty(value) && return value
    occursin(r"^[a-zA-Z][a-zA-Z\d+.-]*:$", value) && return lowercase(value)
    string(_directorylocation(Location(value)))
end
_matches(mount::FsMount, location::Location) = endswith(mount.prefix, ":") ?
    location.uri.scheme * ":" == mount.prefix : startswith(string(location), mount.prefix) || string(location) * "/" == mount.prefix

function _matchmount(fs::FileSystem, location::Location)
    lock(fs.state.guard) do
        result = nothing
        for mounted in fs.state.mounts
            _matches(mounted, location) || continue
            result === nothing || ncodeunits(mounted.prefix) > ncodeunits(result.prefix) || continue
            result = mounted
        end
        result
    end
end
function _route(fs::FileSystem, location::Location)
    mounted = _matchmount(fs, location)
    mounted === nothing && throw(FsError(:NoProvider, location, "no provider is mounted"))
    mounted
end

function mount(fs::FileSystem, prefix, provider::FsProvider)
    key = _prefix(prefix)
    mounted = FsMount(key, provider)
    effect(fs.ctx; label="fs.mount") do
        lock(fs.state.guard) do
            any(item -> item.prefix == key, fs.state.mounts) && throw(ArgumentError("a provider is already mounted at $key"))
            fsinitialize!(provider, key)
            push!(fs.state.mounts, mounted)
        end
        _reroutewatches!(fs)
        () -> begin
            lock(fs.state.guard) do
                filter!(item -> item !== mounted, fs.state.mounts)
            end
            _reroutewatches!(fs)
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
function Base.getproperty(ref::EntryRef,name::Symbol)
    name === :name && return entryname(ref)
    getfield(ref,name)
end
function Base.getproperty(ref::DirEntryRef,name::Symbol)
    name in (:reference,:type) && return getfield(ref,name)
    getproperty(getfield(ref,:reference),name)
end
file(fs::FileSystem, path) = FileRef(fs, resolve(fs, path), (), false)
directory(fs::FileSystem, path=".") = DirRef(fs, _directorylocation(resolve(fs, path)))
file(ref::DirRef, path) = FileRef(ref.fs, resolve(ref.fs, path, ref.url), (), false)
directory(ref::DirRef, path=".") = DirRef(ref.fs, _directorylocation(resolve(ref.fs, path, ref.url)))
entryname(ref::EntryRef) = _decodecomponent(last(split(rstrip(ref.url.uri.path, '/'), '/')), ref.url)
entryjson(ref::EntryRef) = (url=string(ref.url), name=entryname(ref))
entryjson(ref::DirEntryRef) = (url=string(ref.url), name=entryname(ref), type=String(ref.type))
file(ref::DirEntryRef{DirRef},path) = file(ref.reference,path)
directory(ref::DirEntryRef{DirRef},path=".") = directory(ref.reference,path)
Base.show(io::IO, ref::EntryRef) = print(io, nameof(typeof(ref)), "(", repr(string(ref.url)), ")")
_aslocation(fs::FileSystem, ref::EntryRef) = ref.url
_aslocation(fs::FileSystem, path) = resolve(fs, path)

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
function _slicerange(slices, size::Int)
    foldl(slices; init=(0, size)) do (start, stop), range
        length = stop - start
        lower = _bound(range.start, length)
        upper = max(lower, _bound(range.stop, length))
        (start + lower, start + upper)
    end
end

include("filesystem_io.jl")
include("filesystem_memory.jl")
include("filesystem_local.jl")
include("filesystem_watch.jl")
