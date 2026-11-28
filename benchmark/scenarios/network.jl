using Cordis, JSON3
import Base64, HTTP, URIs, Sockets
import Cordis: send
include("socks_fixture.jl")

struct NetworkReadProvider <: Cordis.FsProvider
    source::Cordis.MemoryFileSystem
end
Cordis.fsread(provider::NetworkReadProvider,location::Cordis.Location;options...) = Cordis.fsread(provider.source,location;options...)

const NETWORK_MIME_FIXTURES = JSON3.read(read(joinpath(@__DIR__,"..","fixtures","mime-detection.json"),String),Dict{String,Any})["cases"]
const NETWORK_MIME_INPUTS = [Base64.base64decode(fixture["base64"]) for fixture in NETWORK_MIME_FIXTURES]
const NETWORK_MIME_EXPECTED = [fixture["expected"] for fixture in NETWORK_MIME_FIXTURES]
function _networkmimeobservations()
    map(NETWORK_MIME_INPUTS) do data
        stream=IOBuffer(data;read=true,write=false)
        try
            detected=detectfiletype(stream)
            detected===nothing ? Any["unknown",nothing,nothing] : Any["detected",detected.ext,detected.mime]
        catch error
            error isa InterruptException && rethrow()
            Any["error",nothing,nothing]
        finally
            close(stream)
        end
    end
end

function _networkcase!(callback,cases,id,expected;server=false)
    cases[id]=(run=()->begin
        context=Context()
        try
            wait(use(context,HTTPClient))
            client=service(context,"std:http")
            endpoint=server ? HTTPServer(context) : nothing
            callback(context,client,endpoint)
        finally
            wait(dispose(context))
        end
    end,expected=expected)
end
_networkurl(server,path="")=publicurl(server)*path
_networkstatus(client,url;kwargs...)=begin
    response=request(client,url;kwargs...)
    result=response.status
    close(response)
    result
end
function _networkjson(client,url;kwargs...)
    httpget(client,url;responseType=:json,kwargs...)
end

