public OwnedRead, RangeRead, readall, materializebytes

"A byte stream that transfers its owned buffer on a complete first read."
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
    complete=stream.offset==0 && count>=length(stream.bytes)
    eof(stream) ? UInt8[] : complete ? takeowned!(stream) : readownedrange!(stream,Int(count))
end
function takeowned!(stream::OwnedRead)
    result=stream.bytes
    stream.bytes=UInt8[]
    result
end
function readownedrange!(stream::OwnedRead,count)
    stop=min(stream.offset+count,length(stream.bytes))
    result=copy(@view stream.bytes[stream.offset+1:stop])
    stream.offset=stop
    result
end
Base.read(stream::OwnedRead) = read(stream,max(length(stream.bytes)-stream.offset,0))
Base.read(stream::OwnedRead,::Type{UInt8}) = isempty(bytes=read(stream,1)) ? throw(EOFError()) : only(bytes)
Base.seek(stream::OwnedRead,position::Integer) = (position >= 0 || throw(ArgumentError("negative seek"));stream.offset=position;stream)
Base.close(stream::OwnedRead) = (stream.closed=true;stream.bytes=UInt8[];nothing)

"A stream that defers an acquisition failure to the first read."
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
    if !stream.closed
        stream.closed=true
        stream.source isa IO && close(stream.source)
    end
    nothing
end

mutable struct RangeRead <: IO
    source::IO
    skip::Int
    remaining::Union{Nothing,Int}
    initialized::Bool
    closed::Bool
end
RangeRead(source::IO,skip::Int,remaining::Union{Nothing,Int}) = RangeRead(source,skip,remaining,false,false)
function seekskip(source,skip)
    try
        seek(source,skip)
        0
    catch error
        error isa InterruptException && rethrow()
        skip
    end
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
    if !stream.initialized
        stream.initialized=true
        skip=stream.skip>0 ? seekskip(stream.source,stream.skip) : 0
        discardbytes!(stream.source,skip)
        stream.skip=0
    end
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


function materializebytes(source)
    result = UInt8[]
    for chunk in source
        chunk isa AbstractVector{UInt8} || throw(ArgumentError("stream chunks must be bytes"))
        append!(result, chunk)
    end
    result
end
materializebytes(source::AbstractVector{UInt8}) = copy(source)
materializebytes(source::AbstractString) = Vector{UInt8}(codeunits(source))
materializebytes(source::IO) = readall(source)

