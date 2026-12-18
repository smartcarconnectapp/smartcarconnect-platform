import http from 'node:http';
import assert from 'node:assert/strict';
import {createHash,timingSafeEqual} from 'node:crypto';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {writeFileSync,rmSync} from 'node:fs';

const port=Number(process.env.PORT??10000), local=process.env.SCC_B09_LOOPBACK_CHECK==='1';
assert.ok(Number.isInteger(port)&&port>=1024&&port<=65535);
const planExpiry=Date.parse(process.env.SCC_B09_OPERATOR_UNTIL??'');
const opHashText=process.env.SCC_B09_OPERATOR_SHA256??'';
const opHash=/^[a-f0-9]{64}$/.test(opHashText)?Buffer.from(opHashText,'hex'):null;
const enabled=!local&&opHash&&Number.isFinite(planExpiry)&&planExpiry>Date.now()&&planExpiry<=Date.now()+3600000;
const stopFile=process.env.SCC_B09_ONLINE_END??'';
if(enabled){assert.match(stopFile,/^\/tmp\/scc-online-field\.[a-zA-Z0-9]+\/field\.stop$/);}
const jdbcEnv={...process.env}; delete jdbcEnv.SCC_B09_OPERATOR_SHA256; delete jdbcEnv.SCC_B09_OPERATOR_UNTIL;
let phase='closed', used=false, child, pickup, deadline=0, timeout, latest, clean=false;
const forwardPaths=new Set(['/fixture/pair',...['verify','start','permit','ingest','stop','rotate','withdraw'].map(s=>'/api/b01/android/'+s)]);
function reply(res,status,value){
 if(res.writableEnded||res.destroyed)return;
 res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Connection':'close'});
 res.end(JSON.stringify(value));
}
function operator(req){
 if(!enabled||Date.now()>=planExpiry)return false;
 const h=req.headers.authorization??'';
 if(!/^Bearer [a-f0-9]{64}$/.test(h))return false;
 return timingSafeEqual(createHash('sha256').update(h.slice(7)).digest(),opHash);
}
function runPurge(){
 const proc=spawn('psql',['-Xqw','-v','ON_ERROR_STOP=1','-d','scc','-f','qualification/b09/online-field/purge.sql'],{env:jdbcEnv,stdio:'ignore'});
 const timer=setTimeout(()=>proc.kill('SIGKILL'),15000); timer.unref();
 proc.once('error',()=>{clearTimeout(timer); phase='cleanup_failed'; process.exitCode=1; server.closeAllConnections(); server.close();});
 proc.once('exit',code=>{
  clearTimeout(timer);
  clean=code===0;
  phase=clean?'closed':'cleanup_failed';
  console.log(clean?'B09_FIELD_PURGE_PASS':'B09_FIELD_PURGE_FAILED');
  if(!clean){process.exitCode=1; server.closeAllConnections(); server.close();}
 });
}
function close(){
 if(!child)return;
 phase='closing'; pickup=undefined; clearTimeout(timeout);
 try{writeFileSync(stopFile,'stop',{mode:0o600});}catch{child.kill('SIGTERM');}
 const kill=setTimeout(()=>child?.kill('SIGKILL'),6000);kill.unref();
}
function arm(){
 used=true; phase='preparing'; clean=false; latest=undefined; deadline=Math.min(Date.now()+23*60000,planExpiry);
 rmSync(stopFile,{force:true});
 child=spawn(process.execPath,['qualification/b09/usb-phone-fixture.mjs','--usb-session'],{env:{...jdbcEnv,SCC_B09_USB_STOP_FILE:stopFile},stdio:['ignore','pipe','ignore']});
 timeout=setTimeout(close,Math.max(0,deadline-Date.now()));timeout.unref();
 child.once('error',()=>{child=undefined;clearTimeout(timeout);phase='closing';runPurge();});
 child.once('exit',()=>{child=undefined;pickup=undefined;clearTimeout(timeout);phase='closing';runPurge();});
 const lines=createInterface({input:child.stdout});
 lines.on('line',line=>{
  const cap=/^B09_USB_PRIVATE_PICKUP=([a-f0-9]{48})$/.exec(line);
  if(cap&&phase==='preparing'){pickup=cap[1];phase='ready';}
  if(line.startsWith('B09_USB_COUNTS ')&&phase==='ready'){
   try{
    const m=JSON.parse(line.slice(15));
    if(Number.isSafeInteger(m.stored)&&Number.isSafeInteger(m.visible)&&Array.isArray(m.sampleSpacingSeconds)&&m.sampleSpacingSeconds.every(Number.isSafeInteger)&&typeof m.state==='string') latest={at:m.at,paired:m.paired===true,stored:m.stored,visible:m.visible,state:m.state,sampleSpacingSeconds:m.sampleSpacingSeconds};
   }catch{}
  }
 });
}
async function localCall(path,body,authorization,origin){
 const r=await fetch('http://127.0.0.1:27841'+path,{method:'POST',headers:{'Content-Type':'application/json',...(authorization?{Authorization:authorization}:{}),...(origin?{Origin:origin}:{})},body,signal:AbortSignal.timeout(6500)});
 const raw=await r.text();if(raw.length>32768)throw Error('unexpected upstream response');
 return [r.status,JSON.parse(raw)];
}
async function handle(req,res){
 if(['GET','HEAD'].includes(req.method)&&req.url==='/healthz'){
  // Public health never reveals identities, pairing, precise work times, or trial state.
  return reply(res,200,{status:'ready',stage:'b09-online-field',synthetic:'pass',gps:phase==='ready'?'restricted':'closed'});
 }
 if(!enabled||Date.now()>=planExpiry||req.headers['transfer-encoding']||req.headers.origin)return reply(res,404,{status:'not_found'});
 if(req.url?.startsWith('/operator/')){
  if(!operator(req))return reply(res,404,{status:'not_found'});
  if(req.method==='GET'&&req.url==='/operator/status')return reply(res,200,{phase,clean,latest});
  if(req.method==='POST'&&req.url==='/operator/arm'&&!used){arm();return reply(res,202,{status:'preparing'});}
  if(req.method==='POST'&&req.url==='/operator/close'){close();return reply(res,202,{status:phase});}
  if(req.method==='POST'&&req.url==='/operator/ticket'&&phase==='ready'&&pickup){
   const cap=pickup; pickup=undefined;
   const [status,out]=await localCall('/fixture/copy',JSON.stringify({cap}),undefined,'http://127.0.0.1:27841');
   return reply(res,status,status===200?{ticket:out.ticket}:{status:'closed'});
  }
  return reply(res,404,{status:'not_found'});
 }
 if(phase!=='ready'||Date.now()>=deadline||req.method!=='POST'||!forwardPaths.has(req.url))return reply(res,404,{status:'not_found'});
 if(req.url!=='/fixture/pair'&&!/^Bearer [A-Za-z0-9_.-]{20,256}$/.test(req.headers.authorization??''))return reply(res,401,{status:'unauthorized'});
 if(req.headers['content-type']!=='application/json')return reply(res,415,{status:'media_type'});
 const length=Number(req.headers['content-length']);
 if(!Number.isSafeInteger(length)||length<2||length>4096)return reply(res,400,{status:'invalid'});
 const chunks=[];let bytes=0;
 for await(const c of req){bytes+=c.length;if(bytes>length)return reply(res,400,{status:'invalid'});chunks.push(c);}
 if(bytes!==length||phase!=='ready'||Date.now()>=deadline)return reply(res,404,{status:'not_found'});
 const [status,out]=await localCall(req.url,Buffer.concat(chunks),req.headers.authorization);
 return reply(res,status,out);
}
const server=http.createServer({maxHeaderSize:8192,requestTimeout:6000,headersTimeout:5000},(req,res)=>{
 handle(req,res).catch(()=>reply(res,503,{status:'unavailable'}));
});
server.maxConnections=20;
server.listen(port,local?'127.0.0.1':'0.0.0.0');
for(const sig of ['SIGTERM','SIGINT'])process.once(sig,()=>{close();server.close();server.closeAllConnections();});
