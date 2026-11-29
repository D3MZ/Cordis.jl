import Reseau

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
_ipaddress(type,host) = try parse(type,host) catch; nothing; end
writenetwork(io,value::T) where T<:Unsigned = write(io,reinterpret(NTuple{sizeof(T),UInt8},hton(value))...)
writeaddress(io,address::Sockets.IPv4,host) = write(io,0x01)+writenetwork(io,address.host)
writeaddress(io,address::Sockets.IPv6,host) = write(io,0x04)+writenetwork(io,address.host)
function writeaddress(io,::Nothing,host)
    data=codeunits(host)
    length(data)<=255 || throw(ArgumentError("SOCKS host exceeds 255 bytes"))
    write(io,0x03,UInt8(length(data)),data)
end
function writesocksaddress(io,host,lookup)
    literal=_ipaddress(Sockets.IPAddr,host)
    address=lookup && literal===nothing ? Sockets.getaddrinfo(host) : literal
    writeaddress(io,address,host)
end
function proxyfield(io,::Type{T},message) where T<:Unsigned
    try
        ntoh(read(io,T))
    catch error
        error isa EOFError || rethrow()
        throw(HTTPError(:PROXY,message))
    end
end
function authenticateproxy!(io,proxy,::Val{0x02})
    username,password=codeunits(proxy.username),codeunits(proxy.password)
    max(length(username),length(password))<=255 || throw(ArgumentError("SOCKS credentials exceed 255 bytes"))
    write(io,0x01,UInt8(length(username)),username,UInt8(length(password)),password)
    proxyfield(io,UInt16,"SOCKS authentication failed")==0x0100 || throw(HTTPError(:PROXY,"SOCKS authentication failed"))
    nothing
end
authenticateproxy!(io,proxy,::Val{0x00}) = nothing
authenticateproxy!(io,proxy,method) = throw(HTTPError(:PROXY,"SOCKS authentication unavailable"))
const SOCKS_ADDRESS_LENGTHS = Base.ImmutableDict(0x01=>4,0x04=>16)
proxyaddresslength(io,kind::UInt8) = kind==0x03 ? Int(read(io,UInt8)) : get(()->throw(HTTPError(:PROXY,"invalid SOCKS5 address")),SOCKS_ADDRESS_LENGTHS,kind)
function socks5reply!(io)
    header=proxyfield(io,UInt32,"SOCKS5 connect rejected")
    header>>16==0x0500 || throw(HTTPError(:PROXY,"SOCKS5 connect rejected"))
    size=proxyaddresslength(io,UInt8(header & 0xff))
    foreach(_->read(io,UInt8),1:size+2)
    nothing
end
sockshandshake!(io::IO,proxy::SOCKSProxy,host,port) = handshakeversion!(Val(proxy.version),io,proxy,string(host),port)
handshakeversion!(::Val{4},io,proxy,host,port) = _socks4!(io,proxy,host,port)
function handshakeversion!(::Val{5},io,proxy,host,port)
    credentials = !isempty(proxy.username)
    write(io,0x05,credentials ? 0x02 : 0x01,0x00)
    credentials && write(io,0x02)
    reply = proxyfield(io,UInt16,"invalid SOCKS5 greeting")
    reply>>8==5 || throw(HTTPError(:PROXY,"invalid SOCKS5 greeting"))
    authenticateproxy!(io,proxy,Val(UInt8(reply & 0xff)))
    write(io,0x05,0x01,0x00)
    writesocksaddress(io,host,proxy.lookup)
    writenetwork(io,UInt16(port))
    socks5reply!(io)
    io
end
function _socks4!(io,proxy,host,port)
    address = _ipaddress(Sockets.IPv4,host)
    localdns = proxy.lookup || address !== nothing
    address = localdns ? Sockets.getaddrinfo(host,Sockets.IPv4).host : UInt32(1)
    write(io,0x04,0x01)
    writenetwork(io,UInt16(port))
    writenetwork(io,address)
    write(io,proxy.username,0x00)
    localdns || write(io,host,0x00)
    response = proxyfield(io,UInt64,"SOCKS4 connect rejected")
    (response>>48)&0xff==90 || throw(HTTPError(:PROXY,"SOCKS4 connect rejected"))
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
