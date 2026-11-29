import Reseau

"SOCKS endpoint with explicit version and DNS location."
struct SOCKSProxy
    url::URIs.URI
    version::Int
    lookup::Bool
    host::String
    port::Int
    username::String
    password::String
end
function SOCKSProxy(url)
    uri = url isa URIs.URI ? url : URIs.URI(string(url))
    uri.scheme in ("socks","socks4","socks4a","socks5","socks5h") || throw(ArgumentError("unsupported SOCKS scheme"))
    credentials = split(uri.userinfo,':';limit=2)
    port=isempty(uri.port) ? 1080 : parse(Int,uri.port)
    port==0 && (port=1080)
    1<=port<=65535 || throw(ArgumentError("SOCKS port is outside 1:65535"))
    SOCKSProxy(URIs.URI(uri;scheme=uri.scheme=="socks" ? "socks5h" : uri.scheme),uri.scheme in ("socks4","socks4a") ? 4 : 5,uri.scheme in ("socks4","socks5"),uri.host,port,decodeurlcomponent(first(credentials)),length(credentials)>1 ? decodeurlcomponent(last(credentials)) : "")
end
socks(client::HTTPClient) = proxyfactory(client,(:socks,:socks4,:socks4a,:socks5,:socks5h),SOCKSProxy)
function transportrequest(proxy::SOCKSProxy,uri,init,config)
    proxy.version==4 || proxy.lookup ? _socksrequest(proxy,uri,init,config) : transportrequest(proxy.url,uri,init,config)
end
function connectwebsocket(proxy::SOCKSProxy,uri,init)
    if proxy.version==4 || proxy.lookup
        transport=socksconnect(proxy,uri.host,requestport(uri);tls=uri.scheme=="wss")
        target=uri.path*(isempty(uri.query) ? "" : "?"*uri.query)
        HTTP.WebSockets.open(transport;target,host=uri.host,headers=collect(init.headers))
    else
        connectwebsocket(proxy.url,uri,init)
    end
end
_networkport(port) = UInt8[(port>>8)&0xff,port&0xff]
networkbytes(value,width) = [UInt8((value>>(8*shift))&0xff) for shift in width-1:-1:0]
_ipv4bytes(host) = networkbytes(Sockets.getaddrinfo(host,Sockets.IPv4).host,4)
_ipaddress(type,host) = try parse(type,host) catch; nothing; end
encodedaddress(address::Sockets.IPv4,host) = UInt8[1;networkbytes(address.host,4)]
encodedaddress(address::Sockets.IPv6,host) = UInt8[4;networkbytes(address.host,16)]
function encodedaddress(::Nothing,host)
    data=codeunits(host)
    length(data)<=255 || throw(ArgumentError("SOCKS host exceeds 255 bytes"))
    UInt8[3;UInt8(length(data));data]
end
function _socksaddress(host,lookup)
    literal=_ipaddress(Sockets.IPAddr,host)
    address=lookup && literal===nothing ? Sockets.getaddrinfo(host) : literal
    encodedaddress(address,host)
end
function authenticationframe(proxy)
    username,password=codeunits(proxy.username),codeunits(proxy.password)
    max(length(username),length(password))<=255 || throw(ArgumentError("SOCKS credentials exceed 255 bytes"))
    UInt8[1;UInt8(length(username));username;UInt8(length(password));password]
end
authenticateproxy!(io,proxy,::Val{0x00}) = nothing
function authenticateproxy!(io,proxy,::Val{0x02})
    write(io,authenticationframe(proxy))
    read(io,2)==UInt8[1,0] || throw(HTTPError(:PROXY,"SOCKS authentication failed"))
    nothing
