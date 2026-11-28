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
    query = length(fields)==1 ? Pair{String,String}[] : formdata(HTTPResponse(200,last(fields);headers=Dict("content-type"=>"application/x-www-form-urlencoded")))
    ServerRequest(target,String(method),String(first(fields)),query,_headers(headers),body,params,Ref(false))
end
function bytes(request::ServerRequest)
    request.used[] && throw(ArgumentError("request body has already been consumed"))
    request.used[] = true
    _bodybytes(request.body)
end
Base.String(request::ServerRequest) = _webtext(bytes(request))
blob(request::ServerRequest) = Blob(bytes(request);type=get(request.headers,"content-type",""))
formdata(request::ServerRequest) = formdata(HTTPResponse(200,bytes(request);headers=request.headers))
function requestjson(request::ServerRequest,schema=identity)
    data = JSON3.read(String(request))
    value = _awaitresult(schema(data))
    value isa NamedTuple && haskey(value,:issues) && throw(ValidationError(Any[value.issues...]))
    value isa NamedTuple && haskey(value,:value) ? value.value : value
end
function accepts(request::ServerRequest,types...)
    fields = split(get(request.headers,"accept","*/*"),',')
    ranges = Tuple{String,Float64}[]
    for field in fields
        parts = split(field,';')
        quality = 1.0
        for option in parts[2:end]
            startswith(strip(option),"q=") && (quality=something(tryparse(Float64,split(strip(option),'=';limit=2)[2]),0.0))
        end
        quality>0 && push!(ranges,(strip(first(parts)),quality))
    end
    sort!(ranges;by=last,rev=true)
    isempty(types) && return first.(ranges)
    candidates = length(types)==1 && first(types) isa AbstractVector ? first(types) : types
    for (range,_) in ranges, candidate in candidates
        media = occursin('/',string(candidate)) ? string(candidate) : _mimetype("file."*string(candidate))
        (range=="*/*" || range==media || endswith(range,"/*") && startswith(media,first(split(range,'/'))*"/")) && return candidate
    end
    false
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
function Base.getproperty(response::ServerResponse,key::Symbol)
    key===:body && return inspectbody(response)
    key===:ok && return 200<=response.status<300
    key===:redirected && return 300<=response.status<400
    getfield(response,key)
end
function Base.setproperty!(response::ServerResponse,key::Symbol,value)
    key===:body && return setbody!(response,value)
    key===:status && return setstatus!(response,value)
    setfield!(response,key,value)
end
setstatus!(response::ServerResponse,status) = (setfield!(response,:status,Int(status));response.claimed=true;response)
setbody!(response::ServerResponse,value) = (response.payload=value;response.claimed=true;response)
function _responsewrite!(response,data,contenttype=nothing)
    contenttype===nothing || get!(response.headers,"content-type",contenttype)
    setbody!(response,data)
end
json!(response::ServerResponse,data) = _responsewrite!(response,JSON3.write(data),"application/json")
text!(response::ServerResponse,data) = _responsewrite!(response,string(data),"text/plain;charset=UTF-8")
function setbody!(response::ServerResponse,data::FormData)
    contenttype,body = _encoderequest(data)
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
    IOBuffer(_bodybytes(response.payload))
end
bytes(response::ServerResponse) = read(inspectbody(response))
Base.String(response::ServerResponse) = _webtext(bytes(response))
blob(response::ServerResponse) = Blob(bytes(response);type=get(response.headers,"content-type",""))
formdata(response::ServerResponse) = formdata(HTTPResponse(200,bytes(response);headers=response.headers))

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
HTTPServer(context::Context,config) = HTTPServer(context;_options(config)...)
function _listenserver(server,host,port,maxport)
    0<=port<=maxport<=65535 || throw(ArgumentError("invalid listen port range"))
    for candidate in port:maxport
        try
            return HTTP.listen!(stream->_servestream(server,stream),string(host),candidate;invokelatest=true)
        catch error
            recoverable = error isa HTTP.AddressInUseError || occursin("permission denied",lowercase(sprint(showerror,error)))
            recoverable && candidate<maxport || rethrow()
        end
    end
    throw(ArgumentError("No open ports available"))
