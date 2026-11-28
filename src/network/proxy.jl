const _hopheaders = Set(("connection","keep-alive","proxy-authenticate","proxy-authorization","proxy-connection","te","trailer","transfer-encoding","upgrade"))
const _reservedrequest = union(_hopheaders,Set(("host","expect")))
const _reservedwebsocket = union(_reservedrequest,Set(("sec-websocket-key","sec-websocket-version","sec-websocket-extensions","sec-websocket-accept","content-length")))
const _reservedresponse = union(_hopheaders,Set(("content-encoding","content-length")))
function _blockedheaders(incoming,reserved)
    union(reserved,Set(lowercase(strip(field)) for field in split(get(incoming,"connection",""),',')))
end
function _headermapping(mapping,isolateOrigin)
    mapping = _headers(mapping)
    for (target,source) in mapping
        (target in _reservedrequest || source in _reservedrequest) && throw(ArgumentError("reserved proxy header in $target => $source"))
        isolateOrigin && source=="cookie" && throw(ArgumentError("isolateOrigin filters the incoming Cookie header"))
        occursin(r"^[!#$%&'*+.^_\x60|~\w-]+$",target) && occursin(r"^[!#$%&'*+.^_\x60|~\w-]+$",source) || throw(ArgumentError("invalid header name"))
    end
    mapping
end
function forwardheaders(incoming,mapping=nothing;isolateOrigin=false,websocket=false)
    incoming = _headers(incoming)
    mapping = _headermapping(mapping,isolateOrigin)
    blocked = _blockedheaders(incoming,websocket ? _reservedwebsocket : _reservedrequest)
    skipped = union(Set(keys(mapping)),Set(values(mapping)),isolateOrigin ? Set(("cookie",)) : Set{String}())
    output = Dict(key=>value for (key,value) in incoming if !(key in blocked) && !(key in skipped))
    for (target,source) in mapping
        (target in blocked || source in blocked || !haskey(incoming,source)) && continue
        output[target] = incoming[source]
    end
    output
end
function responseheaders(incoming;isolateOrigin=false)
    incoming = _headers(incoming)
    blocked = _blockedheaders(incoming,_reservedresponse)
    output = Dict(key=>value for (key,value) in incoming if !(key in blocked))
    if isolateOrigin
        delete!(output,"set-cookie")
        delete!(output,"clear-site-data")
        output["content-security-policy"] = haskey(output,"content-security-policy") ? output["content-security-policy"]*", sandbox" : "sandbox"
        output["x-content-type-options"] = "nosniff"
    end
    output
end
function _proxycontainment(target,uri)
    isempty(target) && return true
    occursin(r"^[a-z][a-z\d+.-]*:$"i,target) && return lowercase(target)==uri.scheme*":"
    base = _normalizeduri(URIs.URI(target))
    startswith(string(uri),string(base)) || return false
    decoded = value -> _normalizeduri(URIs.URI(value;path=replace(value.path,r"(?i)%2f|%5c"=>"/"),query=nothing,fragment=nothing))
    startswith(string(decoded(uri)),string(decoded(base)))
end
function proxyurl(target,requesturl;prefix="",websocket=false)
    target = string(target)
    pathquery = chop(string(requesturl);head=length(prefix),tail=0)
    startswith(pathquery,'/') && (pathquery=chop(pathquery;head=1,tail=0))
    uri = try
        _normalizeduri(URIs.URI(target*pathquery))
    catch
        return nothing
    end
    schemes = websocket ? ("http","https","ws","wss") : ("http","https")
    uri.scheme in schemes && !isempty(uri.host) && _proxycontainment(target,uri) || return nothing
    websocket ? URIs.URI(uri;scheme=replace(uri.scheme,r"^http"=>"ws")) : uri
end
send(socket::HTTP.WebSockets.WebSocket,value) = HTTP.WebSockets.send(socket,value)
receive(socket::HTTP.WebSockets.WebSocket) = HTTP.WebSockets.receive(socket)
_wsclosed(socket::OwnedWebSocket) = !isopen(socket)
_wsclosed(socket::HTTP.WebSockets.WebSocket) = HTTP.WebSockets.isclosed(socket)
function _relaywebsocket(source,destination)
    while !_wsclosed(source) && !_wsclosed(destination)
        send(destination,receive(source))
    end
end
function reverseproxy(server::HTTPServer,client::HTTPClient;target,isolateOrigin=false,requestHeaders=nothing)
    occursin(r"^(?:https?:(?://[^/?#]+(?:/[^?#]*)?/)?)?$"i,target) || throw(ArgumentError("target must be an HTTP URL prefix ending in /, a scheme, or empty"))
    mapping = _headermapping(requestHeaders,isolateOrigin)
    prefix = string(get(_options(interception(server.ctx,"std:server")),:path,""))
    http = route(server,"all","{/*path}") do incoming,response,next
        url = proxyurl(target,incoming.url;prefix)
        url===nothing && return HTTPResponse(400)
        upstream = request(client,url;method=incoming.method,headers=forwardheaders(incoming.headers,mapping;isolateOrigin),data=incoming.method in ("POST","PUT","PATCH") ? incoming.body : nothing)
        HTTPResponse(upstream.status,upstream.body;headers=responseheaders(upstream.headers;isolateOrigin),reason=upstream.reason)
    end
    socket = wsroute(server,"{/*path}") do incoming,accept
        url = proxyurl(target,incoming.url;prefix,websocket=true)
        url===nothing && return nothing
        upstream = try
            websocket(client,url;headers=forwardheaders(incoming.headers,mapping;isolateOrigin,websocket=true))
        catch
            return nothing
        end
        downstream = accept()
        upstreamtask = runtask() do
            try
                _relaywebsocket(upstream,downstream)
            finally
                HTTP.WebSockets.isclosed(downstream) || close(downstream)
            end
        end
        try
            _relaywebsocket(downstream,upstream)
        finally
            close(upstream)
            HTTP.WebSockets.isclosed(downstream) || close(downstream)
            try
                wait(upstreamtask)
            catch
            end
        end
    end
    http,socket
end
