public connectwebsocket

struct OwnedWebSocket{W,H}
    socket::W
    handle::H
end
send(socket::OwnedWebSocket,value) = send(socket.socket,value)
function receive(socket::OwnedWebSocket)
    try
        receive(socket.socket)
    catch
        websocketclosed(socket.socket) && dispose(socket.handle)
        rethrow()
    end
end
Base.close(socket::OwnedWebSocket) = dispose(socket.handle)
Base.isopen(socket::OwnedWebSocket) = !websocketclosed(socket.socket)
websocketclosed(socket::OwnedWebSocket) = !isopen(socket)
Base.wait(socket::OwnedWebSocket) = waitwebsocket(socket.socket)
function ownwebsocket(context,socket)
    handle=try
        effect(context;label="websocket") do
            () -> closewebsocket(socket,HTTP.WebSockets.CloseFrameBody(1000,"context disposed"))
        end
    catch
        closewebsocket(socket)
        rethrow()
    end
    owned=OwnedWebSocket(socket,handle)
    runtask() do
        waitwebsocket(socket)
        dispose(handle)
    end
    owned
end
websocket(client::HTTPClient,url;kwargs...) = httpupgrade(ownwebsocket,connectwebsocket,client,url,httpoptions(kwargs))
connectwebsocket(proxy,uri,init) = HTTP.WebSockets.open(string(uri);headers=collect(init.headers),proxy=proxyuri(proxy),cookies=false)
