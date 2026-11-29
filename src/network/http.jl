public httpupgrade, transportrequest, proxyuri

mutable struct AbortSignal
    aborted::Bool
    reason::Any
    callbacks::Vector{Any}
end
AbortSignal() = AbortSignal(false,nothing,Any[])
function abort!(signal::AbortSignal,reason=HTTPError(:ABORTED,"request aborted"))
    if !signal.aborted
        signal.aborted=true
        signal.reason=reason
        foreach(callback->callback(reason),copy(signal.callbacks))
        empty!(signal.callbacks)
    end
    signal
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
    client = HTTPClient(context,httpoptions(kwargs),Dict{Symbol,Any}(),Dict{Symbol,Any}(),transport)
    provide(context,"std:http",client)
    for (name,callback) in (
        :json => (response->JSON3.read(String(response))),
        :text => String,
        :arraybuffer => bytes,
        :bytes => bytes,
        :blob => blob,
        :formdata => formdata,
        :stream => (response->response.body isa IO ? response.body : IOBuffer(bodybytes(response.body))),
        Symbol("event-stream") => (response->eventstream(response.body isa IO ? response.body : bodybytes(response.body))),
        :headers => (response->(close(response);response.headers)),
    )
        decoder(client,name,callback)
    end
    proxyfactory(client,(:http,:https),identity)
    client
end
HTTPClient(context::Context,config;transport=NativeHTTPTransport()) = HTTPClient(context;transport,httpoptions(config)...)
scoped(client::HTTPClient,context::Context) = HTTPClient(context,client.config,client.decoders,client.proxies,client.transport)
function resolveconfig(client::HTTPClient,options=nothing)
    merge(client.config,httpoptions(interception(client.ctx,"std:http")),httpoptions(options))
end
function requestconfig(client,options,keywords)
    explicit = httpoptions(options)
    overrides = httpoptions(keywords)
    merge(client.config,httpoptions(interception(client.ctx,"std:http")),explicit,overrides)
end
function extend(client::HTTPClient,options=nothing;kwargs...)
    source = merge(httpoptions(options),httpoptions(kwargs))
    config = merge(client.config,source)
    config[:headers] = merge(httpheaders(get(client.config,:headers,nothing)),httpheaders(get(source,:headers,nothing)))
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

resolveurl(url,config=Dict{Symbol,Any}();websocket=false) = configuredurl(url,httpoptions(config);websocket)
function configuredurl(url,config;websocket=false)
    uri = URIs.URI(string(url))
    base = get(config,:baseUrl,get(config,:baseurl,nothing))
    isempty(uri.scheme) && base === nothing && throw(ArgumentError("Invalid URL: $url"))
    uri = isempty(uri.scheme) ? URIs.resolvereference(URIs.URI(string(base)),uri) : uri
    uri = normalizedurl(uri)
    websocket && (uri = URIs.URI(uri;scheme=replace(uri.scheme,r"^http"=>"ws")))
    params = get(config,:params,nothing)
    if params !== nothing
        added = querystring(pairs(params))
        isempty(added) || (uri = URIs.URI(uri;query=isempty(uri.query) ? added : uri.query*"&"*added))
    end
    uri
end
bypassdomain(::Nothing,hostname,port) = false
function bypassdomain(capture::RegexMatch,hostname,port)
    domain=strip(lowercase(rstrip(replace(capture[1],r"^\*?\."=>""),'.')),['[',']'])
    matchingport=capture[2]===nothing || parse(Int,capture[2])==port
    matchingport && (hostname==domain || endswith(hostname,"."*domain))
end
function bypassentry(item,hostname,port)
    entry=string(item)
    ipv6=count(==(':'),entry)>1 && !startswith(entry,'[')
    capture=match(r"^(\[[\da-f:.]+\]|[\w.*\-\p{L}\p{N}]+)(?::(\d+))?$"i,ipv6 ? "["*entry*"]" : entry)
    item=="*" || bypassdomain(capture,hostname,port)
end
function bypassproxy(value,entries=())
    uri=value isa URIs.URI ? value : URIs.URI(string(value))
    hostname=strip(lowercase(rstrip(uri.host,'.')),['[',']'])
    port=requestport(uri)
    any(item->bypassentry(item,hostname,port),entries)
end
proxyagent(client,::Nothing) = nothing
function proxyagent(client,source)
    uri=URIs.URI(string(source))
    factory=get(client.proxies,Symbol(uri.scheme),nothing)
    factory===nothing && throw(ArgumentError("Cannot resolve proxy agent $source"))
    invokecallback(factory,uri)
end
function _proxy(client::HTTPClient,url,config)
    source=get(config,:proxyAgent,nothing)
    bypass=source===nothing || bypassproxy(url,get(config,:noProxy,()))
    proxyagent(client,bypass ? nothing : source)
end

"Resolve client policy and middleware, then transfer the duplex connection to its owner."
function httpupgrade(own,connect,client::HTTPClient,url,options=nothing)
    config=resolveconfig(client,options)
    uri=configuredurl(url,config;websocket=true)
    proxy=_proxy(client,uri,config)
    init=(;headers=httpheaders(get(config,:headers,nothing)),proxy)
    terminal=()->connect(init.proxy,uri,init)
    socket=resolvecompletion(waterfall(client.ctx,"http/websocket",uri,init,config;thisarg=client,filter=servicefilter(client.ctx,"std:http"),terminal))
    own(client.ctx,socket)
end

function fileurlresponse(uri)
    path=decodeurlcomponent(uri.path)
    try
        HTTPResponse(200,open(path,"r");headers=Dict("content-type"=>mimetype(path)),url=string(uri))
    catch
        HTTPResponse(isfile(path) ? 403 : 404;url=string(uri))
    end