end
authenticateproxy!(io,proxy,method) = throw(HTTPError(:PROXY,"SOCKS authentication unavailable"))
proxyaddresslength(io,::Val{0x01}) = 4
proxyaddresslength(io,::Val{0x04}) = 16
proxyaddresslength(io,::Val{0x03}) = Int(read(io,UInt8))
proxyaddresslength(io,kind) = throw(HTTPError(:PROXY,"invalid SOCKS5 address"))
function socks5reply!(io)
    header=read(io,4)
    length(header)==4 && header[1]==5 && header[2]==0 || throw(HTTPError(:PROXY,"SOCKS5 connect rejected"))
    size=proxyaddresslength(io,Val(header[4]))
    length(read(io,size+2))==size+2 || throw(EOFError())
    nothing
end
sockshandshake!(io::IO,proxy::SOCKSProxy,host,port) = handshakeversion!(Val(proxy.version),io,proxy,string(host),port)
handshakeversion!(::Val{4},io,proxy,host,port) = _socks4!(io,proxy,host,port)
function handshakeversion!(::Val{5},io,proxy,host,port)
    credentials = !isempty(proxy.username)
    write(io,credentials ? UInt8[5,2,0,2] : UInt8[5,1,0])
    reply = read(io,2)
    length(reply)==2 && reply[1]==5 || throw(HTTPError(:PROXY,"invalid SOCKS5 greeting"))
    authenticateproxy!(io,proxy,Val(reply[2]))
    write(io,UInt8[5;1;0;_socksaddress(string(host),proxy.lookup);_networkport(port)])
    socks5reply!(io)
    io
end
function _socks4!(io,proxy,host,port)
    address = _ipaddress(Sockets.IPv4,host)
    localdns = proxy.lookup || address !== nothing
    bytes = localdns ? _ipv4bytes(host) : UInt8[0,0,0,1]
    request = UInt8[4;1;_networkport(port);bytes;codeunits(proxy.username);0]
    localdns || append!(request,UInt8[codeunits(host);0])
    write(io,request)
    response = read(io,8)
    length(response)==8 && response[2]==90 || throw(HTTPError(:PROXY,"SOCKS4 connect rejected"))
    io
end
_socksdeadline!(connection,deadline) = nothing
_socksdeadline!(connection::Reseau.TCP.Conn,deadline) = Reseau.TCP.set_deadline!(connection,deadline)
function wrapsockstls(io,host,config)
    configured=config===nothing ? Reseau.TLS.Config(server_name=string(host)) : config
    secure=Reseau.TLS.client(io,configured)
    Reseau.TLS.handshake!(secure)
    secure
end
function socksconnect(proxy::SOCKSProxy,host,port;socket=nothing,tls=false,timeout=10000,tlsconfig=nothing,onconnect=Returns(nothing))
    authority = occursin(':',proxy.host) && !startswith(proxy.host,'[') ? "["*proxy.host*"]" : proxy.host
    io = socket === nothing ? Reseau.TCP.connect("$authority:$(proxy.port)";timeout_ns=round(Int,timeout*1e6)) : socket
    try
        onconnect(io)
        timeout>0 && _socksdeadline!(io,Int64(time_ns())+round(Int64,timeout*1e6))
        sockshandshake!(io,proxy,host,port)
        connection=tls ? wrapsockstls(io,host,tlsconfig) : io
        _socksdeadline!(io,Int64(0))
        connection
    catch
        close(io)
        rethrow()
    end
end

# HTTP.jl does not expose an arbitrary connected-stream client. This narrow adapter
# uses its pinned HTTP/1 parser, while framing, TLS and SOCKS remain native Julia.
mutable struct _ConnectedResponseBody{B<:IO,I,F} <: IO
    body::B
    io::I
    cleanup::F
    closed::Bool
