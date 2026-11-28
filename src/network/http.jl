struct HTTPError <: Exception
    code::Union{Nothing,Symbol}
    message::String
    response::Any
    cause::Any
end
HTTPError(code,message;response=nothing,cause=nothing) = HTTPError(code,String(message),response,cause)
Base.showerror(io::IO,error::HTTPError) = print(io,error.message,error.code === nothing ? "" : " ($(error.code))")

mutable struct AbortSignal
    aborted::Bool
    reason::Any
    callbacks::Vector{Any}
end
AbortSignal() = AbortSignal(false,nothing,Any[])
function abort!(signal::AbortSignal,reason=HTTPError(:ABORTED,"request aborted"))
    signal.aborted && return signal
    signal.aborted = true
    signal.reason = reason
    foreach(callback->callback(reason),copy(signal.callbacks))
    empty!(signal.callbacks)
    signal
end

struct Blob
    data::Vector{UInt8}
    type::String
end
Blob(data;type="application/octet-stream") = Blob(_bodybytes(data),String(type))
struct FilePart
    data::Vector{UInt8}
    type::String
    name::String
end
FilePart(data,name;type="application/octet-stream") = FilePart(_bodybytes(data),String(type),String(name))
struct FormData{T}
    entries::T
end
FormData(;kwargs...) = FormData(collect(pairs(kwargs)))
struct URLForm{T}
    entries::T
end
URLForm(;kwargs...) = URLForm(collect(pairs(kwargs)))

_options(::Nothing) = Dict{Symbol,Any}()
_options(options) = Dict{Symbol,Any}(Symbol(key)=>value for (key,value) in pairs(options))
_headers(::Nothing) = Dict{String,String}()
_headers(headers::AbstractDict) = Dict{String,String}(lowercase(string(key))=>string(value) for (key,value) in pairs(headers))
_headers(headers::NamedTuple) = _headers(pairs(headers))
_headers(headers) = Dict{String,String}(lowercase(string(key))=>string(value) for (key,value) in headers)
_bodybytes(::Nothing) = UInt8[]
_bodybytes(value::AbstractVector{UInt8}) = Vector{UInt8}(value)
_bodybytes(value::AbstractString) = Vector{UInt8}(codeunits(value))
_bodybytes(value::Blob) = value.data
_bodybytes(value::FilePart) = value.data
_bodybytes(value::IO) = read(value)
_bodybytes(value) = _bodybytes(JSON3.write(value))
_webtext(data) = _webtext(_bodybytes(data))
function _webtext(content::Vector{UInt8})
    length(content)>=3 && view(content,1:3)==UInt8[0xef,0xbb,0xbf] && deleteat!(content,1:3)
    _decodetext(content)
end
function _copybody(destination::IO,source::IO)
    buffer = Vector{UInt8}(undef,65536)
    while !eof(source)
        count=readbytes!(source,buffer,length(buffer))
        count==0 && break
        write(destination,view(buffer,1:count))
    end
    nothing
end
_copybody(destination::IO,source::HTTP.Stream{true}) = begin
    while !eof(source)
        write(destination,readavailable(source))
    end
    nothing
end
_copybody(destination::IO,source::HTTP.Form) = begin
    while !eof(source)
        write(destination,read(source,65536))
    end
    nothing
end
_copybody(destination::IO,source) = write(destination,source)
_formescape(value) = replace(URIs.escapeuri(string(value)),"%20"=>"+")
_querystring(entries) = join((_formescape(key)*"="*_formescape(value) for (key,value) in entries if value !== nothing),"&")
_string(value::Bool) = value ? "true" : "false"
_string(value) = string(value)

"Raw response. Its body is an owned IO stream for native network requests."
mutable struct HTTPResponse
    status::Int
    headers::Dict{String,String}
    body::Any
    url::String
    config::Dict{Symbol,Any}
    reason::String
    used::Bool
