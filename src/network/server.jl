public RouteScope, routescope, routeurl

"Request body is consumed once; the path retains the encoded bytes sent by the peer."
mutable struct ServerRequest
    url::String
    method::String
    path::String
    query::Vector{Pair{String,String}}
    headers::Dict{String,String}
    body::Any
    params::Any
    used::Base.RefValue{Bool}
end
function ServerRequest(method,url;headers=nothing,body=nothing,params=Dict{String,Any}())
    target = String(url)
    fields = split(target,'?';limit=2)
    query = length(fields)==1 ? Pair{String,String}[] : decodeurlform(last(fields))
    ServerRequest(target,String(method),String(first(fields)),query,httpheaders(headers),body,params,Ref(false))
end
function bytes(request::ServerRequest)
    request.used[] && throw(ArgumentError("request body has already been consumed"))
    request.used[] = true
    bodybytes(request.body)
end
Base.String(request::ServerRequest) = bodytext!(bytes(request))
blob(request::ServerRequest) = Blob(bytes(request);type=get(request.headers,"content-type",""))
formdata(request::ServerRequest) = formdata(get(request.headers,"content-type",""),bytes(request))
function requestjson(request::ServerRequest,schema=identity)
    data = JSON3.read(String(request))
    value = resolvecompletion(invokecallback(schema,data))
    value isa NamedTuple && haskey(value,:issues) && throw(ValidationError(Any[value.issues...]))
    value isa NamedTuple && haskey(value,:value) ? value.value : value
end
qualityvalue(previous,option) = startswith(strip(option),"q=") ? something(tryparse(Float64,split(strip(option),'=';limit=2)[2]),0.0) : previous
function mediarange(field)
    parts=split(field,';')
    strip(first(parts)),foldl(qualityvalue,Iterators.drop(parts,1);init=1.0)
end
mediatype(candidate) = occursin('/',string(candidate)) ? string(candidate) : mimetype("file."*string(candidate))
matchesmedia(range,media) = range=="*/*" || range==media || (endswith(range,"/*") && startswith(media,first(split(range,'/'))*"/"))
mediasuggestion(::Nothing) = false
mediasuggestion(result::Tuple) = first(result)
acceptedmedia(ranges,::Tuple{}) = first.(ranges)
function acceptedmedia(ranges,types)
    candidates=length(types)==1 && first(types) isa AbstractVector ? first(types) : types
    matches=(candidate for (range,_) in ranges for candidate in candidates if matchesmedia(range,mediatype(candidate)))
    mediasuggestion(iterate(matches))
end
function accepts(request::ServerRequest,types...)
    ranges=filter(pair->last(pair)>0,map(mediarange,split(get(request.headers,"accept","*/*"),',')))
    acceptedmedia(sort!(ranges;by=last,rev=true),types)
end

"Response with explicit claim state. Inspection materializes a replayable body."
mutable struct ServerResponse
    status::Int
    reason::String
    headers::Dict{String,String}
    payload::Any
    claimed::Bool
    formtype::Union{Nothing,String}
end
ServerResponse() = ServerResponse(200,"",Dict{String,String}(),nothing,false,nothing)
responseproperty(response,::Val{:body}) = inspectbody(response)
responseproperty(response,::Val{:ok}) = 200<=response.status<300
responseproperty(response,::Val{:redirected}) = 300<=response.status<400
responseproperty(response,::Val{key}) where key = getfield(response,key)
Base.getproperty(response::ServerResponse,key::Symbol) = responseproperty(response,Val(key))
responseproperty!(response,::Val{:body},value) = setbody!(response,value)
responseproperty!(response,::Val{:status},value) = setstatus!(response,value)
responseproperty!(response,::Val{key},value) where key = setfield!(response,key,value)
Base.setproperty!(response::ServerResponse,key::Symbol,value) = responseproperty!(response,Val(key),value)
setstatus!(response::ServerResponse,status) = (setfield!(response,:status,Int(status));response.claimed=true;response)
setbody!(response::ServerResponse,value) = (response.payload=value;response.claimed=true;response)
function _responsewrite!(response,data,contenttype=nothing)
    contenttype===nothing || get!(response.headers,"content-type",contenttype)
    setbody!(response,data)
