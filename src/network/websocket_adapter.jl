# Pinned HTTP.jl 2.16 WebSocket boundary. Its public close polls every 50 ms.
# The same frame/lock/final-close operations are retained here; read-task
# completion replaces polling, with the same five-second peer deadline.
public closewebsocket, websocketclosed, waitwebsocket
export send, receive
function websocketboundary(callback)
    try
        callback()
    catch
        nothing
    end
end
function writecloseframe!(socket,body)
    lock(socket.closelock) do
        if !socket.writeclosed
            socket.writeclosed=true
            websocketboundary() do
                lock(socket.sendlock) do
                    HTTP.WebSockets.ws_close!(socket.codec;status_code=UInt16(body.code),reason=codeunits(body.reason))
                    HTTP.WebSockets._flush_ws_output_locked!(socket)
                end
            end
        end
    end
    nothing
end
function deadlineclose!(socket)
    socket.readclosed=true
    websocketboundary(socket.close_transport!)
    HTTP.WebSockets._close_channel!(socket)
    nothing
end
function closewebsocket(socket::HTTP.WebSockets.WebSocket,body=HTTP.WebSockets.CloseFrameBody(1000,""))
    writecloseframe!(socket,body)
    if !socket.readclosed && socket.readtask!==nothing
        timer=Timer(_->deadlineclose!(socket),5.0)
        try
            websocketboundary(()->wait(socket.readtask))
        finally
            close(timer)
        end
    end
    close(socket)
    nothing
end

# These are the WebSocket feature's declared lifecycle and message operations.
# Other features do not inspect HTTP.jl's reader task, channel, or close flags.
send(socket::HTTP.WebSockets.WebSocket,value) = HTTP.WebSockets.send(socket,value)
receive(socket::HTTP.WebSockets.WebSocket) = HTTP.WebSockets.receive(socket)
websocketclosed(socket::HTTP.WebSockets.WebSocket) = HTTP.WebSockets.isclosed(socket)
function waitwebsocket(socket::HTTP.WebSockets.WebSocket)
    socket.readtask===nothing || wait(socket.readtask)
    nothing
end
