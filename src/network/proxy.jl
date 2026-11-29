const _hopheaders = Set(("connection","keep-alive","proxy-authenticate","proxy-authorization","proxy-connection","te","trailer","transfer-encoding","upgrade"))
const _reservedrequest = union(_hopheaders,Set(("host","expect")))
const _reservedwebsocket = union(_reservedrequest,Set(("sec-websocket-key","sec-websocket-version","sec-websocket-extensions","sec-websocket-accept","content-length")))
const _reservedresponse = union(_hopheaders,Set(("content-encoding","content-length")))
struct BlockedHeaders{C}
    reserved::Set{String}
    connection::C
end
_blockedheaders(incoming,reserved) = BlockedHeaders(reserved,eachsplit(get(incoming,"connection",""),','))
headernameequal(name,field) = length(name)==length(field) && all(pair->first(pair)==lowercase(last(pair)),zip(name,field))
Base.in(name,headers::BlockedHeaders) = name ∈ headers.reserved || any(field->headernameequal(name,strip(field)),headers.connection)
function _headermapping(mapping,isolateOrigin)
    mapping = httpheaders(mapping)
    names = keys(mapping) ∪ values(mapping)
    isdisjoint(names,_reservedrequest) || throw(ArgumentError("reserved proxy header in mapping"))
    !isolateOrigin || "cookie" ∉ values(mapping) || throw(ArgumentError("isolateOrigin filters the incoming Cookie header"))
    all(name->occursin(r"^[!#$%&'*+.^_\x60|~\w-]+$",name),names) || throw(ArgumentError("invalid header name"))
    mapping
end

struct ProxyHeaderPlan
    mapping::Dict{String,String}
    renamed::Set{String}
    isolateorigin::Bool
end
function ProxyHeaderPlan(mapping,isolateorigin::Bool)
    owned = _headermapping(mapping,isolateorigin)
    ProxyHeaderPlan(owned,keys(owned) ∪ values(owned),isolateorigin)
end

function forwardheaders(incoming,mapping=nothing;isolateOrigin=false,websocket=false)
    normalized = httpheaders(incoming)
    plan = ProxyHeaderPlan(mapping,isolateOrigin)
    plannedheaders(normalized,plan;websocket)
end
forwardheaders(incoming,plan::ProxyHeaderPlan;websocket=false) = plannedheaders(httpheaders(incoming),plan;websocket)
function plannedheaders(incoming,plan::ProxyHeaderPlan;websocket=false)
    blocked = _blockedheaders(incoming,websocket ? _reservedwebsocket : _reservedrequest)
    retained = (name=>value for (name,value) in incoming if name ∉ blocked && name ∉ plan.renamed && !(plan.isolateorigin && name=="cookie"))
    mapped = (target=>incoming[source] for (target,source) in plan.mapping if haskey(incoming,source) && source ∉ blocked && target ∉ blocked)
    Dict{String,String}(Iterators.flatten((retained,mapped)))
end
function isolatedheaders(headers)
    retained = Dict(name=>value for (name,value) in headers if name ∉ ("set-cookie","clear-site-data"))
    policy = haskey(headers,"content-security-policy") ? headers["content-security-policy"]*", sandbox" : "sandbox"
    retained["content-security-policy"] = policy
    retained["x-content-type-options"] = "nosniff"
    retained
end
function responseheaders(incoming;isolateOrigin=false)
    incoming = httpheaders(incoming)
    blocked = _blockedheaders(incoming,_reservedresponse)
    retained = Dict(name=>value for (name,value) in incoming if name ∉ blocked)
    isolateOrigin ? isolatedheaders(retained) : retained
end
decodedproxyuri(uri) = normalizedurl(URIs.URI(uri;path=replace(uri.path,r"(?i)%2f|%5c"=>"/"),query=nothing,fragment=nothing))
function prefixedproxyuri(target,uri)
    base = normalizedurl(URIs.URI(target))
    startswith(string(uri),string(base)) && startswith(string(decodedproxyuri(uri)),string(decodedproxyuri(base)))
end
function _proxycontainment(target,uri)
    isempty(target) || (occursin(r"^[a-z][a-z\d+.-]*:$"i,target) ? lowercase(target)==uri.scheme*":" : prefixedproxyuri(target,uri))
end
function parsedproxyuri(value)
    try
        normalizedurl(URIs.URI(value))
    catch
        nothing
    end
end
selectedproxyuri(::Nothing,target,websocket) = nothing
function selectedproxyuri(uri::URIs.URI,target,websocket)
    schemes = websocket ? ("http","https","ws","wss") : ("http","https")
    permitted = uri.scheme ∈ schemes && !isempty(uri.host) && _proxycontainment(target,uri)
    selected = websocket ? URIs.URI(uri;scheme=replace(uri.scheme,r"^http"=>"ws")) : uri
    permitted ? selected : nothing
end
function proxyurl(target,requesturl;prefix="",websocket=false)
    target = string(target)
    pathquery = chop(string(requesturl);head=length(prefix),tail=0)
    suffix = startswith(pathquery,'/') ? chop(pathquery;head=1,tail=0) : pathquery
    selectedproxyuri(parsedproxyuri(target*suffix),target,websocket)
end
function _relaywebsocket(source,destination)
    while !websocketclosed(source) && !websocketclosed(destination)
        send(destination,receive(source))
    end
end
proxyresponse(client,::Nothing,incoming,plan) = HTTPResponse(400)
function proxyresponse(client,url::URIs.URI,incoming,plan)
    body = incoming.method ∈ ("POST","PUT","PATCH") ? incoming.body : nothing
    upstream = request(client,url;method=incoming.method,headers=forwardheaders(incoming.headers,plan),data=body)
    HTTPResponse(upstream.status,upstream.body;headers=responseheaders(upstream.headers;isolateOrigin=plan.isolateorigin),reason=upstream.reason)
end
connectproxywebsocket(client,::Nothing,headers) = nothing
function connectproxywebsocket(client,url::URIs.URI,headers)
    try
        websocket(client,url;headers)
    catch
        nothing
    end
end
function joinrelay(task)
    try
        wait(task)
    catch
        nothing
    end
end
relaypair(::Nothing,accept) = nothing
function relaypair(upstream,accept)
    downstream = accept()
    upstreamtask = runtask() do
        try
            _relaywebsocket(upstream,downstream)
        finally
            closewebsocket(downstream)
        end
    end
    try
        _relaywebsocket(downstream,upstream)
    finally
        close(upstream)
        closewebsocket(downstream)
        joinrelay(upstreamtask)
    end
end
function reverseproxy(server::HTTPServer,client::HTTPClient;target,isolateOrigin=false,requestHeaders=nothing)
    occursin(r"^(?:https?:(?://[^/?#]+(?:/[^?#]*)?/)?)?$"i,target) || throw(ArgumentError("target must be an HTTP URL prefix ending in /, a scheme, or empty"))
    plan = ProxyHeaderPlan(requestHeaders,isolateOrigin)
    scope=routescope(server)
    http = route(server,scope,"all","{/*path}") do incoming,response,next
        proxyresponse(client,proxyurl(target,routeurl(scope,incoming.url)),incoming,plan)
    end
    socket = wsroute(server,scope,"{/*path}") do incoming,accept
        url = proxyurl(target,routeurl(scope,incoming.url);websocket=true)
        headers = forwardheaders(incoming.headers,plan;websocket=true)
        relaypair(connectproxywebsocket(client,url,headers),accept)
    end
    http,socket
end
