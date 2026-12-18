import https from 'node:https';
import http from 'node:http';
import {readFileSync,existsSync} from 'node:fs';
import {isIPv4} from 'node:net';
import {once} from 'node:events';
const [host,phone,cert,key,stopFile,mode,portArg] = process.argv.slice(2);
const local = mode==='--local-check';
const privateIP = ip=>isIPv4(ip)&&/^(10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.)/.test(ip);
if (!['--local-check','--connectivity-only','--attended-gps'].includes(mode)) throw Error('Explicit trial mode required');
if (!(local ? host==='127.0.0.1'&&phone===host : privateIP(host)&&privateIP(phone)&&host!==phone)
    || !cert || !key || !stopFile) throw Error('Invalid isolated trial inputs');
if (portArg!==undefined&&!['27842','55434'].includes(portArg)) throw Error('Test port not allowed');
const port=Number(portArg??'27842');
const allowed=new Set(['verify','start','permit','ingest','stop','rotate','withdraw']
 .map(a=>'/api/b01/android/'+a).concat(['/fixture/pair']));
let probes=0;
function reply(res,code,status) {
 res.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store','Connection':'close'});
 res.end(JSON.stringify({status}));
}
const server=https.createServer({cert:readFileSync(cert),key:readFileSync(key),minVersion:'TLSv1.2',
 requestTimeout:10000,headersTimeout:5000,maxHeaderSize:16384},(req,res)=>{
 if (req.socket.remoteAddress!==phone ||
     req.headers.host!==host+':'+port ||
     req.headers.origin || req.headers['transfer-encoding']) return reply(res,403,'denied');
 if(req.method==='GET'&&req.url==='/healthz'){
  if(++probes===1) console.log('B09_WIFI_TLS_HEALTH_OK');
  return reply(res,200,'ready');
 }
 if(mode!=='--attended-gps'||req.method!=='POST'||!allowed.has(req.url)) return reply(res,404,'not_found');
 const n=Number(req.headers['content-length']);
 if(!Number.isSafeInteger(n)||n<2||n>4096||req.headers['content-type']!=='application/json')
  return reply(res,400,'invalid');
 const headers={'content-type':'application/json','content-length':n,host:'127.0.0.1:27841',connection:'close'};
 if(req.url!=='/fixture/pair'){
  const bearer=req.headers.authorization;
  if(!bearer||bearer.length>12007) return reply(res,401,'unauthorized');
  headers.authorization=bearer;
 }
 const upstream=http.request({hostname:'127.0.0.1',port:27841,path:req.url,method:'POST',headers,timeout:6500},r=>{
  res.writeHead(r.statusCode??502,{'Content-Type':'application/json','Cache-Control':'no-store','Connection':'close'});
  r.pipe(res);
 });
 upstream.on('timeout',()=>upstream.destroy());
 upstream.on('error',()=>{if(!res.headersSent)reply(res,503,'unavailable');else res.destroy();});
 req.on('aborted',()=>upstream.destroy());res.on('close',()=>upstream.destroy());
 req.pipe(upstream);
});
server.maxConnections=10;
server.listen(port,host);await once(server,'listening');console.log('B09_WIFI_TLS_BOUND');
let timer,poll;
try{
 await new Promise(resolve=>{
   timer=setTimeout(resolve, local ? 90000 : mode==='--connectivity-only' ? 8*60000 : 23*60000);
   poll=setInterval(()=>{if(existsSync(stopFile))resolve();},500);
   process.once('SIGINT',resolve);process.once('SIGTERM',resolve);
 });
}finally{
 clearTimeout(timer);clearInterval(poll);
 const closed=once(server,'close');server.close();server.closeAllConnections();await closed;
 console.log('B09_WIFI_TLS_CLOSED');
}
