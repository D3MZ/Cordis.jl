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

function ssefield(line)
    separator=findfirst(==(':'),line)
    name=separator===nothing ? line : SubString(line,1,prevind(line,separator))
    content=separator===nothing ? "" : SubString(line,nextind(line,separator))
    value=startswith(content,' ') ? SubString(content,nextind(content,1)) : content
    name,value
end
function dispatchsse!(parser,output)
    isempty(parser.data) || push!(output,ServerSentEvent(isempty(parser.event) ? "message" : parser.event,join(parser.data,"\n"),parser.id,parser.retry))
    parser.event=""
    empty!(parser.data)
    nothing
end
function applyssefield!(parser,name,value)
    name=="event" && (parser.event=value)
    name=="data" && push!(parser.data,value)
    name=="id" && !occursin('\0',value) && (parser.id=value)
    name=="retry" && occursin(r"^[0-9]+$",value) && (parser.retry=something(tryparse(Float64,value),Inf))
    nothing
end
function _sseline!(parser::EventStreamParser, output)
    decoded=decodetext(parser.line)
    line=parser.initial && startswith(decoded,'\ufeff') ? SubString(decoded,nextind(decoded,1)) : decoded
    parser.initial=false
    empty!(parser.line)
    isempty(line) ? dispatchsse!(parser,output) : applyssefield!(parser,ssefield(line)...)
    nothing
end
function feed!(parser::EventStreamParser, input::AbstractVector{UInt8}, output=ServerSentEvent[])
    for byte in input
        skipped=parser.skip_lf && byte==0x0a
        parser.skip_lf=byte==0x0d
        if !skipped
            byte ∈ (0x0d,0x0a) ? _sseline!(parser,output) : push!(parser.line,byte)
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
    while isempty(stream.ready) && !eof(stream.io)
        feed!(stream.parser,readavailable(stream.io),stream.ready)
    end
    isempty(stream.ready) ? (close(stream);nothing) : (popfirst!(stream.ready),nothing)
end
Base.close(stream::EventStream) = close(stream.io)