end
function publicurl(server::HTTPServer)
    prefix = string(get(_options(interception(server.ctx,"std:server")),:path,""))
    configured = get(server.config,:publicUrl,nothing)
    configured===nothing || return rstrip(string(configured),'/')*prefix
    host = server.state.host in ("0.0.0.0","::") ? "127.0.0.1" : server.state.host
    occursin(':',host) && (host="["*host*"]")
    port = server.state.port
    (port==443 ? "https://" : "http://")*host*(port in (80,443) ? "" : ":"*string(port))*prefix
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
function _routepattern(path::AbstractString)
    keys = String[]
    characters = collect(path)
    index = Ref(1)
    function compile(stop=false)
        output = IOBuffer()
        while index[]<=length(characters)
            character = characters[index[]]
            index[]+=1
            character=='}' && stop && return String(take!(output))
            if character=='{'
                print(output,"(?:",compile(true),")?")
            elseif character==':' || character=='*'
                name = IOBuffer()
                while index[]<=length(characters) && (isletter(characters[index[]]) || isdigit(characters[index[]]) || characters[index[]]=='_')
                    print(name,characters[index[]]); index[]+=1
                end
                key = String(take!(name))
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
        stop && throw(ArgumentError("unclosed optional route group"))
        String(take!(output))
    end
    pattern = compile()
    Regex("^"*pattern*"(?:/)?\$","i"),keys
end
_routepattern(path::Regex) = path,nothing
function _registerroute(server,method,path,callback,options;websocket=false)
    policy = _options(interception(server.ctx,"std:server"))
    options = _options(options)
    routes = get(policy,:routes,nothing)
    if routes!==nothing && path isa AbstractString && !websocket
        key = uppercase(method)*" "*path
        options = merge(options,_options(get(routes,key,get(routes,Symbol(key),nothing))))
    end
    regexp,keys = _routepattern(path)
    route = Route(server,lowercase(method),path isa Regex ? path : String(path),regexp,keys,string(get(policy,:path,"")),callback,options,Any[],nothing,true)
    collection = websocket ? server.state.websockets : server.state.routes
    route.handle = effect(server.ctx;label=websocket ? "server.ws" : "server.route") do
        push!(collection,route)
        ()->begin
            route.active=false
            filter!(candidate->candidate!==route,collection)
            foreach(socket->HTTP.WebSockets.isclosed(socket) || close(socket),copy(route.clients))
            empty!(route.clients)
            nothing
        end
    end
    route
end
route(server::HTTPServer,method,path,callback;kwargs...) = _registerroute(server,string(method),path,callback,kwargs)
route(callback,server::HTTPServer,method,path;kwargs...) = route(server,method,path,callback;kwargs...)
wsroute(server::HTTPServer,path,callback=nothing;kwargs...) = _registerroute(server,"ws",path,callback,kwargs;websocket=true)
wsroute(callback,server::HTTPServer,path;kwargs...) = wsroute(server,path,callback;kwargs...)
dispose(route::Route) = dispose(route.handle)
middleware(server::HTTPServer,callback) = on(server.ctx,"server/request",callback;prepend=true)
middleware(callback,server::HTTPServer) = middleware(server,callback)
function _matchroute(route::Route,request::ServerRequest)
    route.active || return nothing
    startswith(request.path,route.prefix) || return nothing
    path = chop(request.path;head=length(route.prefix),tail=0)
    capture = match(route.regexp,path)
    capture===nothing && return nothing
    params = if route.keys===nothing
        [capture.match;capture.captures]
    else
        try
            Dict{String,Any}(key=>_percentdecode(value) for (key,value) in zip(route.keys,capture.captures) if value!==nothing)
        catch
            return nothing
        end
    end
    matched = ServerRequest(request.url,request.method,request.path,request.query,request.headers,request.body,params,request.used)
    isbailed(bail(route.server.ctx,"server/route-check",matched,route;thisarg=route.server,filter=_servicefilter(route.server.ctx,"std:server"))) && return nothing
    matched
end
function _dispatchroutes(server,request,response,terminal)
    routes = copy(server.state.routes)
    function advance(index)
        while index<=length(routes)
            route = routes[index]
            index+=1
            route.method in ("all",lowercase(request.method)) || continue
            matched = _matchroute(route,request)
            matched===nothing && continue
            return _awaitresult(waterfall(server.ctx,"server/route-request",matched,response,route;thisarg=server,filter=_servicefilter(server.ctx,"std:server"),terminal=()->route.callback(matched,response,()->advance(index))))
        end
        _awaitresult(terminal())
    end
    result = advance(1)
    if result isa HTTPResponse
        setstatus!(response,result.status)
        response.reason = result.reason
        merge!(response.headers,result.headers)
        setbody!(response,result.body)
    elseif result isa ServerResponse
        setstatus!(response,result.status)
        response.reason = result.reason
        merge!(response.headers,result.headers)
        setbody!(response,result.payload)
    end
    response.claimed && return nothing
    methods = String[]
    wildcard = false
    for route in server.state.routes
        _matchroute(route,request)===nothing && continue
        if route.method=="all"
            wildcard=true
            break
        end
        route.method in methods || push!(methods,route.method)
    end
    if isempty(methods) && !wildcard
        setstatus!(response,404)
    else
        setstatus!(response,request.method=="OPTIONS" ? 204 : 405)
        response.headers["allow"] = wildcard ? "*" : join(methods,", ")
    end
    nothing
