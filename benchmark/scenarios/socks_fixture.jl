const SOCKS_HTTP_EXPECTED = [
    Any[4,"local","u ser","",true,"/via/socks4?x=1","ok"],
    Any[4,"remote","u ser","",true,"/via/socks4a?x=1","ok"],
    Any[5,"local","u ser","p:ss",true,"/via/socks5?x=1","ok"],
    Any[5,"remote","u ser","p:ss",true,"/via/socks5h?x=1","ok"],
    Any[5,"remote","u ser","p:ss",true,"/via/socks?x=1","ok"],
    Any[5,"remote","u ser","p:ss",true,"/via/existing?x=1",Any["ok",true]],
    Any[5,"remote","u ser","p:ss",true,"/via/tls?x=1",Any["ok",true]],
]

function _socksfixtureheaders(connection)
    lines=String[]
    while true
        line=readline(connection)
        isempty(line) && break
        push!(lines,line)
    end
    lines
end

function _sockstlsfixture()
    certificate=joinpath(@__DIR__,"..","fixtures","socks-cert.pem")
    key=joinpath(@__DIR__,"..","fixtures","socks-key.pem")
    listener=Cordis.Reseau.TCP.listen("127.0.0.1:0")
    port=Int(Cordis.Reseau.TCP.local_addr(listener).port)
    accepted=Ref{Any}(nothing)
    peer=runtask() do
        connection=Cordis.Reseau.TCP.accept(listener);accepted[]=connection
        secure=nothing
        try
            record=_socksfixturehandshake(connection)
            secure=Cordis.Reseau.TLS.server(connection,Cordis.Reseau.TLS.Config(cert_file=certificate,key_file=key))
            Cordis.Reseau.TLS.handshake!(secure)
            headers=_socksfixtureheaders(secure);target=String(split(first(headers))[2])
            write(secure,"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
            record,target
        finally
            secure===nothing ? close(connection) : close(secure)
        end
    end
    try
        secure=socksconnect(SOCKSProxy("socks5h://u%20ser:p%3Ass@127.0.0.1:$port"),"localhost",443;
            tls=true,tlsconfig=Cordis.Reseau.TLS.Config(server_name="localhost",ca_file=certificate))
        body=try
            outgoing=HTTP.Request("GET","/via/tls?x=1",["host"=>"localhost","connection"=>"close"],UInt8[])
            HTTP.write_request!(secure,outgoing);incoming=HTTP._read_response(secure,outgoing)
            String(read(HTTP._BodyIO(incoming.body)))
        finally close(secure) end
        record,target=fetch(peer)
        Any[record.version,record.kind,record.username,record.password,record.port==443,target,Any[body,secure isa Cordis.Reseau.TLS.Conn]]
    finally
        accepted[]===nothing || !isopen(accepted[]) || close(accepted[])
        close(listener)
    end
end
function _socksfixtureaddress(connection,kind)
    kind==1 && return join(Int.(read(connection,4)),'.')
    kind==3 && return String(read(connection,Int(read(connection,UInt8))))
    if kind==4
        bytes=read(connection,16)
        return string(Sockets.IPv6(foldl((value,byte)->(value<<8)|byte,bytes;init=UInt128(0))))
    end
    error("unexpected SOCKS address type")
end
function _socksfixturehandshake(connection)
    version=Int(read(connection,UInt8));username="";password="";host="";port=0
    if version==4
        header=read(connection,7)
        header[1]==1 || error("SOCKS4 command must be CONNECT")
        port=Int(header[2])*256+Int(header[3]);address=header[4:7]
        username=String(readuntil(connection,UInt8(0)))
        host=address[1:3]==UInt8[0,0,0] && address[4]!=0 ? String(readuntil(connection,UInt8(0))) : join(Int.(address),'.')
        write(connection,UInt8[0,90,0,0,127,0,0,1])
    elseif version==5
        methods=read(connection,Int(read(connection,UInt8)))
        0x02 in methods || error("expected username/password negotiation")
        write(connection,UInt8[5,2])
        read(connection,UInt8)==1 || error("invalid authentication version")
        username=String(read(connection,Int(read(connection,UInt8))))
        password=String(read(connection,Int(read(connection,UInt8))))
        write(connection,UInt8[1,0])
        header=read(connection,4)
        header[1:3]==UInt8[5,1,0] || error("invalid SOCKS5 CONNECT header")
        host=_socksfixtureaddress(connection,header[4]);bytes=read(connection,2);port=Int(bytes[1])*256+Int(bytes[2])
        write(connection,UInt8[5,0,0,1,127,0,0,1,0,0])
    else
        error("unexpected SOCKS version")
    end
    kind=try parse(Sockets.IPAddr,host);"local" catch;"remote" end
    (version=version,kind=kind,username=username,password=password,port=port,host=host)
end

function _sockshttpfixture(callback)
    listener=Sockets.listen(Sockets.localhost,0);origin=Sockets.listen(Sockets.localhost,0)
    proxyport=Int(Sockets.getsockname(listener)[2]);originport=Int(Sockets.getsockname(origin)[2])
    accepted=Ref{Any}(nothing);backend=Ref{Any}(nothing);bridge=Ref{Any}(nothing)
    originwork=runtask() do
        connection=Sockets.accept(origin);backend[]=connection
        try
            headers=_socksfixtureheaders(connection)
            target=split(first(headers))[2]
            write(connection,"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n1\r\no\r\n1\r\nk\r\n0\r\n\r\n")
            String(target)
        finally close(connection) end
    end
    proxywork=runtask() do
        connection=Sockets.accept(listener);accepted[]=connection
        try
            record=_socksfixturehandshake(connection)
            headers=_socksfixtureheaders(connection)
            target=String(split(first(headers))[2])
            upstream=Sockets.connect(Sockets.localhost,originport);bridge[]=upstream
            try
                write(upstream,join(headers,"\r\n")*"\r\n\r\n")
                write(connection,read(upstream))
            finally close(upstream) end
            (record,target)
        finally close(connection) end
    end
    try
        body=callback(proxyport,originport)
        record,target=fetch(proxywork);originrequest=fetch(originwork)
        target==originrequest || error("SOCKS fixture did not forward the original HTTP target")
        Any[record.version,record.kind,record.username,record.password,record.port==originport,target,body]
    finally
        foreach(connection->connection===nothing || !isopen(connection) || close(connection),(accepted[],backend[],bridge[]))
        close(listener);close(origin)
    end
end

function sockshttpwitness(http)
    socks(http)
    results=map(("socks4","socks4a","socks5","socks5h","socks")) do scheme
        _sockshttpfixture() do proxyport,originport
            host=scheme in ("socks4","socks5") ? "localhost" : "unresolved.cordis.invalid"
            proxy="$scheme://u%20ser:p%3Ass@127.0.0.1:$proxyport"
            httpget(http,"http://$host:$originport/via/$scheme?x=1";proxyAgent=proxy,noProxy=String[],responseType=:text)
        end
    end |> collect
    existing=_sockshttpfixture() do proxyport,originport
        connection=Cordis.Reseau.TCP.connect("127.0.0.1:$proxyport")
        tunneled=socksconnect(SOCKSProxy("socks5h://u%20ser:p%3Ass@127.0.0.1:$proxyport"),"unresolved.cordis.invalid",originport;socket=connection)
        try
            outgoing=HTTP.Request("GET","/via/existing?x=1",["host"=>"unresolved.cordis.invalid:$originport","connection"=>"close"],UInt8[])
            HTTP.write_request!(tunneled,outgoing)
            incoming=HTTP._read_response(tunneled,outgoing)
            Any[String(read(HTTP._BodyIO(incoming.body))),tunneled===connection]
        finally close(tunneled) end
    end
    push!(results,existing)
    push!(results,_sockstlsfixture())
    results
end