end
json!(response::ServerResponse,data) = _responsewrite!(response,JSON3.write(data),"application/json")
text!(response::ServerResponse,data) = _responsewrite!(response,string(data),"text/plain;charset=UTF-8")
function setbody!(response::ServerResponse,data::FormData)
    contenttype,body = encodebody(data)
    get(response.headers,"content-type",nothing)==response.formtype && delete!(response.headers,"content-type")
    response.formtype = contenttype
    _responsewrite!(response,read(body),contenttype)
end
setbody!(response::ServerResponse,data::Blob) = _responsewrite!(response,data.data,data.type)
function inspectbody(response::ServerResponse)
    if response.payload isa IO
        original = response.payload
        try
            response.payload = read(original)
        finally
            close(original)
        end
    end
    IOBuffer(bodybytes(response.payload))
end
bytes(response::ServerResponse) = read(inspectbody(response))
Base.String(response::ServerResponse) = bodytext!(bytes(response))
blob(response::ServerResponse) = Blob(bytes(response);type=get(response.headers,"content-type",""))
formdata(response::ServerResponse) = formdata(get(response.headers,"content-type",""),bytes(response))

mutable struct ServerState
    http::Any
    host::String
    port::Int
    routes::Vector{Any}
    websockets::Vector{Any}
end
struct HTTPServer
    ctx::Context
    state::ServerState
    config::Dict{Symbol,Any}
end
scoped(server::HTTPServer,context::Context) = HTTPServer(context,server.state,server.config)
function HTTPServer(context::Context;host="127.0.0.1",port=0,maxPort=port,publicUrl=nothing,listen=true)
    state = ServerState(nothing,string(host),Int(port),Any[],Any[])
    server = HTTPServer(context,state,Dict{Symbol,Any}(:host=>host,:port=>port,:maxPort=>maxPort,:publicUrl=>publicUrl))
    provide(context,"std:server",server)
    on(context,"server/request",(request,response,next)->_dispatchroutes(server,request,response,next))
    listen && effect(context;label="http.server") do
        state.http = _listenserver(server,host,port,maxPort)
        state.port = HTTP.port(state.http)
        () -> close(state.http)
    end
    server
end
HTTPServer(context::Context,config) = HTTPServer(context;httpoptions(config)...)
function listenattempt(server,host,port,lastport)
    try
        HTTP.listen!(stream->_servestream(server,stream),string(host),port;invokelatest=true)
    catch error
        recoverable=error isa HTTP.AddressInUseError || occursin("permission denied",lowercase(sprint(showerror,error)))
        recoverable && port<lastport || rethrow()
        nothing
    end
end
function _listenserver(server,host,port,maxport)
    0<=port<=maxport<=65535 || throw(ArgumentError("invalid listen port range"))
    connection=nothing;candidate=port
    while connection===nothing && candidate<=maxport
        connection=listenattempt(server,host,candidate,maxport)
        candidate+=1
    end
    connection
end
function listeningurl(server)
    host = server.state.host in ("0.0.0.0","::") ? "127.0.0.1" : server.state.host
    occursin(':',host) && (host="["*host*"]")
    port = server.state.port
    (port==443 ? "https://" : "http://")*host*(port in (80,443) ? "" : ":"*string(port))
end
function publicurl(server::HTTPServer)
    prefix=string(get(httpoptions(interception(server.ctx,"std:server")),:path,""))
    configured=get(server.config,:publicUrl,nothing)
    (configured===nothing ? listeningurl(server) : rstrip(string(configured),'/'))*prefix
end

mutable struct Route
    server::HTTPServer
    method::String
    path::Union{String,Regex}
    regexp::Regex
    keys::Union{Nothing,Vector{String}}
    prefix::String
    callback::Any
    options::Dict{Symbol,Any}
    clients::Vector{Any}
    handle::Any
    active::Bool
end

"An immutable registration policy shared by related HTTP and WebSocket routes."
struct RouteScope{R}
    prefix::String
    overrides::R
end
function routescope(server::HTTPServer)
    policy=httpoptions(interception(server.ctx,"std:server"))
    routes=get(policy,:routes,nothing)
    RouteScope(string(get(policy,:path,"")),routes===nothing ? () : Tuple(pairs(routes)))