end
HTTPResponse(status=200,body=nothing;headers=nothing,url="",config=nothing,reason="") = HTTPResponse(status,_headers(headers),body,String(url),_options(config),String(reason),false)
function bytes(response::HTTPResponse)
    response.used && throw(ArgumentError("response body has already been consumed"))
    response.used = true
    try
        _bodybytes(response.body)
    finally
        response.body isa IO && close(response.body)
    end
end
Base.String(response::HTTPResponse) = _webtext(bytes(response))
Base.close(response::HTTPResponse) = response.body isa IO ? close(response.body) : nothing
blob(response::HTTPResponse) = Blob(bytes(response);type=get(response.headers,"content-type",""))
function formdata(response::HTTPResponse)
    contenttype = get(response.headers,"content-type","")
    data = bytes(response)
    if startswith(lowercase(contenttype),"application/x-www-form-urlencoded")
        return map(filter(!isempty,split(String(data),'&'))) do item
            fields = split(item,'=';limit=2)
            _percentdecode(replace(first(fields),"+"=>" ")) => _percentdecode(replace(length(fields)>1 ? last(fields) : "","+"=>" "))
        end
    end
    parts = HTTP.parse_multipart_form(contenttype,data)
    parts === nothing && throw(ArgumentError("response is not form data"))
    [part.name=>(part.filename===nothing ? _webtext(read(part)) : FilePart(read(part),part.filename;type=part.contenttype)) for part in parts]
end

struct NativeHTTPTransport end
struct HTTPClient{T}
    ctx::Context
    config::Dict{Symbol,Any}
    decoders::Dict{Symbol,Any}
    proxies::Dict{Symbol,Any}
    transport::T
end
function HTTPClient(context::Context;transport=NativeHTTPTransport(),kwargs...)
    client = HTTPClient(context,_options(kwargs),Dict{Symbol,Any}(),Dict{Symbol,Any}(),transport)
    provide(context,"std:http",client)
    for (name,callback) in (
        :json => (response->JSON3.read(String(response))),
        :text => String,
        :arraybuffer => bytes,
        :bytes => bytes,
        :blob => blob,
        :formdata => formdata,
        :stream => (response->response.body isa IO ? response.body : IOBuffer(_bodybytes(response.body))),
        Symbol("event-stream") => (response->eventstream(response.body isa IO ? response.body : _bodybytes(response.body))),
        :headers => (response->(close(response);response.headers)),
    )
        decoder(client,name,callback)
    end
    proxyfactory(client,(:http,:https),identity)
    client
end
HTTPClient(context::Context,config;transport=NativeHTTPTransport()) = HTTPClient(context;transport,_options(config)...)
scoped(client::HTTPClient,context::Context) = HTTPClient(context,client.config,client.decoders,client.proxies,client.transport)
function resolveconfig(client::HTTPClient,options=nothing)
    merge(client.config,_options(interception(client.ctx,"std:http")),_options(options))
end
function extend(client::HTTPClient,options=nothing;kwargs...)
    source = merge(_options(options),_options(kwargs))
    config = merge(client.config,source)
    config[:headers] = merge(_headers(get(client.config,:headers,nothing)),_headers(get(source,:headers,nothing)))
    HTTPClient(client.ctx,config,client.decoders,client.proxies,client.transport)
end
function decoder(client::HTTPClient,name,callback)
    effect(client.ctx;label="http.decoder($name)") do
        client.decoders[Symbol(name)] = callback
        ()->delete!(client.decoders,Symbol(name))
    end
end
function proxyfactory(client::HTTPClient,names,callback)
    names = names isa Union{Symbol,AbstractString} ? (names,) : names
    effect(client.ctx;label="http.proxy") do
        foreach(name->setindex!(client.proxies,callback,Symbol(name)),names)
        ()->foreach(name->delete!(client.proxies,Symbol(name)),names)
    end
end

function _percentdecode(value)
    occursin(r"%(?![0-9A-Fa-f]{2})",value) && throw(ArgumentError("invalid percent escape"))
    decoded = URIs.unescapeuri(value)
    isvalid(decoded) || throw(ArgumentError("invalid percent-encoded UTF-8"))
    decoded
