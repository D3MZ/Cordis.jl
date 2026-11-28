import { createServer as createSocketServer, connect, isIP } from 'node:net';
import { createServer as createHttpServer, request, Agent } from 'node:http';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { TLSSocket, createSecureContext } from 'node:tls';

const certificate=await readFile(new URL('../fixtures/socks-cert.pem',import.meta.url));
const privateKey=await readFile(new URL('../fixtures/socks-key.pem',import.meta.url));

export const socksHTTPExpected = [
  [4,'local','u ser','',true,'/via/socks4?x=1','ok'],
  [4,'remote','u ser','',true,'/via/socks4a?x=1','ok'],
  [5,'local','u ser','p:ss',true,'/via/socks5?x=1','ok'],
  [5,'remote','u ser','p:ss',true,'/via/socks5h?x=1','ok'],
  [5,'remote','u ser','p:ss',true,'/via/socks?x=1','ok'],
  [5,'remote','u ser','p:ss',true,'/via/existing?x=1',['ok',true]],
  [5,'remote','u ser','p:ss',true,'/via/tls?x=1',['ok',true]],
];

class SocketReader {
  constructor(socket) { this.iterator=socket.iterator({destroyOnReturn:false}); this.bytes=Buffer.alloc(0); }
  async read(count) {
    while (this.bytes.length<count) {
      const next=await this.iterator.next();
      if (next.done) throw new Error('unexpected SOCKS fixture EOF');
      this.bytes=Buffer.concat([this.bytes,next.value]);
    }
    const result=this.bytes.subarray(0,count);this.bytes=this.bytes.subarray(count);return result;
  }
  async byte() { return (await this.read(1))[0]; }
  async cstring() {
    const bytes=[];for(;;){const byte=await this.byte();if(byte===0)break;bytes.push(byte);}return Buffer.from(bytes).toString();
  }
  async line() {
    const bytes=[];for(;;){const byte=await this.byte();if(byte===10)break;bytes.push(byte);}return Buffer.from(bytes).toString().replace(/\r$/,'');
  }
  async headers() {const lines=[];for(;;){const line=await this.line();if(!line)break;lines.push(line);}return lines;}
}

async function getOverSocket(socket,hostname,port,path){
  const agent=new Agent({keepAlive:false});agent.createConnection=()=>socket;
  try{
    return await new Promise((resolve,reject)=>{
      const outgoing=request({hostname,port,path,agent,headers:{connection:'close'}},async response=>{
        try{const chunks=[];for await(const chunk of response)chunks.push(chunk);resolve(Buffer.concat(chunks).toString());}catch(error){reject(error);}
      });outgoing.on('error',reject);outgoing.end();
    });
  }finally{agent.destroy();}
}

async function tlsFixture(http,SocksClient){
  const sockets=new Set();let completed,failed;
  const completion=new Promise((resolve,reject)=>{completed=resolve;failed=reject;});completion.catch(()=>{});
  const listener=createSocketServer(socket=>{
    sockets.add(socket);socket.on('close',()=>sockets.delete(socket));
    (async()=>{
      const reader=new SocketReader(socket);const record=await handshake(socket,reader);await reader.iterator.return();
      const secure=new TLSSocket(socket,{isServer:true,secureContext:createSecureContext({cert:certificate,key:privateKey})});
      sockets.add(secure);secure.on('close',()=>sockets.delete(secure));
      const headers=await new SocketReader(secure).headers();const target=headers[0].split(' ')[1];
      secure.end('HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok');
      completed({record,target});
    })().catch(error=>{socket.destroy();failed(error);});
  });
  await new Promise(resolve=>listener.listen(0,'127.0.0.1',resolve));
  try{
    const {socket}=await SocksClient.createConnection({command:'connect',proxy:{host:'127.0.0.1',port:listener.address().port,type:5,userId:'u ser',password:'p:ss'},destination:{host:'localhost',port:443}});
    const connector=http.undici.buildConnector({ca:certificate});
    const secure=await new Promise((resolve,reject)=>connector({hostname:'localhost',host:'localhost',protocol:'https:',port:'443',httpSocket:socket},(error,connection)=>error?reject(error):resolve(connection)));
    const verified=secure.authorized;const body=await getOverSocket(secure,'localhost',443,'/via/tls?x=1');
    const {record,target}=await completion;
    return [record.version,record.kind,record.username,record.password,record.port===443,target,[body,verified]];
  }finally{
    for(const socket of sockets)socket.destroy();await new Promise(resolve=>listener.close(resolve));
  }
}
async function handshake(socket,reader) {
  const version=await reader.byte();let username='',password='',host='',port=0;
  if(version===4){
    const header=await reader.read(7);if(header[0]!==1)throw new Error('SOCKS4 command must be CONNECT');
    port=header.readUInt16BE(1);const address=header.subarray(3);username=await reader.cstring();
    host=address[0]===0&&address[1]===0&&address[2]===0&&address[3]!==0?await reader.cstring():[...address].join('.');
    socket.write(Buffer.from([0,90,0,0,127,0,0,1]));
  }else if(version===5){
    const methods=await reader.read(await reader.byte());if(!methods.includes(2))throw new Error('expected username/password negotiation');
    socket.write(Buffer.from([5,2]));if(await reader.byte()!==1)throw new Error('invalid auth version');
    username=(await reader.read(await reader.byte())).toString();password=(await reader.read(await reader.byte())).toString();socket.write(Buffer.from([1,0]));
    const header=await reader.read(4);if(!header.subarray(0,3).equals(Buffer.from([5,1,0])))throw new Error('invalid SOCKS5 CONNECT header');
    if(header[3]===1)host=[...await reader.read(4)].join('.');
    else if(header[3]===3)host=(await reader.read(await reader.byte())).toString();
    else if(header[3]===4){const bytes=await reader.read(16);host=Array.from({length:8},(_,index)=>bytes.readUInt16BE(index*2).toString(16)).join(':');}
    else throw new Error('unexpected SOCKS address type');
    port=(await reader.read(2)).readUInt16BE();socket.write(Buffer.from([5,0,0,1,127,0,0,1,0,0]));
  }else throw new Error('unexpected SOCKS version');
  return {version,kind:isIP(host)?'local':'remote',username,password,host,port};
}

