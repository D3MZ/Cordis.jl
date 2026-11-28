import { Context, reference, referenceRoot } from './reference.mjs';
import { createServer as createHttpServer, request as nodeRequest } from 'node:http';
import { createServer as createSocketServer, connect } from 'node:net';
import { mkdtemp, readFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { once } from 'node:events';
import { createRequire } from 'node:module';
import { socksHTTPExpected, socksHTTPWitness } from './socks-fixture.mjs';

const { Http, parseEventStream } = await reference('http');
const { Server, Response: ServerResponse, ValidationError } = await reference('server');
const ACL = await reference('server-acl');
const Echo = await reference('server-echo');
const Proxy = await reference('server-proxy');
const Static = await reference('server-static');
const Socks = await reference('http-socks');
const { default: Fs } = await reference('fs');
const { default: MemoryFs } = await reference('fs-memory');
const requireReference = createRequire(join(referenceRoot, 'package.json'));
const { SocksClient } = requireReference('socks');
const { fileTypeFromStream } = await import(pathToFileURL(requireReference.resolve('file-type')).href);
const mimeFixtures=JSON.parse(await readFile(new URL('../fixtures/mime-detection.json',import.meta.url),'utf8')).cases;
const mimeInputs=mimeFixtures.map(fixture=>Buffer.from(fixture.base64,'base64'));
const mimeExpected=mimeFixtures.map(fixture=>fixture.expected);
async function mimeObservations(){
  const output=[];
  for(const data of mimeInputs){
    const stream=new ReadableStream({start(controller){controller.enqueue(data);controller.close();}});
    try{
      const detected=await fileTypeFromStream(stream);
      output.push(detected ? ['detected',detected.ext,detected.mime] : ['unknown',null,null]);
    }catch{output.push(['error',null,null]);}
    finally{await stream.cancel().catch(()=>{});}
  }
  return output;
}
const pause = milliseconds => new Promise(resolve=>setTimeout(resolve,milliseconds));

function add(cases,id,expected,callback,server=false) {
  cases.set(id,{expected,run:async()=>{
    const context=new Context();
    try {
      await context.use(Http);
      if (server) await context.use(Server,{host:'127.0.0.1',port:0});
      return await callback(context,context.std.http,server ? context.std.server : null);
    } finally { await context.fiber.dispose(); }
  }});
}
const url=(server,path='')=>server.publicUrl+path;
async function status(http,url,config={}) { const response=await http(url,config); await response.body?.cancel(); return response.status; }
async function hostStatus(server,path,host) {
  return new Promise((resolve,reject)=>{
    const request=nodeRequest({hostname:'127.0.0.1',port:server.port,path,headers:{host}},response=>{
      response.resume();response.on('end',()=>resolve(response.statusCode));
    });
    request.on('error',reject);request.end();
  });
}
async function openSocket(http,url) {
  const socket=http.ws(url);
  await new Promise((resolve,reject)=>{
    socket.addEventListener('open',resolve,{once:true});
    socket.addEventListener('error',()=>reject(new Error('WebSocket connection failed')),{once:true});
  });
  return socket;
}
async function exchange(socket,message) {
  const result=new Promise((resolve,reject)=>{
    socket.addEventListener('message',event=>resolve(event.data),{once:true});
    socket.addEventListener('error',()=>reject(new Error('WebSocket exchange failed')),{once:true});
  });
  socket.send(message);
  const data=await result;
  return typeof data==='string' ? data : [...new Uint8Array(data instanceof Blob ? await data.arrayBuffer() : data)];
}
async function closeSocket(socket) {
  if (socket.readyState===socket.CLOSED) return;
  const closed=new Promise(resolve=>socket.addEventListener('close',resolve,{once:true}));
  socket.close(1000);await closed;
}
async function echo(ctx,path='/echo') { await ctx.intercept('std:server',{path}).use(Echo); }
async function bodyText(body,headers) { return new globalThis.Response(body,{headers}).text(); }

export function registerNetwork(cases) {
  add(cases,'H01',['https://example.com/b?old=1&q=a+b&n=2','wss://example.com/chat','GET','pAtCh'],async(ctx,http)=>{
    const methods=[];
    ctx.on('http/fetch',(url,init)=>{methods.push(init.method);return new globalThis.Response();});
    await http('http://fixture/',{method:'get'});await http('http://fixture/',{method:'pAtCh'});
    return [http.resolveURL('../b?old=1',{baseUrl:'https://example.com/api/',params:{q:'a b',n:2,skip:null}}).href,http.resolveURL('https://example.com/chat',{},true).href,...methods];
  });
  add(cases,'H02',['request',['a','b','shared'],['request'],true,'manual'],async(ctx,http)=>{
    const extended=http.extend({baseUrl:'https://example.com',headers:{a:'1',shared:'old'}}).extend({headers:{b:'2',shared:'new'}});
    const scope=ctx.intercept('std:http',{baseUrl:'scope',headers:{scoped:'yes'}});
    const config=scope.std.http.extend(extended.config).resolveConfig({baseUrl:'request',headers:{request:'yes'},keepAlive:true,redirect:'manual'});
    return [config.baseUrl,Object.keys(extended.config.headers).sort(),Object.keys(config.headers).sort(),config.keepAlive,config.redirect];
  });
  add(cases,'H03',[400,'yes',Array(5).fill('STATUS_ERROR')],async(ctx,http)=>{
    ctx.on('http/fetch',()=>new globalThis.Response('bad',{status:400,headers:{'x-marker':'yes'}}));
    const raw=(await http('http://fixture/')).status;
    const head=(await http.head('http://fixture/')).get('x-marker');
    const errors=[];
    for (const method of ['get','delete','post','put','patch']) {
      try { await http[method]('http://fixture/'); } catch(error) { errors.push(error.code); }
    }
    return [raw,head,errors];
  });
  add(cases,'H04',['{"x":1}','application/json','abc','x=a+b','v',['sample.txt','application/octet-stream',[0,1]],'stream','custom'],async(ctx,http,server)=>{
    server.post('/',async(req,res)=>res.json({body:await req.text(),type:req.headers.get('content-type')??''}));
    const endpoint=url(server,'/');
    const object=await http.post(endpoint,{x:1});
    const raw=await http.post(endpoint,new Uint8Array([97,98,99]));
    const encoded=await http.post(endpoint,new URLSearchParams({x:'a b'}));
    const data=new FormData();data.set('x','v');data.set('file',new Blob([new Uint8Array([0,1])],{type:'application/octet-stream'}),'sample.txt');
    const form=await http.post(endpoint,data);
    const parts=await new globalThis.Response(form.body,{headers:{'content-type':form.type}}).formData();
    const stream=await http.post(endpoint,new ReadableStream({start(controller){controller.enqueue(new TextEncoder().encode('stream'));controller.close();}}));
    const custom=await http.post(endpoint,{x:1},{headers:{'content-type':'custom'}});
    const uploaded=parts.get('file');
    return [object.body,object.type,raw.body,encoded.body,parts.get('x'),[uploaded.name,uploaded.type,[...new Uint8Array(await uploaded.arrayBuffer())]],stream.body,custom.type];
  },true);
  add(cases,'H05',[1,'hi',[1,2],'text/plain','stream','custom',true],async(ctx,http)=>{
    const value=(await http.defaultDecoder(new globalThis.Response('{"a":1}',{headers:{'content-type':'application/json'}}))).a;
    const text=await http.defaultDecoder(new globalThis.Response('hi',{headers:{'content-type':'text/plain'}}));
    const binary=await http.defaultDecoder(new globalThis.Response(new Uint8Array([1,2])));
    const object=await http._decoders.blob(new globalThis.Response('b',{headers:{'content-type':'text/plain'}}));
    const stream=http._decoders.stream(new globalThis.Response('stream'));
    const custom=await http.get('data:,',{responseType:()=> 'custom'});
    const old=http.decoder('temporary',()=>1);http.decoder('temporary',()=>2);old();
    return [value,text,[...new Uint8Array(binary)],object.type,await new globalThis.Response(stream).text(),custom,!http._decoders.temporary];
  });
  add(cases,'H06',['a','b','transport','b-end','a-end','ok'],async(ctx,http)=>{
    const output=[];
    ctx.on('http/fetch',async(url,init,config,next)=>{output.push('a');const result=await next();output.push('a-end');return result;});
    ctx.on('http/fetch',async(url,init,config,next)=>{output.push('b');const result=await next();output.push('b-end');return result;});
    ctx.on('http/fetch',()=>{output.push('transport');return new globalThis.Response('ok',{headers:{'content-type':'text/plain'}});});
    output.push(await http.get('http://fixture/'));return output;
  });
  add(cases,'H07',['caller','TIMEOUT','late-body'],async(ctx,http,server)=>{
    const controller=new AbortController();controller.abort(new Error('caller'));
    let caller,timeout;
    try { await http('http://fixture/',{signal:controller.signal}); } catch(error) {caller=error.message;}
    server.get('/slow',async(req,res)=>{await pause(20);res.text('slow');});
    try { await http.get(url(server,'/slow'),{timeout:2}); } catch(error) {timeout=error.code;}
    const bodyserver=createHttpServer((req,res)=>{res.writeHead(200,{'content-type':'text/plain'});res.write('late-');setTimeout(()=>res.end('body'),100);});
    await new Promise(resolve=>bodyserver.listen(0,'127.0.0.1',resolve));
    let late;
    try {await http.get('http://127.0.0.1:'+bodyserver.address().port+'/');late=await http.get('http://127.0.0.1:'+bodyserver.address().port+'/',{timeout:50});}
    finally {bodyserver.closeAllConnections();await new Promise(resolve=>bodyserver.close(resolve));}
    return [caller,timeout,late];
  },true);
  add(cases,'H08',['hello world','Julia','local',405],async(ctx,http)=>{
    const directory=await mkdtemp(join(tmpdir(),'cordis-network-'));const path=join(directory,'file');
    await writeFile(path,'local');
    try {
      const endpoint=pathToFileURL(path).href;
      return [await http.get('data:text/plain,hello%20world'),Buffer.from(await http.get('data:;base64,SnVsaWE=')).toString(),Buffer.from(await http.get(endpoint)).toString(),await status(http,endpoint,{method:'POST'})];
    } finally {await rm(directory,{recursive:true,force:true});}
  });
  add(cases,'H09',[[true,true,true,false,true],true],async(ctx,http)=>{
    http.proxy(['bench'],()=>({marker:true}));
    ctx.on('http/fetch',(url,init)=>new globalThis.Response(JSON.stringify(!init.dispatcher),{headers:{'content-type':'application/json'}}));
    const fixtures=[['https://api.example.com',['.example.com']],['http://x:80',['*']],['http://example.com:81',['example.com:81']],['http://example.com:82',['example.com:81']],['http://[::1]:80',['::1']]];
    const output=[];
    for (const [endpoint,noProxy] of fixtures) output.push(await http.get(endpoint,{proxyAgent:'bench://proxy',noProxy}));
    const old=http.proxy(['custom'],()=>({}));http.proxy(['custom'],()=>({}));old();
    return [output,!http._proxies.custom];
  });
  add(cases,'H10',['text',[1,2],true],async(ctx,http,server)=>{
    await echo(ctx);
    const socket=await openSocket(http,url(server,'/echo'));
    const text=await exchange(socket,'text');const binary=await exchange(socket,new Uint8Array([1,2]));await closeSocket(socket);
    return [text,binary,socket.readyState===socket.CLOSED];
  },true);
  add(cases,'H11',[[['update','你\n好','7',1000],['message','next','7',1000],['message','\ufffd\ufffd\ufffd','7',1000]],true],async()=>{
    const encoder=new TextEncoder();
    const bytes=new Uint8Array([...encoder.encode('\ufeffid: 7\r\nretry: 1000\r\nevent: update\r\ndata: 你\r\ndata:好\r\n\r\ndata: next\nretry: bad\nid: bad\0\n\ndata: '),0xed,0xa0,0x80,...encoder.encode('\n\n data: ignored\ndata: unfinished')]);
    const stream=new ReadableStream({start(controller){for(const byte of bytes)controller.enqueue(new Uint8Array([byte]));controller.close();}});
    const output=[];for await(const event of parseEventStream(stream))output.push([event.event,event.data,event.id,event.retry]);
    let cancelled=false;
    const source=new ReadableStream({start(controller){controller.enqueue(encoder.encode('data: first\n\n'));},cancel(){cancelled=true;}});
    const reader=parseEventStream(source).getReader();await reader.read();await reader.cancel();
    return [output,cancelled];
  });
  add(cases,'H12',socksHTTPExpected,async(ctx,http)=>{
    await ctx.use(Socks);
    return socksHTTPWitness(http,SocksClient);
  });
  add(cases,'H13',[true,'https://public.example/prefix',404],async(ctx,http,server)=>{
    server.config.publicUrl='https://public.example';
    const bound=ctx.intercept('std:server',{path:'/prefix'}).std.server;
    return [server.port>0,bound.publicUrl,await status(http,'http://127.0.0.1:'+server.port+'/')];
  },true);
  add(cases,'H14',['hello world','a/b','42',400,404],async(ctx,http,server)=>{
    server.get('/param/:name',(req,res)=>res.text(req.params.name));
    server.get('/wild/*path',(req,res)=>res.text(req.params.path));
    server.get(/^\/regex\/(\d+)$/,(req,res)=>res.text(req.params[1]));
    return [await http.get(url(server,'/param/hello%20world')),await http.get(url(server,'/wild/a/b')),await http.get(url(server,'/regex/42')),await status(http,url(server,'/bad%ZZ')),await status(http,url(server,'/other'))];
  },true);
  add(cases,'H15',['middleware','check','hook','route','hook-end','middleware-end','ok'],async(ctx,http,server)=>{
    const output=[];
    server.use(async(req,res,next)=>{output.push('middleware');await next();output.push('middleware-end');});
    ctx.on('server/route-check',()=>{output.push('check');});
    ctx.on('server/route-request',async(req,res,route,next)=>{output.push('hook');await next();output.push('hook-end');});
    server.get('/',(req,res)=>{output.push('route');res.text('ok');});
    output.push(await http.get(url(server,'/')));return output;
  },true);
  add(cases,'H16',[405,'get, post',204,'get, post',404,2],async(ctx,http,server)=>{
    server.get('/x',()=>{});server.post('/x',()=>{});
    let checks=0;
    ctx.on('server/route-check',req=>{if(req.path==='/veto'){checks++;return true;}});
    server.get('/veto',(req,res)=>res.text('no'));
    const first=await http(url(server,'/x'),{method:'PUT'}),options=await http(url(server,'/x'),{method:'OPTIONS'});
    const veto=await status(http,url(server,'/veto'));await first.body?.cancel();await options.body?.cancel();
    return [first.status,first.headers.get('allow'),options.status,options.headers.get('allow'),veto,checks];
  },true);
  add(cases,'H17',[3,'application/json','scoped'],async(ctx,http,server)=>{
    const scope=ctx.intercept('std:server',{routes:{'POST /':{tag:'scoped'}}});
    const registered=scope.std.server.post('/',async(req,res)=>{
      const value=await req.json({'~standard':{version:1,vendor:'benchmark',validate:async data=>({value:data.x+1})}});
      res.json({value,accept:req.accepts('text/plain','application/json')});
    });
    const result=await http.post(url(server,'/'),{x:2},{headers:{accept:'application/json'}});
    return [result.value,result.accept,registered.options.tag];
  },true);
  add(cases,'H18',[201,'kept','replacement','text/plain;charset=UTF-8',true],async(ctx,http,server)=>{
    let valid=false;
    server.get('/',async(req,res)=>{
      const first=new FormData();first.set('x','1');const second=new FormData();second.set('x','2');
      res.formData(first);res.formData(second);valid=(await res.formData()).get('x')==='2';
      res.headers.delete('content-type');res.status=201;res.headers.set('x-marker','kept');res.text('first');res.text('replacement');
    });
    const response=await http(url(server,'/'));
    return [response.status,response.headers.get('x-marker'),await response.text(),response.headers.get('content-type'),valid];
  },true);
  add(cases,'H19',['streamed','streamed','streamed'],async(ctx,http,server)=>{
    const inspected=[];
    server.get('/',async(req,res)=>{
      res.body=new ReadableStream({start(controller){controller.enqueue(new TextEncoder().encode('streamed'));controller.close();}});
      inspected.push(await res.text(),await res.text());
    });
    const outgoing=await (await http(url(server,'/'))).text();return [...inspected,outgoing];
  },true);
  add(cases,'H20',[500,422,202,'kept'],async(ctx,http,server)=>{
    server.get('/error',()=>{throw new Error('ordinary');});
    server.get('/invalid',()=>{throw new ValidationError(['invalid']);});
    server.get('/claimed',(req,res)=>{res.status=202;res.text('kept');throw new Error('after response');});
    const failure=await status(http,url(server,'/error')),validation=await status(http,url(server,'/invalid'));
    const claimed=await http(url(server,'/claimed'));return [failure,validation,claimed.status,await claimed.text()];
  },true);
  add(cases,'H21',[200,404,true],async(ctx,http,server)=>{
    const item=server.get('/',(req,res)=>res.text('ok'));
    const before=await status(http,url(server,'/'));await item.dispose();
    const after=await status(http,url(server,'/'));
    const socketroute=server.ws('/socket'),socket=await openSocket(http,url(server,'/socket'));
    const closed=new Promise(resolve=>socket.addEventListener('close',resolve,{once:true}));
    await socketroute.dispose();await closed;
    return [before,after,socket.readyState===socket.CLOSED];
  },true);
  add(cases,'H22',[true,true,false,true,404,200],async(ctx,http,server)=>{
    await ctx.use(ACL,{allowedHosts:false});
    server.get('/private',(req,res)=>res.text('ok'));
    server.get('/public',(req,res)=>res.text('ok'),{allowedHosts:true});
    const allowed=(policy,host)=>!ctx.bail(server,'server/route-check',{url:'/',headers:new Headers({host})},{options:{allowedHosts:policy}});
    return [allowed(true,'elsewhere'),allowed(false,'localhost:80'),allowed(false,'remote.example'),allowed(['.example.com'],'a.example.com:80'),await hostStatus(server,'/private','remote.example'),await hostStatus(server,'/public','remote.example')];
  },true);
  add(cases,'H23',['payload','custom/type','echo',[4,5]],async(ctx,http,server)=>{
    await echo(ctx);
    const response=await http(url(server,'/echo'),{method:'POST',data:'payload',headers:{'content-type':'custom/type'}});
    const socket=await openSocket(http,url(server,'/echo')),text=await exchange(socket,'echo'),binary=await exchange(socket,new Uint8Array([4,5]));await closeSocket(socket);
    return [await response.text(),response.headers.get('content-type'),text,binary];
  },true);
  add(cases,'H24',['https://example.com/api/a%2Fb?q=1',true,true,true],async(ctx,http)=>{
    ctx.on('http/fetch',url=>new globalThis.Response(url.href));
    async function probe(target,path) {
      const scope=ctx.isolate('std:server');const server=new Server(scope,{host:'127.0.0.1',port:0});
      Proxy.apply(scope,{target,isolateOrigin:false});
      const handler=[...server.httpRoutes][0].callback;
      return handler({url:path,path:path.split('?')[0],method:'GET',headers:new Headers()},null,()=>{});
    }
    return [await (await probe('https://example.com/api/','/a%2Fb?q=1')).text(),(await probe('https://example.com/api/','/../escape')).status===400,(await probe('https://example.com/api/','/..%2Fescape')).status===400,await (await probe('https:','///example.com/x')).text()==='https://example.com/x'];
  });
  add(cases,'H25',[{a:'two',b:'one',keep:'yes'},true],async(ctx,http)=>{
    ctx.on('http/fetch',(url,init)=>new globalThis.Response(JSON.stringify(Object.fromEntries(init.headers)),{headers:{'content-type':'application/json'}}));
    const server=new Server(ctx,{host:'127.0.0.1',port:0});
    Proxy.apply(ctx,{target:'https://example.com/',requestHeaders:{a:'b',b:'a'},isolateOrigin:false});
    const response=await [...server.httpRoutes][0].callback({url:'/',path:'/',method:'GET',headers:new Headers({a:'one',b:'two',connection:'drop',drop:'no',host:'host',keep:'yes'})},null,()=>{});
    let rejected=false;try {Proxy.apply(ctx,{target:'https://example.com/',requestHeaders:{host:'a'}});} catch {rejected=true;}
    return [await response.json(),rejected];
  });
  add(cases,'H26',[207,'payload',false,false,'sandbox','nosniff'],async(ctx,http,server)=>{
    const upstreamctx=new Context();await upstreamctx.use(Server,{host:'127.0.0.1',port:0});
    try {
      upstreamctx.std.server.get('/',(req,res)=>{res.status=207;res.headers.set('set-cookie','secret=1');res.headers.set('clear-site-data','*');res.text('payload');});
      await ctx.use(Proxy,{target:upstreamctx.std.server.publicUrl+'/',isolateOrigin:true});
      const response=await http(url(server,'/'));
      return [response.status,await response.text(),response.headers.has('set-cookie'),response.headers.has('clear-site-data'),response.headers.get('content-security-policy'),response.headers.get('x-content-type-options')];
    } finally {await upstreamctx.fiber.dispose();}
  },true);
  add(cases,'H27',['through',[7,8],true],async(ctx,http,server)=>{
    const upstreamctx=new Context();await upstreamctx.use(Server,{host:'127.0.0.1',port:0});await echo(upstreamctx,'/');
    try {
      await ctx.use(Proxy,{target:upstreamctx.std.server.publicUrl+'/'});
      const socket=await openSocket(http,url(server,'/')),text=await exchange(socket,'through'),binary=await exchange(socket,new Uint8Array([7,8]));await closeSocket(socket);
      return [text,binary,socket.readyState===socket.CLOSED];
    } finally {await upstreamctx.fiber.dispose();}
  },true);
  add(cases,'H28',['exact','extension','index',301,'/folder/','inline',['application/javascript; charset=utf-8','application/manifest+json; charset=utf-8','model/x3d+xml'],['download',"attachment; filename*=UTF-8''caf%C3%A9%20!().txt"],mimeExpected],async(ctx,http,server)=>{
    await ctx.use(Fs,{baseUrl:'memory:///'});const provider=new MemoryFs(ctx,{files:{site:{'exact.txt':'exact','page.html':'extension','script.js':'export {}','app.webmanifest':'{}','model.x3d':'<X3D/>','café !().txt':'download',folder:{'index.html':'index'}}}});
    ctx.std.fs.mount('memory:///site/',{read:(location,options)=>provider.read(location,options)});
    await ctx.use(Static,{root:'memory:///site/',extensions:['.html'],disposition:'inline'});
    const exact=await http(url(server,'/exact.txt')),redirect=await http(url(server,'/folder'),{redirect:'manual'});await redirect.body?.cancel();
    const contentTypes=[];
    for(const path of ['/script.js','/app.webmanifest','/model.x3d']){const response=await http(url(server,path));contentTypes.push(response.headers.get('content-type'));await response.body?.cancel();}
    const downloadctx=ctx.isolate('std:server');await downloadctx.use(Server,{host:'127.0.0.1',port:0});await downloadctx.use(Static,{root:'memory:///site/',disposition:'attachment'});
    const download=await http(downloadctx.std.server.publicUrl+'/caf%C3%A9%20!().txt');
    return [await exact.text(),await (await http(url(server,'/page'))).text(),await (await http(url(server,'/folder/'))).text(),redirect.status,redirect.headers.get('location'),exact.headers.get('content-disposition'),contentTypes,[await download.text(),download.headers.get('content-disposition')],await mimeObservations()];
  },true);
  add(cases,'H29',[404,'error',404,'error',404,'error','fallback',403],async(ctx,http,server)=>{
    await ctx.use(Fs,{baseUrl:'memory:///'});await ctx.use(MemoryFs,{files:{site:{'.secret':'secret','.hidden':{'value.secret':'nested-secret'},errors:{'404.html':'error'}}}});
    await ctx.use(Static,{root:'memory:///site/',exclude:['**/*.secret','errors/**'],errorPages:{404:'errors/404.html'}});
    const missing=await http(url(server,'/missing')),excluded=await http(url(server,'/.secret'));
    const nested=await http(url(server,'/.hidden/value.secret'));
    const otherctx=ctx.isolate('std:server');
    await otherctx.use(Server,{host:'127.0.0.1',port:0});
    await otherctx.use(Static,{root:'memory:///site/',fallthrough:true});
    otherctx.std.server.get('{/*path}',(req,res)=>res.text('fallback'));
    const outside=await [...server.httpRoutes][0].callback({path:'/../escape',url:'/../escape',params:{path:'../escape'}},null,()=>{});
    return [missing.status,await missing.text(),excluded.status,await excluded.text(),nested.status,await nested.text(),await http.get(otherctx.std.server.publicUrl+'/missing'),outside.status];
  },true);
}