end
function _urlpathnormalize(path)
    path = replace(String(path),r"(?i)%2e"=>".")
    URIs.normpath(path)
end
function _normalizeduri(uri::URIs.URI)
    uri.scheme in ("http","https","ws","wss","file") || return uri
    URIs.URI(uri;path=_urlpathnormalize(uri.path))
end
function resolveurl(url,config=Dict{Symbol,Any}();websocket=false)
    config = _options(config)
    uri = URIs.URI(string(url))
    base = get(config,:baseUrl,get(config,:baseurl,nothing))
    isempty(uri.scheme) && base === nothing && throw(ArgumentError("Invalid URL: $url"))
    uri = isempty(uri.scheme) ? URIs.resolvereference(URIs.URI(string(base)),uri) : uri
    uri = _normalizeduri(uri)
    websocket && (uri = URIs.URI(uri;scheme=replace(uri.scheme,r"^http"=>"ws")))
    params = get(config,:params,nothing)
    if params !== nothing
        added = _querystring(pairs(params))
        isempty(added) || (uri = URIs.URI(uri;query=isempty(uri.query) ? added : uri.query*"&"*added))
    end
    uri
end
function bypassproxy(uri,entries=())
    uri = uri isa URIs.URI ? uri : URIs.URI(string(uri))
    hostname = strip(lowercase(rstrip(uri.host,'.')),['[',']'])
    port = isempty(uri.port) ? (uri.scheme in ("https","wss") ? 443 : 80) : parse(Int,uri.port)
    for item in entries
        item == "*" && return true
        entry = string(item)
        count(==(':'),entry)>1 && !startswith(entry,'[') && (entry="["*entry*"]")
        capture = match(r"^(\[[\da-f:.]+\]|[\w.*\-\p{L}\p{N}]+)(?::(\d+))?$"i,entry)
        capture === nothing && continue
        capture[2] !== nothing && parse(Int,capture[2]) != port && continue
        domain = strip(lowercase(rstrip(replace(capture[1],r"^\*?\."=>""),'.')),['[',']'])
        hostname == domain && return true
        endswith(hostname,"."*domain) && return true
    end
    false
end
function _proxy(client::HTTPClient,url,config)
    source = get(config,:proxyAgent,nothing)
    (source === nothing || bypassproxy(url,get(config,:noProxy,()))) && return nothing
    uri = URIs.URI(string(source))
    factory = get(client.proxies,Symbol(uri.scheme),nothing)
    factory === nothing && throw(ArgumentError("Cannot resolve proxy agent $source"))
    factory(uri)
end

_encoderequest(::Nothing) = nothing,nothing
_encoderequest(value::AbstractString) = nothing,value
_encoderequest(value::AbstractVector{UInt8}) = nothing,value
_encoderequest(value::IO) = nothing,value
_encoderequest(value::Blob) = value.type,value.data
_encoderequest(value::FilePart) = value.type,value.data
_encoderequest(value::URLForm) = "application/x-www-form-urlencoded;charset=UTF-8",_querystring(value.entries)
function _encoderequest(value::FormData)
    form = HTTP.Form([_formtext(string(name))=>_formvalue(part) for (name,part) in value.entries])
    HTTP.content_type(form),form
end
_formtext(value::AbstractString) = replace(value,r"\r?\n|\r"=>"\r\n")
_formvalue(value::Blob) = HTTP.Multipart("blob",IOBuffer(value.data),value.type)
_formvalue(value::FilePart) = HTTP.Multipart(value.name,IOBuffer(value.data),value.type)
_formvalue(value::AbstractString) = _formtext(value)
_formvalue(value) = value
_encoderequest(value) = "application/json",JSON3.write(value)
_normalizemethod(value) = uppercase(string(value)) in ("DELETE","GET","HEAD","OPTIONS","POST","PUT") ? uppercase(string(value)) : string(value)

