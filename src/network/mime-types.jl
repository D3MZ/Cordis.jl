const DetectedFileType = NamedTuple{(:ext,:mime),Tuple{String,String}}
FileType(ext, mime) = (; ext=string(ext), mime=string(mime))

abstract type MimeSource end

struct MimeBytes{B<:AbstractVector{UInt8}} <: MimeSource
    bytes::B
end

mutable struct MimeStream{I<:IO} <: MimeSource
    io::I
    offset::Int
    buffer::Vector{UInt8}
    cursor::Int
    ended::Bool
end

MimeStream(io::IO) = MimeStream(io, 0, UInt8[], 1, false)

struct MimeRedirect
    offset::Int
    imprecise::Bool
end

struct MimeMatch
    value::Union{Nothing,DetectedFileType,MimeRedirect}
end

struct MimeProbe{S,B}
    source::S
    base::Int
    sample::B
end

struct MimeRule{P,D}
    predicate::P
    decoder::D
end
