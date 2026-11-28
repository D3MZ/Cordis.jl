"A dispatched server-sent event. ID and retry survive event boundaries."
struct ServerSentEvent
    event::String
    data::String
    id::String
    retry::Union{Nothing,Float64}
end

"Incremental byte parser; scanning bytes preserves split UTF-8 sequences and CRLF."
mutable struct EventStreamParser
    line::Vector{UInt8}
    skip_lf::Bool
    initial::Bool
    event::String
    data::Vector{String}
    id::String
    retry::Union{Nothing,Float64}
end
EventStreamParser() = EventStreamParser(UInt8[],false,true,"",String[],"",nothing)

# String accepts invalid UTF-8; SSE's TextDecoder replaces each invalid subsequence.
function _utf8replacement(input::Vector{UInt8})
    _decodetext(copy(input))
end
function _sseline!(parser::EventStreamParser, output)
    line = _utf8replacement(parser.line)
    empty!(parser.line)
    if parser.initial
        parser.initial = false
        startswith(line,'\ufeff') && (line = chop(line;head=1,tail=0))
    end
    if isempty(line)
        isempty(parser.data) || push!(output,ServerSentEvent(isempty(parser.event) ? "message" : parser.event,join(parser.data,"\n"),parser.id,parser.retry))
        parser.event = ""
        empty!(parser.data)
        return
    end
    startswith(line,':') && return
    parts = split(line,':';limit=2)
    field = first(parts)
    value = length(parts) == 1 ? "" : String(last(parts))
    startswith(value,' ') && (value = chop(value;head=1,tail=0))
    field == "event" && (parser.event = value)
    field == "data" && push!(parser.data,value)
    field == "id" && !occursin('\0',value) && (parser.id = value)
    field == "retry" && occursin(r"^[0-9]+$",value) && (parser.retry = something(tryparse(Float64,value),Inf))
    nothing
end
function feed!(parser::EventStreamParser, input::AbstractVector{UInt8}, output=ServerSentEvent[])
    for byte in input
        if parser.skip_lf
            parser.skip_lf = false
            byte == 0x0a && continue
        end
        if byte == 0x0d || byte == 0x0a
            _sseline!(parser,output)
            parser.skip_lf = byte == 0x0d
        else
            push!(parser.line,byte)
        end
    end
    output
end
feed!(parser::EventStreamParser, input::AbstractString, output=ServerSentEvent[]) = feed!(parser,codeunits(input),output)

struct EventStream{I}
    io::I
    parser::EventStreamParser
    ready::Vector{ServerSentEvent}
end
eventstream(io::IO) = EventStream(io,EventStreamParser(),ServerSentEvent[])
eventstream(::Nothing) = eventstream(IOBuffer())
eventstream(data::AbstractVector{UInt8}) = eventstream(IOBuffer(data))
Base.IteratorSize(::Type{<:EventStream}) = Base.SizeUnknown()
Base.eltype(::Type{<:EventStream}) = ServerSentEvent
function Base.iterate(stream::EventStream, state=nothing)
    while isempty(stream.ready)
        eof(stream.io) && (close(stream); return nothing)
        feed!(stream.parser,readavailable(stream.io),stream.ready)
    end
    popfirst!(stream.ready),nothing
end
Base.close(stream::EventStream) = close(stream.io)