end
function dataurlresponse(uri)
    capture = match(r"^data:([^,]*),(.*)$"s,string(uri))
    capture === nothing && throw(ArgumentError("invalid data URL"))
    media,encoded = capture.captures
    encoded64 = endswith(media,";base64")
    media = encoded64 ? chop(media;tail=7) : media
    data = encoded64 ? Base64.base64decode(encoded) : bodybytes(decodeurlcomponent(encoded))
    HTTPResponse(200,data;headers=Dict("content-type"=>media),url=string(uri))
end
function _localfetch(uri,init,config)
    if uri.scheme ∈ ("file","data")
        response=uri.scheme=="file" ? fileurlresponse : dataurlresponse
        init.method=="GET" ? response(uri) : HTTPResponse(405;url=string(uri))
    else
        nothing
    end
end
proxyuri(::Nothing) = nothing
proxyuri(proxy) = string(proxy)
function transportrequest(proxy,uri,init,config)
    redirect = get(config,:redirect,"follow")
    stream = HTTP.open(init.method,string(uri),collect(init.headers);retry=false,cookies=false,redirect=redirect=="follow",proxy=proxyuri(proxy),context=init.context,decompress=true)
    try
        init.body === nothing || copybody!(stream,init.body)
        HTTP.startread(stream)
        response = stream.response
        redirect == "error" && 300<=response.status<400 && throw(HTTPError(nothing,"redirect forbidden"))
        HTTPResponse(response.status,stream;headers=response.headers,url=something(response.request_url,string(uri)),reason=response.reason)
    catch
        close(stream)
        rethrow()
    end
end
function (transport::NativeHTTPTransport)(uri,init,config)
    localresponse=_localfetch(uri,init,config)
    localresponse===nothing ? transportrequest(init.proxy,uri,init,config) : localresponse
end

struct RequestCancellation{C}
    context::C
    reason::Base.RefValue{Any}
end
function (cancellation::RequestCancellation)(reason)
    cancellation.reason[]=reason
    HTTP.cancel!(cancellation.context;message=sprint(showerror,reason))
end
function requestcancellation(signal)
    signal !== nothing && signal.aborted && throw(signal.reason)
    cancellation=RequestCancellation(HTTP.RequestContext(),Ref{Any}(nothing))
    signal === nothing || push!(signal.callbacks,cancellation)
    cancellation
end
function requestdeadline(context,cancellation,milliseconds)
    effect(context;label="http.timeout") do
        timer = milliseconds > 0 ? Timer(_->cancellation(HTTPError(:TIMEOUT,"request timeout")),milliseconds/1000) : nothing
        ()->(timer===nothing || close(timer))
    end
end
function requestarguments(client,uri,config,method,cancellation,signal)
    headers=httpheaders(get(config,:headers,nothing))
    contenttype,body=encodebody(get(config,:data,nothing))
    contenttype===nothing || get!(headers,"content-type",contenttype)
    method ∈ ("GET","HEAD") && body!==nothing && throw(ArgumentError("$method cannot have a body"))
    (;method,headers,body,context=cancellation.context,signal,keepalive=get(config,:keepAlive,nothing),redirect=get(config,:redirect,nothing),proxy=_proxy(client,uri,config))
end
requesterror(error::HTTPError,uri) = error
requesterror(error,uri) = HTTPError(nothing,"fetch $uri failed";cause=error)
function fetchresponse(client,uri,config,init,cancellation)
    response=resolvecompletion(waterfall(client.ctx,"http/fetch",uri,init,config;thisarg=client,filter=servicefilter(client.ctx,"std:http"),terminal=()->client.transport(uri,init,config)))
    cancellation.reason[]===nothing || throw(cancellation.reason[])
    response.config=config
    response
end
function request(client::HTTPClient,url,options=nothing;kwargs...)
    config=requestconfig(client,options,kwargs)
    uri=configuredurl(url,config)
    method=normalizemethod(get(config,:method,"GET"))
    signal=get(config,:signal,nothing)
    cancellation=requestcancellation(signal)
    timerhandle=requestdeadline(client.ctx,cancellation,get(config,:timeout,0))
    try
        init=requestarguments(client,uri,config,method,cancellation,signal)
        fetchresponse(client,uri,config,init,cancellation)
    catch error
        throw(cancellation.reason[]===nothing ? requesterror(error,uri) : cancellation.reason[])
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
    invokecallback(validate,response.status) || throw(HTTPError(:STATUS_ERROR,response.reason;response))
    kind = get(response.config,:responseType,nothing)
    if kind === nothing
        contenttype = get(response.headers,"content-type","")
        kind = startswith(contenttype,"application/json") ? :json : startswith(contenttype,"text/") ? :text : :arraybuffer
    end
    callback = kind isa Union{String,Symbol} ? get(client.decoders,Symbol(kind),nothing) : kind
    callback === nothing && throw(ArgumentError("Unknown responseType: $kind"))
    resolvecompletion(invokecallback(callback,response))
end
for (name,method,hasbody) in ((:httpget,"GET",false),(:httpdelete,"DELETE",false),(:httppost,"POST",true),(:httpput,"PUT",true),(:httppatch,"PATCH",true))
    if hasbody
        @eval $name(client::HTTPClient,url,data=nothing;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>$method,:data=>data,:validateStatus=>(status->status<400)),httpoptions(kwargs))))
    else
        @eval $name(client::HTTPClient,url;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>$method,:validateStatus=>(status->status<400)),httpoptions(kwargs))))
    end
end
httphead(client::HTTPClient,url;kwargs...) = decode(client,request(client,url,merge(Dict{Symbol,Any}(:method=>"HEAD",:responseType=>:headers),httpoptions(kwargs))))