end
function dispatchrequest(server::HTTPServer,request::ServerRequest)
    response = ServerResponse()
    try
        _percentdecode(request.path)
    catch
        setstatus!(response,400)
        return response
    end
    try
        _awaitresult(waterfall(server.ctx,"server/request",request,response;thisarg=server,filter=_servicefilter(server.ctx,"std:server"),terminal=()->nothing))
    catch error
        log!(logger(server.ctx),:error,error)
        if !response.claimed
            setstatus!(response,error isa ValidationError ? 422 : 500)
            error isa ValidationError && json!(response,Dict("issues"=>error.issues))
        end
    end
    response
end
dispatchrequest(server::HTTPServer,method,url;kwargs...) = dispatchrequest(server,ServerRequest(method,url;kwargs...))
function _servestream(server,stream)
    incoming = stream.message
    request = ServerRequest(incoming.method,incoming.target;headers=incoming.headers,body=stream)
    if HTTP.WebSockets.isupgrade(incoming)
        return _serverupgrade(server,stream,request)
    end
    response = dispatchrequest(server,request)
    _writeresponse(stream,response)
end
function _writeresponse(stream,response)
    HTTP.setstatus(stream,response.status)
    foreach(header->HTTP.setheader(stream,header),response.headers)
    HTTP.startwrite(stream)
    payload = response.payload
    try
        payload===nothing || _copybody(stream,payload isa Blob ? payload.data : payload)
    finally
        payload isa IO && payload!==stream && close(payload)
    end
end
function _serverupgrade(server,stream,request)
    try
        _percentdecode(request.path)
    catch
        response=ServerResponse();setstatus!(response,400);_writeresponse(stream,response);return
    end
    accepted = Ref(false)
    terminal = ()->begin
        for route in copy(server.state.websockets)
            matched = _matchroute(route,request)
            matched===nothing && continue
            ready = Channel{Any}(1)
            done = Base.Event()
            task = Ref{Any}(nothing)
            accept = ()->begin
                accepted[] && throw(ArgumentError("WebSocket already accepted"))
                accepted[]=true
                task[] = runtask() do
                    try
                        HTTP.WebSockets.upgrade(stream) do socket
                            push!(route.clients,socket)
                            put!(ready,socket)
                            wait(done)
                            HTTP.WebSockets.isclosed(socket) || wait(socket.readtask)
                            filter!(value->value!==socket,route.clients)
                        end
                    catch error
                        isready(ready) || put!(ready,error)
                    end
                end
                socket=take!(ready)
                socket isa Exception && throw(socket)
                socket
            end
            try
                route.callback===nothing ? accept() : _awaitresult(route.callback(matched,accept))
            catch
                foreach(socket->HTTP.WebSockets.isclosed(socket) || close(socket),route.clients)
            finally
                notify(done)
            end
            accepted[] && task[]!==nothing && wait(task[])
            return
        end
    end
    _awaitresult(waterfall(server.ctx,"server/upgrade",request;thisarg=server,filter=_servicefilter(server.ctx,"std:server"),terminal))
    if !accepted[]
        response=ServerResponse();setstatus!(response,404);_writeresponse(stream,response)
    end
    nothing
end

function allowhost(allowed,header)
    (allowed===nothing || allowed===true) && return true
    host = lowercase(something(header,""))
    host = startswith(host,'[') ? first(split(host,']'))*"]" : first(split(host,':'))
    host in ("localhost","127.0.0.1","::1","[::1]") && return true
    allowed===false && return false
    any(allowed) do pattern
        pattern=lowercase(pattern)
        startswith(pattern,'.') ? host==chop(pattern;head=1,tail=0) || endswith(host,pattern) : host==pattern
    end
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
        while !HTTP.WebSockets.isclosed(socket)
            HTTP.WebSockets.send(socket,HTTP.WebSockets.receive(socket))
        end
    end
    http,websocket
end
