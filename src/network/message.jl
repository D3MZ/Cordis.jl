

public httpoptions, httpheaders, bodybytes, bodytext!, copybody!, encodebody,
       decodeurlcomponent, normalizedurl, decodeurlform, normalizemethod, querystring, requestport
export bytes, blob, formdata
struct HTTPError{R,C} <: Exception
    code::Union{Nothing,Symbol}
    message::String
    response::R
    cause::C
end
HTTPError(code,message;response=nothing,cause=nothing) = HTTPError(code,String(message),response,cause)
Base.showerror(io::IO,error::HTTPError) = print(io,error.message,error.code === nothing ? "" : " ($(error.code))")

struct Blob
    data::Vector{UInt8}
    type::String
end
Blob(data;type="application/octet-stream") = Blob(bodybytes(data),String(type))
struct FilePart
    data::Vector{UInt8}
    type::String
    name::String
end
FilePart(data,name;type="application/octet-stream") = FilePart(bodybytes(data),String(type),String(name))
struct FormData{T}
    entries::T
end
FormData(;kwargs...) = FormData(pairs(kwargs))
struct URLForm{T}
    entries::T
end
URLForm(;kwargs...) = URLForm(pairs(kwargs))

httpentries(::Nothing) = ()
httpentries(options) = pairs(options)
function mergehttpoptions!(result,option)
    for (key,value) in httpentries(option)
        result[Symbol(key)] = value
    end
    result
end
httpoptions(options...) = foldl(mergehttpoptions!,options;init=Dict{Symbol,Any}())
httpheaders(::Nothing) = Dict{String,String}()
httpheaders(headers::AbstractDict) = Dict{String,String}(lowercase(string(key))=>string(value) for (key,value) in pairs(headers))
httpheaders(headers::NamedTuple) = httpheaders(pairs(headers))
httpheaders(headers) = Dict{String,String}(lowercase(string(key))=>string(value) for (key,value) in headers)
bodybytes(::Nothing) = UInt8[]
bodybytes(value::AbstractVector{UInt8}) = Vector{UInt8}(value)
bodybytes(value::AbstractString) = Vector{UInt8}(codeunits(value))
bodybytes(value::Blob) = value.data
bodybytes(value::FilePart) = value.data
bodybytes(value::IO) = read(value)
bodybytes(value) = bodybytes(JSON3.write(value))
bodytext!(data) = bodytext!(bodybytes(data))
function bodytext!(content::Vector{UInt8})
    length(content)>=3 && (content[1],content[2],content[3]) == (0xef,0xbb,0xbf) && deleteat!(content,1:3)
    decodetext!(content)
end
copybody!(destination::IO,source::IO) = copybody!(destination,source,Vector{UInt8}(undef,65536))
copybody!(destination::IO,source::IOBuffer) = write(destination,source)
copybody!(destination::IO,::Nothing) = nothing
function copybody!(destination::IO,source::IO,buffer::AbstractVector{UInt8})
    checkbounds(buffer,1)
    while !eof(source)
        count=readbytes!(source,buffer,length(buffer))
        count==0 && break
        write(destination,view(buffer,1:count))
    end
    nothing
end
copybody!(destination::IO,source::HTTP.Stream{true}) = begin
    while !eof(source)
        write(destination,readavailable(source))
    end
    nothing
end
copybody!(destination::IO,source::HTTP.Form) = begin
    while !eof(source)
        write(destination,read(source,65536))
    end
    nothing
end
copybody!(destination::IO,source) = write(destination,source)
formescape(value) = replace(URIs.escapeuri(string(value)),"%20"=>"+")
querystring(entries) = join((formescape(key)*"="*formescape(value) for (key,value) in entries if value !== nothing),"&")

mutable struct HTTPResponse{B}
    status::Int
    headers::Dict{String,String}
    body::B
    url::String
    config::Dict{Symbol,Any}
    reason::String
    used::Bool
end
HTTPResponse(status=200,body=nothing;headers=nothing,url="",config=nothing,reason="") = HTTPResponse(Int(status),httpheaders(headers),body,String(url),httpoptions(config),String(reason),false)
function bytes(response::HTTPResponse)
    response.used && throw(ArgumentError("response body has already been consumed"))
    response.used = true
    try
        bodybytes(response.body)
    finally
        response.body isa IO && close(response.body)
    end
end
Base.String(response::HTTPResponse) = bodytext!(bytes(response))
Base.close(response::HTTPResponse) = response.body isa IO ? close(response.body) : nothing
blob(response::HTTPResponse) = Blob(bytes(response);type=get(response.headers,"content-type",""))
function decodeurlform(data)
    map(eachsplit(String(data),'&';keepempty=false)) do item
        fields=split(item,'=';limit=2)
        decodefield=value->decodeurlcomponent(replace(value,"+"=>" "))
        decodefield(first(fields))=>decodefield(length(fields)>1 ? last(fields) : "")
    end
end
function decodemultipart(contenttype,data)
    parts=HTTP.parse_multipart_form(contenttype,data)
    parts===nothing && throw(ArgumentError("response is not form data"))
    [part.name=>(part.filename===nothing ? bodytext!(read(part)) : FilePart(read(part),part.filename;type=part.contenttype)) for part in parts]
end
function formdata(response::HTTPResponse)
    formdata(get(response.headers,"content-type",""),bytes(response))
end
function formdata(contenttype::AbstractString,data)
    startswith(lowercase(contenttype),"application/x-www-form-urlencoded") ? decodeurlform(data) : decodemultipart(contenttype,data)
end

function decodeurlcomponent(value)
    occursin(r"%(?![0-9A-Fa-f]{2})",value) && throw(ArgumentError("invalid percent escape"))
    decoded = URIs.unescapeuri(value)
    isvalid(decoded) || throw(ArgumentError("invalid percent-encoded UTF-8"))
    decoded
end
function normalizedurlpath(path)
    path = replace(String(path),r"(?i)%2e"=>".")
    URIs.normpath(path)
end
function normalizedurl(uri::URIs.URI)
    uri.scheme ∈ ("http","https","ws","wss","file") ? URIs.URI(uri;path=normalizedurlpath(uri.path)) : uri
end

encodebody(::Nothing) = nothing,nothing
encodebody(value::AbstractString) = nothing,value
encodebody(value::AbstractVector{UInt8}) = nothing,value
encodebody(value::IO) = nothing,value
encodebody(value::Blob) = value.type,value.data
encodebody(value::FilePart) = value.type,value.data
encodebody(value::URLForm) = "application/x-www-form-urlencoded;charset=UTF-8",querystring(value.entries)
function encodebody(value::FormData)
    form = HTTP.Form([formtext(string(name))=>formvalue(part) for (name,part) in value.entries])
    HTTP.content_type(form),form
end
formtext(value::AbstractString) = replace(value,r"\r?\n|\r"=>"\r\n")
formvalue(value::Blob) = HTTP.Multipart("blob",IOBuffer(value.data),value.type)
formvalue(value::FilePart) = HTTP.Multipart(value.name,IOBuffer(value.data),value.type)
formvalue(value::AbstractString) = formtext(value)
formvalue(value) = value
encodebody(value) = "application/json",JSON3.write(value)
function normalizemethod(value)
    original = string(value)
    normalized = uppercase(original)
    normalized ∈ ("DELETE","GET","HEAD","OPTIONS","POST","PUT") ? normalized : original
end

requestport(uri) = isempty(uri.port) ? (uri.scheme ∈ ("https","wss") ? 443 : 80) : parse(Int,uri.port)