function _localfetch(uri,init,config)
    uri.scheme in ("file","data") || return nothing
    init.method == "GET" || return HTTPResponse(405;url=string(uri))
    if uri.scheme == "file"
        path = _percentdecode(uri.path)
        return try
            HTTPResponse(200,open(path,"r");headers=Dict("content-type"=>_mimetype(path)),url=string(uri))
        catch error
            HTTPResponse(isfile(path) ? 403 : 404;url=string(uri))
        end
    end
    capture = match(r"^data:([^,]*),(.*)$"s,string(uri))
    capture === nothing && throw(ArgumentError("invalid data URL"))
    media,encoded = capture.captures
    encoded64 = endswith(media,";base64")
    media = encoded64 ? chop(media;tail=7) : media
    data = encoded64 ? Base64.base64decode(encoded) : _bodybytes(_percentdecode(encoded))
    HTTPResponse(200,data;headers=Dict("content-type"=>media),url=string(uri))
end

function (transport::NativeHTTPTransport)(uri,init,config)
    localresponse = _localfetch(uri,init,config)
    localresponse === nothing || return localresponse
    init.proxy isa SOCKSProxy && (init.proxy.version==4 || init.proxy.lookup) && return _socksrequest(init.proxy,uri,init,config)
    proxy = init.proxy === nothing ? nothing : string(init.proxy isa SOCKSProxy ? init.proxy.url : init.proxy)
    redirect = get(config,:redirect,"follow")
    stream = HTTP.open(init.method,string(uri),collect(init.headers);retry=false,cookies=false,redirect=redirect=="follow",proxy,context=init.context,decompress=true)
    try
        init.body === nothing || _copybody(stream,init.body)
        HTTP.startread(stream)
        response = stream.response
        redirect == "error" && 300<=response.status<400 && throw(HTTPError(nothing,"redirect forbidden"))
        HTTPResponse(response.status,stream;headers=response.headers,url=something(response.request_url,string(uri)),reason=response.reason)
    catch
        close(stream)
        rethrow()
    end
end

function request(client::HTTPClient,url,options=nothing;kwargs...)
    config = resolveconfig(client,merge(_options(options),_options(kwargs)))
    uri = resolveurl(url,config)
    method = _normalizemethod(get(config,:method,"GET"))
    signal = get(config,:signal,nothing)
    signal !== nothing && signal.aborted && throw(signal.reason)
    requestcontext = HTTP.RequestContext()
    cancellation = Ref{Any}(nothing)
    onabort = reason -> (cancellation[]=reason; HTTP.cancel!(requestcontext;message=sprint(showerror,reason)))
    signal === nothing || push!(signal.callbacks,onabort)
    timerhandle = effect(client.ctx;label="http.timeout") do
        milliseconds = get(config,:timeout,0)
        timer = milliseconds > 0 ? Timer(_->onabort(HTTPError(:TIMEOUT,"request timeout")),milliseconds/1000) : nothing
        ()->(timer===nothing || close(timer))
    end
    try
        headers = _headers(get(config,:headers,nothing))
        contenttype,body = _encoderequest(get(config,:data,nothing))
        contenttype === nothing || get!(headers,"content-type",contenttype)
        method in ("GET","HEAD") && body !== nothing && throw(ArgumentError("$method cannot have a body"))
        init = (;method,headers,body,context=requestcontext,signal,keepalive=get(config,:keepAlive,nothing),redirect=get(config,:redirect,nothing),proxy=_proxy(client,uri,config))
        response = _awaitresult(waterfall(client.ctx,"http/fetch",uri,init,config;thisarg=client,filter=_servicefilter(client.ctx,"std:http"),terminal=()->client.transport(uri,init,config)))
        cancellation[] === nothing || throw(cancellation[])
        response.config = config
        response
    catch error
        cancellation[] === nothing || throw(cancellation[])
        error isa HTTPError && rethrow()
        throw(HTTPError(nothing,"fetch $uri failed";cause=error))
    finally
        dispose(timerhandle)
        # Caller abort remains connected while a returned streaming body is live.
        # HTTP's RequestContext owns the cancellation, just as Fetch's signal does.
    end
