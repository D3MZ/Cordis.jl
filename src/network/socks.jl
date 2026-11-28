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
    SOCKSProxy(URIs.URI(uri;scheme=uri.scheme=="socks" ? "socks5h" : uri.scheme),uri.scheme in ("socks4","socks4a") ? 4 : 5,uri.scheme in ("socks4","socks5"),uri.host,port,_percentdecode(first(credentials)),length(credentials)>1 ? _percentdecode(last(credentials)) : "")
end
socks(client::HTTPClient) = proxyfactory(client,(:socks,:socks4,:socks4a,:socks5,:socks5h),SOCKSProxy)
_networkport(port) = UInt8[(port>>8)&0xff,port&0xff]
_ipv4bytes(host) = parse.(UInt8,split(string(Sockets.getaddrinfo(host,Sockets.IPv4)),'.'))
_ipaddress(type,host) = try parse(type,host) catch; nothing; end
function _socksaddress(host,lookup)
    address = _ipaddress(Sockets.IPAddr,host)
    lookup && address === nothing && (address=Sockets.getaddrinfo(host))
    address isa Sockets.IPv4 && return UInt8[1;_ipv4bytes(string(address))]
    address isa Sockets.IPv6 && return UInt8[4;[UInt8((address.host>>(8*shift))&0xff) for shift in 15:-1:0]]
    data = codeunits(host)
    length(data)<=255 || throw(ArgumentError("SOCKS host exceeds 255 bytes"))
    UInt8[3;UInt8(length(data));data]
end
function sockshandshake!(io::IO,proxy::SOCKSProxy,host,port)
    proxy.version==4 && return _socks4!(io,proxy,string(host),port)
    credentials = !isempty(proxy.username)
    write(io,credentials ? UInt8[5,2,0,2] : UInt8[5,1,0])
    reply = read(io,2)
    length(reply)==2 && reply[1]==5 || throw(HTTPError(:PROXY,"invalid SOCKS5 greeting"))
    if reply[2]==2
        username,password = codeunits(proxy.username),codeunits(proxy.password)
        max(length(username),length(password))<=255 || throw(ArgumentError("SOCKS credentials exceed 255 bytes"))
        write(io,UInt8[1;UInt8(length(username));username;UInt8(length(password));password])
        read(io,2)==UInt8[1,0] || throw(HTTPError(:PROXY,"SOCKS authentication failed"))
    elseif reply[2]!=0
        throw(HTTPError(:PROXY,"SOCKS authentication unavailable"))
    end
    write(io,UInt8[5;1;0;_socksaddress(string(host),proxy.lookup);_networkport(port)])
    header = read(io,4)
    length(header)==4 && header[1]==5 && header[2]==0 || throw(HTTPError(:PROXY,"SOCKS5 connect rejected"))
    size = header[4]==1 ? 4 : header[4]==4 ? 16 : header[4]==3 ? Int(read(io,UInt8)) : throw(HTTPError(:PROXY,"invalid SOCKS5 address"))
    length(read(io,size+2))==size+2 || throw(EOFError())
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
function socksconnect(proxy::SOCKSProxy,host,port;socket=nothing,tls=false,timeout=10000,tlsconfig=nothing,onconnect=Returns(nothing))
    authority = occursin(':',proxy.host) && !startswith(proxy.host,'[') ? "["*proxy.host*"]" : proxy.host
    io = socket === nothing ? Reseau.TCP.connect("$authority:$(proxy.port)";timeout_ns=round(Int,timeout*1e6)) : socket
    try
        onconnect(io)
        timeout>0 && _socksdeadline!(io,Int64(time_ns())+round(Int64,timeout*1e6))
        sockshandshake!(io,proxy,host,port)
        if !tls
            _socksdeadline!(io,Int64(0))
            return io
        end
        config = tlsconfig === nothing ? Reseau.TLS.Config(server_name=string(host)) : tlsconfig
        secure = Reseau.TLS.client(io,config)
        Reseau.TLS.handshake!(secure)
        _socksdeadline!(io,Int64(0))
        secure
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
    body.closed && return
    body.closed=true
    try close(body.body) finally
        try close(body.io) finally body.cleanup() end
    end
    nothing
end
function _socksrequest(proxy,uri,init,config;redirects=20)
    port = isempty(uri.port) ? (uri.scheme=="https" ? 443 : 80) : parse(Int,uri.port)
    connected=Ref{Any}(nothing)
    cancel=()->begin
        connection=connected[]
        connection===nothing || !isopen(connection) || close(connection)
        nothing
    end
    cleanup=()->HTTP._remove_cancel_callback!(init.context,cancel)
    HTTP._on_cancel!(init.context,cancel)
    local socket
    try
        socket = socksconnect(proxy,uri.host,port;tls=uri.scheme=="https",onconnect=connection->begin
            connected[]=connection
            HTTP.canceled(init.context) && close(connection)
            nothing
        end)
    catch
        cleanup();rethrow()
    end
    headers = copy(init.headers)
    get!(headers,"host",uri.host*(isempty(uri.port) ? "" : ":"*uri.port))
    headers["connection"] = "close"
    body = _bodybytes(init.body)
    target = (isempty(uri.path) ? "/" : uri.path)*(isempty(uri.query) ? "" : "?"*uri.query)
    outgoing = HTTP.Request(init.method,target,collect(headers),body)
    local response
    try
        HTTP.write_request!(socket,outgoing)
        incoming = HTTP._read_response(socket,outgoing)
        reader = HTTP._BodyIO(incoming.body)
        encoding = HTTP._response_content_encoding(incoming.headers,true)
        decoded = encoding===nothing ? reader : HTTP._decompressor_stream(reader,encoding)
        response = HTTPResponse(incoming.status,_ConnectedResponseBody(decoded,socket,cleanup,false);headers=incoming.headers,url=string(uri),reason=incoming.reason)
    catch
        close(socket);cleanup();rethrow()
    end
    location = get(response.headers,"location",nothing)
    redirect = get(config,:redirect,"follow")
    if response.status in (301,302,303,307,308) && location!==nothing && redirect!="manual"
        close(response)
        redirect=="error" && throw(HTTPError(nothing,"redirect forbidden"))
        redirects>0 || throw(HTTPError(nothing,"too many redirects"))
        target=URIs.resolvereference(uri,URIs.URI(location))
        headers=copy(init.headers)
        if (uri.scheme,uri.host,uri.port)!=(target.scheme,target.host,target.port)
            foreach(name->delete!(headers,name),("authorization","proxy-authorization","cookie","host"))
        end
        rewrite=(response.status==303 && !(init.method in ("GET","HEAD"))) || (response.status in (301,302) && init.method=="POST")
        if rewrite
            foreach(name->delete!(headers,name),("content-type","content-length","transfer-encoding"))
        end
        following=merge(init,(method=rewrite ? "GET" : init.method,headers=headers,body=rewrite ? nothing : body))
        return _socksrequest(proxy,target,following,config;redirects=redirects-1)
    end
    response
end