end
function routeoverride(scope::RouteScope,key)
    text=findfirst(entry->first(entry)==key,scope.overrides)
    symbol=text===nothing ? findfirst(entry->first(entry)==Symbol(key),scope.overrides) : text
    symbol===nothing ? nothing : last(scope.overrides[symbol])
end
function routeoptions(scope,method,path,options,websocket)
    selected=path isa AbstractString && !websocket ? routeoverride(scope,uppercase(method)*" "*path) : nothing
    merge(httpoptions(options),httpoptions(selected))
end
"Remove a registration scope's path prefix while retaining encoded path and query bytes."
routeurl(scope::RouteScope,url) = chop(string(url);head=length(scope.prefix),tail=0)
function _routepattern(path::AbstractString)
    keys = String[]
    characters = collect(path)
    index = Ref(1)
    function compile(stop=false)
        output = IOBuffer()
        while index[]<=length(characters) && !(stop && characters[index[]]=='}')
            character = characters[index[]]
            index[]+=1
            if character=='{'
                print(output,"(?:",compile(true),")?")
            elseif character==':' || character=='*'
                name = IOBuffer()
                while index[]<=length(characters) && (isletter(characters[index[]]) || isdigit(characters[index[]]) || characters[index[]]=='_')
                    print(name,characters[index[]]); index[]+=1
                end
                key = takestring!(name)
                isempty(key) && (key=string(length(keys)))
                push!(keys,key)
                print(output,character==':' ? "([^/]+)" : "(.+)")
            elseif character=='\\' && index[]<=length(characters)
                print(output,"\\",characters[index[]]); index[]+=1
            else
                character in ('.','+','?','(',')','[',']','^','$','|') && print(output,'\\')
                print(output,character)
            end
        end
        if stop
            index[]<=length(characters) || throw(ArgumentError("unclosed optional route group"))
            index[]+=1
        end
        takestring!(output)
    end
    pattern = compile()
    Regex("^"*pattern*"(?:/)?\$","i"),keys
end
_routepattern(path::Regex) = path,nothing
function _registerroute(server,method,path,callback,options;websocket=false,scope=routescope(server))
    options=routeoptions(scope,method,path,options,websocket)
    regexp,keys = _routepattern(path)
    route = Route(server,lowercase(method),path isa Regex ? path : String(path),regexp,keys,scope.prefix,callback,options,Any[],nothing,true)
    collection = websocket ? server.state.websockets : server.state.routes
    route.handle = effect(server.ctx;label=websocket ? "server.ws" : "server.route") do
        push!(collection,route)
        ()->begin
            route.active=false
            filter!(candidate->candidate!==route,collection)
            foreach(closewebsocket,copy(route.clients))
            empty!(route.clients)
            nothing
        end
    end
    route
end
route(server::HTTPServer,method,path,callback;kwargs...) = _registerroute(server,string(method),path,callback,kwargs)
route(callback,server::HTTPServer,method,path;kwargs...) = route(server,method,path,callback;kwargs...)
route(server::HTTPServer,scope::RouteScope,method,path,callback;kwargs...) = _registerroute(server,string(method),path,callback,kwargs;scope)
route(callback,server::HTTPServer,scope::RouteScope,method,path;kwargs...) = route(server,scope,method,path,callback;kwargs...)
wsroute(server::HTTPServer,path,callback=nothing;kwargs...) = _registerroute(server,"ws",path,callback,kwargs;websocket=true)
wsroute(callback,server::HTTPServer,path;kwargs...) = wsroute(server,path,callback;kwargs...)
wsroute(server::HTTPServer,scope::RouteScope,path,callback=nothing;kwargs...) = _registerroute(server,"ws",path,callback,kwargs;scope,websocket=true)
wsroute(callback,server::HTTPServer,scope::RouteScope,path;kwargs...) = wsroute(server,scope,path,callback;kwargs...)
dispose(route::Route) = dispose(route.handle)
middleware(server::HTTPServer,callback) = on(server.ctx,"server/request",callback;prepend=true)
middleware(callback,server::HTTPServer) = middleware(server,callback)
routeparameters(::Nothing,capture) = [capture.match;capture.captures]
function routeparameters(keys,capture)
    try
        Dict{String,Any}(key=>decodeurlcomponent(value) for (key,value) in zip(keys,capture.captures) if value!==nothing)
    catch
        nothing
    end