async function httpFixture(callback){
  let completed,failed,fixtureFailure;
  const completion=new Promise((resolve,reject)=>{completed=resolve;failed=reject;});
  completion.catch(error=>{fixtureFailure=error;});
  let originTarget;const origin=createHttpServer((request,response)=>{
    originTarget=request.url;response.setHeader('content-type','text/plain');response.setHeader('connection','close');response.write('o');response.end('k');
  });
  origin.on('clientError',(error,socket)=>{
    failed(new Error('SOCKS fixture origin rejected the forwarded request',{cause:error}));
    socket.destroy();
  });
  await new Promise(resolve=>origin.listen(0,'127.0.0.1',resolve));
  const originPort=origin.address().port;const sockets=new Set();
  const listener=createSocketServer(socket=>{
    sockets.add(socket);socket.on('close',()=>sockets.delete(socket));
    let stage='SOCKS handshake';
    (async()=>{
      const reader=new SocketReader(socket);const record=await handshake(socket,reader);stage='HTTP request headers';const headers=await reader.headers();
      stage='HTTP origin connection';
      const target=headers[0].split(' ')[1];const upstream=connect({host:'127.0.0.1',port:originPort});sockets.add(upstream);upstream.on('close',()=>sockets.delete(upstream));
      await once(upstream,'connect');upstream.write(headers.join('\r\n')+'\r\n\r\n');
      stage='HTTP response forwarding';
      for await(const bytes of upstream)socket.write(bytes);
      socket.end();completed({record,target});
    })().catch(error=>{failed(new Error('SOCKS fixture failed during '+stage,{cause:error}));socket.destroy();});
  });
  await new Promise(resolve=>listener.listen(0,'127.0.0.1',resolve));
  try{
    const [body,{record,target}]=await Promise.all([callback(listener.address().port,originPort),completion]);
    if(target!==originTarget)throw new Error('SOCKS fixture did not forward HTTP target');
    return [record.version,record.kind,record.username,record.password,record.port===originPort,target,body];
  }catch(error){
    if(fixtureFailure && fixtureFailure!==error)throw new AggregateError([fixtureFailure,error],'SOCKS fixture and client failed');
    throw error;
  }finally{
    for(const socket of sockets)socket.destroy();
    await Promise.all([new Promise(resolve=>listener.close(resolve)),new Promise(resolve=>origin.close(resolve))]);
  }
}

export async function socksHTTPWitness(http,SocksClient){
  const results=[];
  for(const scheme of ['socks4','socks4a','socks5','socks5h','socks']){
    results.push(await httpFixture(async(proxyPort,originPort)=>{
      const host=['socks4','socks5'].includes(scheme)?'localhost':'unresolved.cordis.invalid';
      return http.get(`http://${host}:${originPort}/via/${scheme}?x=1`,{proxyAgent:`${scheme}://u%20ser:p%3Ass@127.0.0.1:${proxyPort}`,noProxy:[],responseType:'text'});
    }));
  }
  results.push(await httpFixture(async(proxyPort,originPort)=>{
    const connection=connect({host:'127.0.0.1',port:proxyPort});await once(connection,'connect');
    const {socket}=await SocksClient.createConnection({command:'connect',proxy:{host:'127.0.0.1',port:proxyPort,type:5,userId:'u ser',password:'p:ss'},destination:{host:'unresolved.cordis.invalid',port:originPort},existing_socket:connection});
    try{
      const body=await getOverSocket(socket,'unresolved.cordis.invalid',originPort,'/via/existing?x=1');
      return [body,socket===connection];
    }finally{socket.destroy();}
  }));
  results.push(await tlsFixture(http,SocksClient));
  return results;
}
