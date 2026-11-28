import HTTP
import URIs
import JSON3
import Base64
import Sockets

_servicefilter(owner::Context,name) = context->_realm(context,name)==_realm(owner,name)

include("network/sse.jl")
include("network/http.jl")
include("network/socks.jl")
include("network/server.jl")
include("network/proxy.jl")
include("network/mime-detection.jl")
include("network/static.jl")

export HTTPClient, HTTPResponse, HTTPError, AbortSignal, abort!, request, httpget, httppost, httpput, httppatch, httpdelete, httphead
export resolveurl, resolveconfig, extend, decoder, proxyfactory, bypassproxy, decode, bytes, blob, formdata, Blob, FilePart, FormData, URLForm
export ServerSentEvent, EventStreamParser, feed!, eventstream
export HTTPServer, ServerRequest, ServerResponse, Route, route, wsroute, middleware, dispatchrequest, publicurl, setbody!, setstatus!, json!, text!, inspectbody, accepts
export requestjson
export websocket, OwnedWebSocket, send, receive, allowhost, acl, echo, reverseproxy, proxyurl, forwardheaders, responseheaders, staticfiles
export SOCKSProxy, socks, socksconnect, sockshandshake!