end
capturedrequest(::Nothing,route,request) = nothing
function capturedrequest(capture::RegexMatch,route,request)
    params=routeparameters(route.keys,capture)
    params===nothing ? nothing : ServerRequest(request.url,request.method,request.path,request.query,request.headers,request.body,params,request.used)
end
admittedrequest(::Nothing,route) = nothing
function admittedrequest(matched::ServerRequest,route)
    checked=bail(route.server.ctx,"server/route-check",matched,route;thisarg=route.server,filter=servicefilter(route.server.ctx,"std:server"))
    isbailed(checked) ? nothing : matched
end
function _matchroute(route::Route,request::ServerRequest)
    eligible=route.active && startswith(request.path,route.prefix)
    capture=eligible ? match(route.regexp,chop(request.path;head=length(route.prefix),tail=0)) : nothing
    admittedrequest(capturedrequest(capture,route,request),route)
end
function candidateroutes(routes,request)
    matching=((route,_matchroute(route,request)) for route in routes if route.method ∈ ("all",lowercase(request.method)))
    Iterators.filter(pair->last(pair)!==nothing,matching)
end
advanceroute(::Nothing,matches,server,response,terminal) = resolvecompletion(terminal())
function advanceroute(iteration::Tuple,matches,server,response,terminal)
    (route,matched),state=iteration
    next=()->advanceroute(iterate(matches,state),matches,server,response,terminal)
    resolvecompletion(waterfall(server.ctx,"server/route-request",matched,response,route;thisarg=server,filter=servicefilter(server.ctx,"std:server"),terminal=()->invokecallback(route.callback,matched,response,next)))
end
adoptresponse!(response,result) = nothing
responsepayload(response::HTTPResponse) = response.body
responsepayload(response::ServerResponse) = response.payload
function adoptresponse!(response,result::Union{HTTPResponse,ServerResponse})
    setstatus!(response,result.status)
    response.reason=result.reason
    merge!(response.headers,result.headers)
    setbody!(response,responsepayload(result))
    nothing
end
function allowedmethods(server,request)
    methods=String[];wildcard=false;index=1
    while index<=length(server.state.routes) && !wildcard
        route=server.state.routes[index]
        if _matchroute(route,request)!==nothing
            wildcard=route.method=="all"
            wildcard || route.method ∈ methods || push!(methods,route.method)
        end
        index+=1
    end
    methods,wildcard
end
function fallbackresponse!(server,request,response)
    methods,wildcard=allowedmethods(server,request)
    matched=!isempty(methods) || wildcard
    setstatus!(response,matched ? (request.method=="OPTIONS" ? 204 : 405) : 404)
    matched && (response.headers["allow"]=wildcard ? "*" : join(methods,", "))
    nothing
end
function _dispatchroutes(server,request,response,terminal)
    matches=candidateroutes(copy(server.state.routes),request)
    result=advanceroute(iterate(matches),matches,server,response,terminal)
    adoptresponse!(response,result)
    response.claimed || fallbackresponse!(server,request,response)
    nothing
end
function validrequestpath(path)
    try
        decodeurlcomponent(path)
        true
    catch
        false
    end
end
function failedresponse!(response,error)
    if !response.claimed
        setstatus!(response,error isa ValidationError ? 422 : 500)
        error isa ValidationError && json!(response,Dict("issues"=>error.issues))
    end
    response
end
function dispatchvalidrequest!(server,request,response)
    try
        resolvecompletion(waterfall(server.ctx,"server/request",request,response;thisarg=server,filter=servicefilter(server.ctx,"std:server"),terminal=()->nothing))
    catch error
        log!(logger(server.ctx),:error,error)
        failedresponse!(response,error)
    end
    response
end
function dispatchrequest(server::HTTPServer,request::ServerRequest)
    response=ServerResponse()
    validrequestpath(request.path) ? dispatchvalidrequest!(server,request,response) : setstatus!(response,400)
end
dispatchrequest(server::HTTPServer,method,url;kwargs...) = dispatchrequest(server,ServerRequest(method,url;kwargs...))
function _servestream(server,stream)
    incoming = stream.message
    request = ServerRequest(incoming.method,incoming.target;headers=incoming.headers,body=stream)
    HTTP.WebSockets.isupgrade(incoming) ? _serverupgrade(server,stream,request) : _writeresponse(stream,dispatchrequest(server,request))
