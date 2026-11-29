public OwnedRead, RangeRead, readall, materializebytes, readstreambytes!

const _EMPTY_OWNED_BYTES = UInt8[]

mutable struct OwnedRead <: IO
    bytes::Vector{UInt8}
    offset::Int
    closed::Bool
end
OwnedRead(bytes::Vector{UInt8}) = OwnedRead(bytes,0,false)
Base.isopen(stream::OwnedRead) = !stream.closed
Base.eof(stream::OwnedRead) = stream.closed || stream.offset >= length(stream.bytes)
Base.position(stream::OwnedRead) = stream.offset
Base.skip(stream::OwnedRead,count::Integer) = seek(stream,position(stream)+count)
function Base.read(stream::OwnedRead,count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    complete=stream.offset==0 && count>=length(stream.bytes)
    eof(stream) ? UInt8[] : complete ? takeowned!(stream) : readownedrange!(stream,Int(count))
end
function takeowned!(stream::OwnedRead)
    result=stream.bytes
    stream.offset=length(result)
    stream.bytes=_EMPTY_OWNED_BYTES
    result
end
function readownedrange!(stream::OwnedRead,count)
    stop=min(stream.offset+count,length(stream.bytes))
    result=copy(@view stream.bytes[stream.offset+1:stop])
    stream.offset=stop
    result
end
Base.read(stream::OwnedRead) = read(stream,max(length(stream.bytes)-stream.offset,0))
function Base.read(stream::OwnedRead,::Type{UInt8})
    eof(stream) && throw(EOFError())
    stream.offset += 1
    stream.bytes[stream.offset]
end
Base.seek(stream::OwnedRead,position::Integer) = (position >= 0 || throw(ArgumentError("negative seek"));stream.offset=position;stream)
Base.close(stream::OwnedRead) = (stream.closed=true;stream.bytes=_EMPTY_OWNED_BYTES;nothing)

function Base.readbytes!(stream::OwnedRead,bytes::AbstractVector{UInt8},count::Integer=length(bytes);all=true)
    count >= 0 || throw(ArgumentError("negative read length"))
    copied = stream.closed ? 0 : min(Int(count),max(length(stream.bytes)-stream.offset,0))
    copied > length(bytes) && resize!(bytes,copied)
    copyto!(bytes,1,stream.bytes,min(stream.offset,length(stream.bytes))+1,copied)
    stream.offset += copied
    copied
end

mutable struct FileReadStream{S<:Union{IO,Exception}} <: IO
    source::S
    closed::Bool
end
Base.isopen(stream::FileReadStream) = !stream.closed
function _readsource(stream::FileReadStream)
    stream.closed && throw(ArgumentError("stream is closed"))
    streamsource(stream.source)
end
streamsource(source::IO) = source
streamsource(error::Exception) = throw(error)
Base.eof(stream::FileReadStream) = stream.closed || eof(_readsource(stream))
Base.read(stream::FileReadStream, count::Integer) = read(_readsource(stream), count)
Base.read(stream::FileReadStream, ::Type{UInt8}) = read(_readsource(stream), UInt8)
function Base.readbytes!(stream::FileReadStream,bytes::AbstractVector{UInt8},count::Integer=length(bytes);all=true)
    count >= 0 || throw(ArgumentError("negative read length"))
    readstreambytes!(_readsource(stream),bytes,count,all)
end
function readstreambytes!(source::IO,bytes,count,all)
    count >= 0 || throw(ArgumentError("negative read length"))
    count > length(bytes) && resize!(bytes,count)
    copied = 0
    while copied < count
        chunk = read(source,count-copied)
        isempty(chunk) && break
        copyto!(bytes,copied+1,chunk,1,length(chunk))
        copied += length(chunk)
        all || break
    end
    copied
end
readstreambytes!(source::Base.GenericIOBuffer,bytes,count,all) = readbytes!(source,bytes,count)
readstreambytes!(source::Union{OwnedRead,IOStream},bytes,count,all) = readbytes!(source,bytes,count;all)
function Base.close(stream::FileReadStream)
    if !stream.closed
        stream.closed=true
        closestream(stream.source)
    end
    nothing
end

closestream(source::IO) = close(source)
closestream(::Exception) = nothing

mutable struct RangeRead{I<:IO,R<:Union{Nothing,Int}} <: IO
    source::I
    skip::Int
    remaining::R
    closed::Bool
end
RangeRead(source::IO,skip::Int,remaining::Union{Nothing,Int}) = RangeRead(source,skip,remaining,false)
seekskip(source,skip) = skip
function seekskip(source::Union{Base.GenericIOBuffer,OwnedRead},count)
    skip(source,count)
    0
end
function discardbytes!(source,count)
    remaining=count
    while remaining>0 && !eof(source)
        chunk=read(source,min(remaining,65536))
        remaining=isempty(chunk) ? 0 : remaining-length(chunk)
    end
    nothing
end
function _initializerange!(stream::RangeRead)
    skip=stream.skip
    stream.skip=0
    skip>0 && discardbytes!(stream.source,seekskip(stream.source,skip))
    nothing
end
Base.isopen(stream::RangeRead) = !stream.closed
function Base.eof(stream::RangeRead)
    stream.closed || (_initializerange!(stream);stream.remaining===0 || eof(stream.source))
end
function Base.read(stream::RangeRead, count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    eof(stream) ? UInt8[] : readrange!(stream,Int(count))
end
function readrange!(stream,count)
    requested = stream.remaining === nothing ? Int(count) : min(Int(count), stream.remaining)
    bytes = read(stream.source, requested)
    stream.remaining === nothing || (stream.remaining -= length(bytes))
    stream.remaining === 0 && close(stream.source)
    bytes
end
function Base.read(stream::RangeRead, ::Type{UInt8})
    eof(stream) && throw(EOFError())
    value = read(stream.source,UInt8)
    stream.remaining === nothing || (stream.remaining -= 1)
    stream.remaining === 0 && close(stream.source)
    value
end
function Base.readbytes!(stream::RangeRead,bytes::AbstractVector{UInt8},count::Integer=length(bytes);all=true)
    count >= 0 || throw(ArgumentError("negative read length"))
    requested = eof(stream) ? 0 : min(Int(count),something(stream.remaining,count))
    copied = requested == 0 ? 0 : readstreambytes!(stream.source,bytes,requested,all)
    stream.remaining === nothing || (stream.remaining -= copied)
    stream.remaining === 0 && close(stream.source)
    copied
end
readstreambytes!(source::RangeRead,bytes,count,all) = readbytes!(source,bytes,count;all)
Base.close(stream::RangeRead) = (stream.closed = true; close(stream.source); nothing)

mutable struct TailRead{I<:IO,R<:ByteSlice} <: IO
    source::I
    range::R
    pending::Vector{UInt8}
    ready::Vector{UInt8}
    initialized::Bool
    ended::Bool
    closed::Bool
end
function capturetail!(stream)
    stream.initialized=true
    keep=-stream.range.start
    total=0;active=!eof(stream.source)
    while active
        chunk=read(stream.source,65536)
        total+=length(chunk)
        append!(stream.pending,chunk)
        deleteat!(stream.pending,1:max(length(stream.pending)-keep,0))
        active=!isempty(chunk) && !eof(stream.source)
    end
    start,stop=slicerange((stream.range,),total)
    offset=total-length(stream.pending)
    stream.ready=copy(@view stream.pending[max(start-offset+1,1):max(stop-offset,0)])
    empty!(stream.pending)
    stream.ended=true
    close(stream.source)
    nothing
end
function initializetail!(stream)
    if !stream.initialized
        stream.initialized=true
        discardbytes!(stream.source,stream.range.start)
    end
    nothing
end
function finishtail!(stream)
    stream.ended=true
    empty!(stream.pending)
    close(stream.source)
    nothing
end
function advancetail!(stream,count,keep)
    chunk=read(stream.source,min(max(count-length(stream.ready),1),65536))
    append!(stream.pending,chunk)
    available=max(length(stream.pending)-keep,0)
    append!(stream.ready,@view stream.pending[1:available])
    deleteat!(stream.pending,1:available)
    isempty(chunk) && (stream.ended=true)
    nothing
end
function filllookbehind!(stream,count)
    initializetail!(stream)
    keep=-something(stream.range.stop,0)
    while length(stream.ready) < count && !stream.ended
        eof(stream.source) ? finishtail!(stream) : advancetail!(stream,count,keep)
    end
    nothing
end
function _tailfill!(stream::TailRead,count::Int)
    if !stream.closed
        if stream.range.start<0
            stream.initialized || capturetail!(stream)
        else
            filllookbehind!(stream,count)
        end
    end
    nothing
end
Base.isopen(stream::TailRead) = !stream.closed
function Base.eof(stream::TailRead)
    stream.closed || (_tailfill!(stream,1);stream.ended && isempty(stream.ready))
end
function Base.read(stream::TailRead, count::Integer)
    count >= 0 || throw(ArgumentError("negative read length"))
    _tailfill!(stream, Int(count))
    available = min(Int(count), length(stream.ready))
    result = copy(@view stream.ready[1:available])
    deleteat!(stream.ready, 1:available)
    result
end
function Base.read(stream::TailRead, ::Type{UInt8})
    _tailfill!(stream,1)
    isempty(stream.ready) && throw(EOFError())
    popfirst!(stream.ready)
end
Base.close(stream::TailRead) = (stream.closed = true; empty!(stream.pending); empty!(stream.ready); close(stream.source); nothing)

function _slicestream(source::IO, range::ByteSlice)
    range.start < 0 || (range.stop !== nothing && range.stop < 0) ?
        TailRead(source, range, UInt8[], UInt8[], false, false, false) :
        RangeRead(source, range.start, range.stop === nothing ? nothing : max(range.stop - range.start, 0))
end

function readall(stream::IO)
    result=eof(stream) ? UInt8[] : read(stream,65536)
    active=!eof(stream)
    while active
        chunk=read(stream,65536)
        append!(result, chunk)
        active=!isempty(chunk) && !eof(stream)
    end
    result
end
Base.read(stream::FileReadStream) = read(_readsource(stream))
Base.read(stream::Union{RangeRead,TailRead}) = readall(stream)

materializebytes(source) = foldl(append!,source;init=UInt8[])
materializebytes(source::AbstractVector{UInt8}) = copy(source)
materializebytes(source::AbstractString) = Vector{UInt8}(codeunits(source))
materializebytes(source::IO) = readall(source)