end
Base.isopen(body::_ConnectedResponseBody) = !body.closed && isopen(body.io)
Base.readavailable(body::_ConnectedResponseBody) = readavailable(body.body)
Base.eof(body::_ConnectedResponseBody) = body.closed || eof(body.body)
Base.read(body::_ConnectedResponseBody) = read(body.body)
Base.read(body::_ConnectedResponseBody,count::Integer) = read(body.body,count)
Base.read(body::_ConnectedResponseBody,::Type{UInt8}) = read(body.body,UInt8)
Base.read(body::_ConnectedResponseBody,::Type{String}) = String(read(body.body))
Base.readbytes!(body::_ConnectedResponseBody,bytes::Vector{UInt8},count::Integer=length(bytes)) = readbytes!(body.body,bytes,count)
Base.unsafe_read(body::_ConnectedResponseBody,pointer::Ptr{UInt8},count::UInt) = unsafe_read(body.body,pointer,count)
function Base.close(body::_ConnectedResponseBody)
    if !body.closed
        body.closed=true
        try close(body.body) finally
            try close(body.io) finally body.cleanup() end
        end
    end
    nothing
end
function sockslease(proxy,uri,context)
    connected=Ref{Any}(nothing)
    cancel=()->begin
        connection=connected[]
        connection===nothing || !isopen(connection) || close(connection)
        nothing
    end
    cleanup=()->HTTP._remove_cancel_callback!(context,cancel)
    HTTP._on_cancel!(context,cancel)
    try
        socket=socksconnect(proxy,uri.host,requestport(uri);tls=uri.scheme=="https",onconnect=connection->begin
            connected[]=connection
            HTTP.canceled(context) && close(connection)
            nothing
        end)
        socket,cleanup
    catch
        cleanup();rethrow()
    end
end
function socksrequestheaders(uri,init)
    headers=copy(init.headers)
    get!(headers,"host",uri.host*(isempty(uri.port) ? "" : ":"*uri.port))
    headers["connection"] = "close"
    headers
end
function socksexchange(proxy,uri,init)
    socket,cleanup=sockslease(proxy,uri,init.context)
    try
        body=bodybytes(init.body)
        target=(isempty(uri.path) ? "/" : uri.path)*(isempty(uri.query) ? "" : "?"*uri.query)
        outgoing=HTTP.Request(init.method,target,collect(socksrequestheaders(uri,init)),body)
        HTTP.write_request!(socket,outgoing)
        incoming = HTTP._read_response(socket,outgoing)
        reader = HTTP._BodyIO(incoming.body)
        encoding = HTTP._response_content_encoding(incoming.headers,true)
        decoded = encoding===nothing ? reader : HTTP._decompressor_stream(reader,encoding)
        response=HTTPResponse(incoming.status,_ConnectedResponseBody(decoded,socket,cleanup,false);headers=incoming.headers,url=string(uri),reason=incoming.reason)
        response,body
    catch
        close(socket);cleanup();rethrow()
    end
end
function redirectedrequest(uri,target,init,body,status)
    cross=(uri.scheme,uri.host,uri.port)!=(target.scheme,target.host,target.port)
    rewrite=(status==303 && init.method ∉ ("GET","HEAD")) || (status ∈ (301,302) && init.method=="POST")
    credentials=cross ? ("authorization","proxy-authorization","cookie","host") : ()
    payload=rewrite ? ("content-type","content-length","transfer-encoding") : ()
    retained=setdiff(keys(init.headers),credentials,payload)
    headers=Dict(name=>init.headers[name] for name in retained)
    merge(init,(method=rewrite ? "GET" : init.method,headers,body=rewrite ? nothing : body))
end
function socksredirect(proxy,uri,init,config,response,body,location,redirect,remaining)
    close(response)
    redirect=="error" && throw(HTTPError(nothing,"redirect forbidden"))
    remaining>0 || throw(HTTPError(nothing,"too many redirects"))
    target=URIs.resolvereference(uri,URIs.URI(location))
    following=redirectedrequest(uri,target,init,body,response.status)
    _socksrequest(proxy,target,following,config;redirects=remaining-1)
end
function _socksrequest(proxy,uri,init,config;redirects=20)
    response,body=socksexchange(proxy,uri,init)
    location=get(response.headers,"location",nothing)
    redirect=get(config,:redirect,"follow")
    follow=response.status ∈ (301,302,303,307,308) && location!==nothing && redirect!="manual"
    follow ? socksredirect(proxy,uri,init,config,response,body,location,redirect,redirects) : response
end