end
function _writeresponse(stream,response)
    HTTP.setstatus(stream,response.status)
    foreach(header->HTTP.setheader(stream,header),response.headers)
    HTTP.startwrite(stream)
    payload = response.payload
    try
        payload===nothing || copybody!(stream,payload isa Blob ? payload.data : payload)
    finally
        payload isa IO && payload!==stream && close(payload)
    end
end
mutable struct UpgradeSession
    accepted::Bool
    ready::Channel{Any}
    done::Base.Event
    task::Union{Nothing,Task}
end
UpgradeSession() = UpgradeSession(false,Channel{Any}(1),Base.Event(),nothing)
function upgradeconnection!(session,route,stream)
    try
        HTTP.WebSockets.upgrade(stream) do socket
            push!(route.clients,socket)
            try
                put!(session.ready,socket)
                wait(session.done)
                websocketclosed(socket) || waitwebsocket(socket)
            finally
                filter!(value->value!==socket,route.clients)
            end
        end
    catch error
        isready(session.ready) || put!(session.ready,error)
    end
    nothing
end
function acceptsocket!(session,route,stream)
    session.accepted && throw(ArgumentError("WebSocket already accepted"))
    session.accepted=true
    session.task=runtask(()->upgradeconnection!(session,route,stream))
    socket=take!(session.ready)
    socket isa Exception && throw(socket)
    socket
end
routeupgrade!(::Nothing,session,stream) = nothing
function routeupgrade!(iteration::Tuple,session,stream)
    (route,matched),state=iteration
    accept=()->acceptsocket!(session,route,stream)
    try
        route.callback===nothing ? accept() : resolvecompletion(invokecallback(route.callback,matched,accept))
    catch
        foreach(closewebsocket,route.clients)
    finally
        notify(session.done)
    end
    session.accepted && session.task!==nothing && wait(session.task)
    nothing
end
function upgraderoutes(server,request)
    candidates=((route,_matchroute(route,request)) for route in copy(server.state.websockets))
    Iterators.filter(candidate->last(candidate)!==nothing,candidates)
end
function upgradestatus(stream,status)
    _writeresponse(stream,setstatus!(ServerResponse(),status))
end
function dispatchupgrade(server,stream,request)
    session=UpgradeSession()
    terminal=()->routeupgrade!(iterate(upgraderoutes(server,request)),session,stream)
    resolvecompletion(waterfall(server.ctx,"server/upgrade",request;thisarg=server,filter=servicefilter(server.ctx,"std:server"),terminal))
    session.accepted || upgradestatus(stream,404)
    nothing
end
function _serverupgrade(server,stream,request)
    validrequestpath(request.path) ? dispatchupgrade(server,stream,request) : upgradestatus(stream,400)
end

function normalizedhost(header)
    host=lowercase(something(header,""))
    startswith(host,'[') ? first(split(host,']'))*"]" : first(split(host,':'))
end
loopbackhost(host) = host ∈ ("localhost","127.0.0.1","::1","[::1]")
function hostmatches(pattern,host)
    domain=lowercase(pattern)
    startswith(domain,'.') ? host==chop(domain;head=1,tail=0) || endswith(host,domain) : host==domain
end
allowhost(::Nothing,header) = true
allowhost(allowed::Bool,header) = allowed || loopbackhost(normalizedhost(header))
function allowhost(allowed,header)
    host=normalizedhost(header)
    loopbackhost(host) || any(pattern->hostmatches(pattern,host),allowed)
end
function acl(server::HTTPServer,allowed=true)
    on(server.ctx,"server/route-check") do request,route
        allowhost(get(route.options,:allowedHosts,allowed),get(request.headers,"host",nothing)) ? nothing : true
    end
end
function echo(server::HTTPServer;path="")
    http = route(server,"post",path) do request,response,next
        contenttype = get(request.headers,"content-type",nothing)
        contenttype===nothing || (response.headers["content-type"]=contenttype)
        setbody!(response,request.body)
        nothing
    end
    websocket = wsroute(server,path) do request,accept
        socket = accept()
        while !websocketclosed(socket)
            send(socket,receive(socket))
        end
    end
    http,websocket
end