function registernetwork!(cases)
    _networkcase!(cases,"H01",["https://example.com/b?old=1&q=a+b&n=2","wss://example.com/chat","GET","pAtCh"]) do ctx,http,server
        config=(baseUrl="https://example.com/api/",params=(q="a b",n=2,skip=nothing))
        methods=String[]
        on(ctx,"http/fetch",(url,init,config,next)->(push!(methods,init.method);HTTPResponse(200)))
        request(http,"http://fixture/";method="get");request(http,"http://fixture/";method="pAtCh")
        [string(resolveurl("../b?old=1",config)),string(resolveurl("https://example.com/chat";websocket=true)),methods...]
    end
    _networkcase!(cases,"H02",["request",["a","b","shared"],["request"],true,"manual"]) do ctx,http,server
        base=extend(http;(baseUrl="https://example.com",headers=Dict("a"=>"1","shared"=>"old"))...)
        extended=extend(base;headers=Dict("b"=>"2","shared"=>"new"))
        bound=scoped(extended,intercept(ctx,"std:http",Dict("baseUrl"=>"scope","headers"=>Dict("scoped"=>"yes"))))
        config=resolveconfig(bound,(baseUrl="request",headers=Dict("request"=>"yes"),keepAlive=true,redirect="manual"))
        [config[:baseUrl],sort(collect(keys(extended.config[:headers]))),sort(collect(keys(config[:headers]))),config[:keepAlive],config[:redirect]]
    end
    _networkcase!(cases,"H03",[400,"yes",fill("STATUS_ERROR",5)]) do ctx,http,server
        on(ctx,"http/fetch",(url,init,config,next)->HTTPResponse(400,"bad";headers=Dict("x-marker"=>"yes")))
        raw=request(http,"http://fixture/").status
        head=httphead(http,"http://fixture/")["x-marker"]
        errors=String[]
        for callback in (() -> httpget(http,"http://fixture/"),()->httpdelete(http,"http://fixture/"),()->httppost(http,"http://fixture/","x"),()->httpput(http,"http://fixture/","x"),()->httppatch(http,"http://fixture/","x"))
            try callback() catch error; push!(errors,string(error.code)); end
        end
        [raw,head,errors]
    end
    _networkcase!(cases,"H04",["{\"x\":1}","application/json","abc","x=a+b","v",["sample.txt","application/octet-stream",[0,1]],"stream","custom"];server=true) do ctx,http,server
        route(server,"post","/") do req,res,next
            json!(res,Dict("body"=>String(req),"type"=>get(req.headers,"content-type","")))
            nothing
        end
        url=_networkurl(server,"/")
        object=httppost(http,url,Dict("x"=>1))
        raw=httppost(http,url,UInt8[97,98,99])
        encoded=httppost(http,url,URLForm(["x"=>"a b"]))
        form=httppost(http,url,FormData(["x"=>"v","file"=>FilePart(UInt8[0,1],"sample.txt")]))
        parts=formdata(HTTPResponse(200,form["body"];headers=Dict("content-type"=>form["type"])))
        stream=httppost(http,url,IOBuffer("stream"))
        custom=httppost(http,url,Dict("x"=>1);headers=Dict("content-type"=>"custom"))
        decoded=Dict(parts);uploaded=decoded["file"]
        [object["body"],object["type"],raw["body"],encoded["body"],decoded["x"],[uploaded.name,uploaded.type,Int.(uploaded.data)],stream["body"],custom["type"]]
    end
    _networkcase!(cases,"H05",[1,"hi",[1,2],"text/plain","stream","custom",true]) do ctx,http,server
        value=decode(http,HTTPResponse(200,"{\"a\":1}";headers=Dict("content-type"=>"application/json")))["a"]
        text=decode(http,HTTPResponse(200,"hi";headers=Dict("content-type"=>"text/plain")))
        binary=decode(http,HTTPResponse(200,UInt8[1,2]))
        object=decode(http,HTTPResponse(200,"b";headers=Dict("content-type"=>"text/plain"),config=(responseType=:blob,)))
        stream=decode(http,HTTPResponse(200,"stream";config=(responseType=:stream,)))
        custom=httpget(http,"data:,";responseType=_->"custom")
        old=decoder(http,:temporary,_->1)
        decoder(http,:temporary,_->2)
        dispose(old)
        [value,text,Int.(binary),object.type,read(stream,String),custom,!haskey(http.decoders,:temporary)]
    end
    _networkcase!(cases,"H06",["a","b","transport","b-end","a-end","ok"]) do ctx,http,server
        output=String[]
        on(ctx,"http/fetch") do url,init,config,next
            push!(output,"a");result=next();push!(output,"a-end");result
        end
        on(ctx,"http/fetch") do url,init,config,next
            push!(output,"b");result=next();push!(output,"b-end");result
        end
        on(ctx,"http/fetch") do url,init,config,next
            push!(output,"transport");HTTPResponse(200,"ok";headers=Dict("content-type"=>"text/plain"))
        end
        push!(output,httpget(http,"http://fixture/"));output
    end
    _networkcase!(cases,"H07",["caller","TIMEOUT","late-body"];server=true) do ctx,http,server
        signal=AbortSignal();abort!(signal,ErrorException("caller"))
        caller=try request(http,"http://fixture/";signal);"" catch error;error.msg;end
        route(server,"get","/slow") do req,res,next
            sleep(0.02);text!(res,"slow");nothing
        end
        timeout=try httpget(http,_networkurl(server,"/slow");timeout=2);"" catch error;string(error.code);end
        # The response arrives before the delayed body becomes available.
        bodyserver=HTTP.listen!("127.0.0.1",0) do stream
            HTTP.setstatus(stream,200);HTTP.setheader(stream,"content-type"=>"text/plain")
            HTTP.startwrite(stream);write(stream,"late-");flush(stream);sleep(0.1);write(stream,"body")
        end
        bodyurl="http://127.0.0.1:$(HTTP.port(bodyserver))/"
        httpget(http,bodyurl)
        late=try httpget(http,bodyurl;timeout=50) finally close(bodyserver);end
        [caller,timeout,late]
    end
    _networkcase!(cases,"H08",["hello world","Julia","local",405]) do ctx,http,server
        path,stream=mktemp();write(stream,"local");close(stream)
        try
            url="file://"*path
            [httpget(http,"data:text/plain,hello%20world"),String(httpget(http,"data:;base64,SnVsaWE=")),String(httpget(http,url)),_networkstatus(http,url;method="POST")]
        finally
            rm(path)
        end
    end
    _networkcase!(cases,"H09",[[true,true,true,false,true],true]) do ctx,http,server
        proxyfactory(http,:bench,_->(marker=true,))
        on(ctx,"http/fetch",(url,init,config,next)->HTTPResponse(200,JSON3.write(init.proxy===nothing);headers=Dict("content-type"=>"application/json")))
        fixtures=[("https://api.example.com",[".example.com"]),("http://x:80",["*"]),("http://example.com:81",["example.com:81"]),("http://example.com:82",["example.com:81"]),("http://[::1]:80",["::1"])]
        observations=[httpget(http,url;proxyAgent="bench://proxy",noProxy) for (url,noProxy) in fixtures]
        old=proxyfactory(http,:custom,identity);proxyfactory(http,:custom,identity);dispose(old)
        [observations,!haskey(http.proxies,:custom)]
    end
    _networkcase!(cases,"H10",["text",[1,2],true];server=true) do ctx,http,server
        echo(server;path="/echo")
        socket=websocket(http,_networkurl(server,"/echo"))
        send(socket,"text");text=receive(socket)
        send(socket,UInt8[1,2]);binary=receive(socket)
        close(socket)
        [text,Int.(binary),!isopen(socket)]
    end
    _networkcase!(cases,"H11",[[["update","你\n好","7",1000],["message","next","7",1000],["message","\ufffd\ufffd\ufffd","7",1000]],true]) do ctx,http,server
        parser=EventStreamParser()
        output=ServerSentEvent[]
        payload=[codeunits("\ufeffid: 7\r\nretry: 1000\r\nevent: update\r\ndata: 你\r\ndata:好\r\n\r\ndata: next\nretry: bad\nid: bad\0\n\ndata: ");UInt8[0xed,0xa0,0x80];codeunits("\n\n data: ignored\ndata: unfinished")]
        for byte in payload;feed!(parser,UInt8[byte],output);end
        source=IOBuffer("data: first\n\n");stream=eventstream(source);iterate(stream);close(stream)
        [[[item.event,item.data,item.id,item.retry] for item in output],!isopen(source)]
    end
    _networkcase!(cases,"H12",SOCKS_HTTP_EXPECTED) do ctx,http,server
        sockshttpwitness(http)
    end
    _networkcase!(cases,"H13",[true,"https://public.example/prefix",404];server=true) do ctx,http,server
        bound=scoped(HTTPServer(server.ctx,server.state,merge(server.config,Dict(:publicUrl=>"https://public.example/"))),intercept(ctx,"std:server",Dict("path"=>"/prefix")))
        [server.state.port>0,publicurl(bound),_networkstatus(http,_networkurl(server,"/"))]
    end
    _networkcase!(cases,"H14",["hello world","a/b","42",400,404];server=true) do ctx,http,server
        route(server,"get","/param/:name",(req,res,next)->(text!(res,req.params["name"]);nothing))
        route(server,"get","/wild/*path",(req,res,next)->(text!(res,req.params["path"]);nothing))
        route(server,"get",r"^/regex/(\d+)$",(req,res,next)->(text!(res,req.params[2]);nothing))
        [httpget(http,_networkurl(server,"/param/hello%20world")),httpget(http,_networkurl(server,"/wild/a/b")),httpget(http,_networkurl(server,"/regex/42")),_networkstatus(http,_networkurl(server,"/bad%ZZ")),_networkstatus(http,_networkurl(server,"/other"))]
    end
    _networkcase!(cases,"H15",["middleware","check","hook","route","hook-end","middleware-end","ok"];server=true) do ctx,http,server
        output=String[]
        middleware(server) do req,res,next
            push!(output,"middleware");next();push!(output,"middleware-end");nothing
        end
        on(ctx,"server/route-check",(req,route)->(push!(output,"check");nothing))
        on(ctx,"server/route-request") do req,res,route,next
            push!(output,"hook");next();push!(output,"hook-end");nothing
        end
        route(server,"get","/",(req,res,next)->(push!(output,"route");text!(res,"ok");nothing))
        push!(output,httpget(http,_networkurl(server,"/")));output
    end
    _networkcase!(cases,"H16",[405,"get, post",204,"get, post",404,2];server=true) do ctx,http,server
        route(server,"get","/x",(req,res,next)->nothing)
        route(server,"post","/x",(req,res,next)->nothing)
        checks=Ref(0)
        on(ctx,"server/route-check",(req,route)->(req.path=="/veto" ? (checks[]+=1;true) : nothing))
        route(server,"get","/veto",(req,res,next)->(text!(res,"no");nothing))
        first=request(http,_networkurl(server,"/x");method="PUT")
        options=request(http,_networkurl(server,"/x");method="OPTIONS")
        veto=_networkstatus(http,_networkurl(server,"/veto"))
        result=[first.status,first.headers["allow"],options.status,options.headers["allow"],veto,checks[]]
        close(first);close(options);result
    end
    _networkcase!(cases,"H17",[3,"application/json","scoped"];server=true) do ctx,http,server
        scope=scoped(server,intercept(ctx,"std:server",Dict("routes"=>Dict("POST /"=>Dict("tag"=>"scoped")))))
        registered=route(scope,"post","/") do req,res,next
            value=Cordis.requestjson(req,data->runtask(()->data["x"]+1))
            json!(res,Dict("value"=>value,"accept"=>accepts(req,"text/plain","application/json")))
            nothing
        end
        result=httppost(http,_networkurl(server,"/"),Dict("x"=>2);headers=Dict("accept"=>"application/json"))
        [result["value"],result["accept"],registered.options[:tag]]
    end
    _networkcase!(cases,"H18",[201,"kept","replacement","text/plain;charset=UTF-8",true];server=true) do ctx,http,server
        route(server,"get","/") do req,res,next
            setstatus!(res,201);res.headers["x-marker"]="kept";text!(res,"first");text!(res,"replacement");nothing
        end
        response=request(http,_networkurl(server,"/"))
        form=ServerResponse();setbody!(form,FormData(["x"=>"1"]));setbody!(form,FormData(["x"=>"2"]))
        valid=String(last(only(formdata(form))))=="2"
        [response.status,response.headers["x-marker"],String(response),response.headers["content-type"],valid]
    end
    _networkcase!(cases,"H19",["streamed","streamed","streamed"];server=true) do ctx,http,server
        inspected=String[]
        route(server,"get","/") do req,res,next
            setbody!(res,IOBuffer("streamed"));push!(inspected,String(res));push!(inspected,String(res));nothing
        end
        outgoing=String(request(http,_networkurl(server,"/")));[inspected;outgoing]
    end
    _networkcase!(cases,"H20",[500,422,202,"kept"];server=true) do ctx,http,server
        route(server,"get","/error",(req,res,next)->error("ordinary"))
        route(server,"get","/invalid",(req,res,next)->throw(ValidationError(Any["invalid"])))
        route(server,"get","/claimed") do req,res,next
            setstatus!(res,202);text!(res,"kept");error("after response")
        end
        failure=_networkstatus(http,_networkurl(server,"/error"))
        validation=_networkstatus(http,_networkurl(server,"/invalid"))
        claimed=request(http,_networkurl(server,"/claimed"))
        [failure,validation,claimed.status,String(claimed)]
    end
    _networkcase!(cases,"H21",Any[200,404,true];server=true) do ctx,http,server
        item=route(server,"get","/",(req,res,next)->(text!(res,"ok");nothing))
        before=_networkstatus(http,_networkurl(server,"/"));dispose(item)
        after=_networkstatus(http,_networkurl(server,"/"))
        socketroute=wsroute(server,"/socket")
        socket=websocket(http,_networkurl(server,"/socket"));dispose(socketroute)
        wait(socket.socket.readtask)
        Any[before,after,!isopen(socket)]
    end
    _networkcase!(cases,"H22",Any[true,true,false,true,404,200];server=true) do ctx,http,server
        acl(server,false)
        route(server,"get","/private",(req,res,next)->(text!(res,"ok");nothing))
        route(server,"get","/public",(req,res,next)->(text!(res,"ok");nothing);allowedHosts=true)
        Any[allowhost(true,"elsewhere"),allowhost(false,"localhost:80"),allowhost(false,"remote.example"),allowhost([".example.com"],"a.example.com:80"),_networkstatus(http,_networkurl(server,"/private");headers=Dict("host"=>"remote.example")),_networkstatus(http,_networkurl(server,"/public");headers=Dict("host"=>"remote.example"))]
    end
    _networkcase!(cases,"H23",["payload","custom/type","echo",[4,5]];server=true) do ctx,http,server
        echo(server;path="/echo")
        response=request(http,_networkurl(server,"/echo");method="POST",data="payload",headers=Dict("content-type"=>"custom/type"))
        socket=websocket(http,_networkurl(server,"/echo"));send(socket,"echo");text=receive(socket);send(socket,UInt8[4,5]);binary=receive(socket);close(socket)
        [String(response),response.headers["content-type"],text,Int.(binary)]
    end
    _networkcase!(cases,"H24",["https://example.com/api/a%2Fb?q=1",true,true,true]) do ctx,http,server
        on(ctx,"http/fetch",(url,init,config,next)->HTTPResponse(200,string(url)))
        function probe(target,path)
            scope=isolate(ctx,"std:server")
            endpoint=HTTPServer(scope;listen=false)
            handler=first(reverseproxy(endpoint,http;target)).callback
            handler(ServerRequest("GET",path),nothing,()->nothing)
        end
        [String(probe("https://example.com/api/","/a%2Fb?q=1")),probe("https://example.com/api/","/../escape").status==400,probe("https://example.com/api/","/..%2Fescape").status==400,String(probe("https:","///example.com/x"))=="https://example.com/x"]
    end
    _networkcase!(cases,"H25",[Dict("a"=>"two","b"=>"one","keep"=>"yes"),true]) do ctx,http,server
        on(ctx,"http/fetch",(url,init,config,next)->HTTPResponse(200,JSON3.write(init.headers);headers=Dict("content-type"=>"application/json")))
        endpoint=HTTPServer(ctx;listen=false)
        registered=first(reverseproxy(endpoint,http;target="https://example.com/",requestHeaders=Dict("a"=>"b","b"=>"a")))
        source=Dict("a"=>"one","b"=>"two","connection"=>"drop","drop"=>"no","host"=>"host","keep"=>"yes")
        response=registered.callback(ServerRequest("GET","/";headers=source),nothing,()->nothing)
        output=JSON3.read(String(response))
        rejected=try reverseproxy(endpoint,http;target="https://example.com/",requestHeaders=Dict("host"=>"a"));false catch;true;end
        [output,rejected]
    end
    _networkcase!(cases,"H26",[207,"payload",false,false,"sandbox","nosniff"];server=true) do ctx,http,server
        upstreamctx=Context();upstream=HTTPServer(upstreamctx)
        try
            route(upstream,"get","/") do req,res,next
                setstatus!(res,207);res.headers["set-cookie"]="secret=1";res.headers["clear-site-data"]="*";text!(res,"payload");nothing
            end
            reverseproxy(server,http;target=_networkurl(upstream,"/"),isolateOrigin=true)
            response=request(http,_networkurl(server,"/"))
            [response.status,String(response),haskey(response.headers,"set-cookie"),haskey(response.headers,"clear-site-data"),response.headers["content-security-policy"],response.headers["x-content-type-options"]]
        finally
            wait(dispose(upstreamctx))
        end
    end
    _networkcase!(cases,"H27",["through",[7,8],true];server=true) do ctx,http,server
        upstreamctx=Context();upstream=HTTPServer(upstreamctx);echo(upstream;path="/")
        try
            reverseproxy(server,http;target=_networkurl(upstream,"/"))
            socket=websocket(http,_networkurl(server,"/"))
            send(socket,"through");text=receive(socket);send(socket,UInt8[7,8]);binary=receive(socket);close(socket)
            [text,Int.(binary),!isopen(socket)]
        finally
            wait(dispose(upstreamctx))
        end
    end
    _networkcase!(cases,"H28",Any["exact","extension","index",301,"/folder/","inline",["application/javascript; charset=utf-8","application/manifest+json; charset=utf-8","model/x3d+xml"],["download","attachment; filename*=UTF-8''caf%C3%A9%20!().txt"],NETWORK_MIME_EXPECTED];server=true) do ctx,http,server
        filesystem=FileSystem(ctx;baseurl="memory:///")
        provider=MemoryFileSystem(ctx;files=Dict("site"=>Dict("exact.txt"=>"exact","page.html"=>"extension","script.js"=>"export {}","app.webmanifest"=>"{}","model.x3d"=>"<X3D/>","café !().txt"=>"download","folder"=>Dict("index.html"=>"index"))))
        mount(filesystem,"memory:///site/",NetworkReadProvider(provider))
        staticfiles(server,filesystem;root="memory:///site/",extensions=[".html"],disposition="inline")
        exact=request(http,_networkurl(server,"/exact.txt"))
        redirect=request(http,_networkurl(server,"/folder");redirect="manual")
        close(redirect)
        contenttypes=map(("/script.js","/app.webmanifest","/model.x3d")) do path
            response=request(http,_networkurl(server,path))
            try response.headers["content-type"] finally close(response) end
        end
        downloadctx=isolate(ctx,"std:server");downloadserver=HTTPServer(downloadctx)
        staticfiles(downloadserver,filesystem;root="memory:///site/",disposition="attachment")
        download=request(http,_networkurl(downloadserver,"/caf%C3%A9%20!().txt"))
        Any[String(exact),String(request(http,_networkurl(server,"/page"))),String(request(http,_networkurl(server,"/folder/"))),redirect.status,redirect.headers["location"],exact.headers["content-disposition"],collect(contenttypes),[String(download),download.headers["content-disposition"]],_networkmimeobservations()]
    end
    _networkcase!(cases,"H29",Any[404,"error",404,"error",404,"error","fallback",403];server=true) do ctx,http,server
        filesystem=FileSystem(ctx;baseurl="memory:///")
        MemoryFileSystem(ctx;files=Dict("site"=>Dict(".secret"=>"secret",".hidden"=>Dict("value.secret"=>"nested-secret"),"errors"=>Dict("404.html"=>"error"))))
        staticfiles(server,filesystem;root="memory:///site/",exclude=["**/*.secret","errors/**"],errorPages=Dict("404"=>"errors/404.html"))
        missing=request(http,_networkurl(server,"/missing"))
        excluded=request(http,_networkurl(server,"/.secret"))
        nested=request(http,_networkurl(server,"/.hidden/value.secret"))
        otherctx=isolate(ctx,"std:server");other=HTTPServer(otherctx)
        try
            staticfiles(other,filesystem;root="memory:///site/",fallthrough=true)
            route(other,"get","{/*path}",(req,res,next)->(text!(res,"fallback");nothing))
            outside=first(server.state.routes).callback(ServerRequest("GET","/../escape";params=Dict("path"=>"../escape")),nothing,()->nothing).status
            Any[missing.status,String(missing),excluded.status,String(excluded),nested.status,String(nested),httpget(http,_networkurl(other,"/missing")),outside]
        finally
            nothing # the enclosing context owns this isolated server
        end
    end
end