end
(client::HTTPClient)(url,options=nothing;kwargs...) = request(client,url,options;kwargs...)
(client::HTTPClient)(method::Union{Symbol,AbstractString},url::Union{AbstractString,URIs.URI},options=nothing;kwargs...) = request(client,url,options;method,kwargs...)
function decode(client::HTTPClient,response::HTTPResponse)
    validate = get(response.config,:validateStatus,Returns(true))
    validate(response.status) || throw(HTTPError(:STATUS_ERROR,response.reason;response))
    kind = get(response.config,:responseType,nothing)
    if kind === nothing
        contenttype = get(response.headers,"content-type","")
        kind = startswith(contenttype,"application/json") ? :json : startswith(contenttype,"text/") ? :text : :arraybuffer
    end
    callback = kind isa Union{String,Symbol} ? get(client.decoders,Symbol(kind),nothing) : kind
    callback === nothing && throw(ArgumentError("Unknown responseType: $kind"))
    _awaitresult(callback(response))
end
for (name,method,hasbody) in ((:httpget,"GET",false),(:httpdelete,"DELETE",false),(:httppost,"POST",true),(:httpput,"PUT",true),(:httppatch,"PATCH",true))
    if hasbody
        @eval $name(client::HTTPClient,url,data=nothing;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>$method,:data=>data,:validateStatus=>(status->status<400)),_options(kwargs))))
    else
        @eval $name(client::HTTPClient,url;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>$method,:validateStatus=>(status->status<400)),_options(kwargs))))
    end
end
httphead(client::HTTPClient,url;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>"HEAD",:responseType=>:headers),_options(kwargs))))

mutable struct OwnedWebSocket{W}
    socket::W
    handle::Any
end
send(socket::OwnedWebSocket,value) = HTTP.WebSockets.send(socket.socket,value)
function receive(socket::OwnedWebSocket)
    try
        HTTP.WebSockets.receive(socket.socket)
    catch
        HTTP.WebSockets.isclosed(socket.socket) && dispose(socket.handle)
        rethrow()
    end
end
Base.close(socket::OwnedWebSocket) = dispose(socket.handle)
Base.isopen(socket::OwnedWebSocket) = !HTTP.WebSockets.isclosed(socket.socket)
function websocket(client::HTTPClient,url;kwargs...)
    config = resolveconfig(client,_options(kwargs))
    uri = resolveurl(url,config;websocket=true)
    proxy = _proxy(client,uri,config)
    headers = _headers(get(config,:headers,nothing))
    init = (;headers,proxy)
    socket = _awaitresult(waterfall(client.ctx,"http/websocket",uri,init,config;thisarg=client,filter=_servicefilter(client.ctx,"std:http"),terminal=()->_websocketconnect(uri,init)))
    owned = OwnedWebSocket(socket,nothing)
    owned.handle = effect(client.ctx;label="websocket") do
        () -> HTTP.WebSockets.isclosed(socket) || close(socket,HTTP.WebSockets.CloseFrameBody(1000,"context disposed"))
    end
    runtask() do
        wait(socket.readtask)
        dispose(owned.handle)
    end
    owned
end
function _websocketconnect(uri,init)
    if init.proxy isa SOCKSProxy && (init.proxy.version == 4 || init.proxy.lookup)
        transport = socksconnect(init.proxy,uri.host,isempty(uri.port) ? (uri.scheme=="wss" ? 443 : 80) : parse(Int,uri.port);tls=uri.scheme=="wss")
        return HTTP.WebSockets.open(transport;target=uri.path*(isempty(uri.query) ? "" : "?"*uri.query),host=uri.host,headers=collect(init.headers))
    end
    HTTP.WebSockets.open(string(uri);headers=collect(init.headers),proxy=init.proxy===nothing ? nothing : string(init.proxy isa SOCKSProxy ? init.proxy.url : init.proxy),cookies=false)
end
