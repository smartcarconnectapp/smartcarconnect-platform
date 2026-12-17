// Source-only until approved exact private route and preflight invocation.
import assert from 'node:assert/strict';
import {route,peerAllowed} from './b00-private-route.mjs';
import {randomBytes,createHash,timingSafeEqual,X509Certificate} from 'node:crypto';
import {createServer} from 'node:https';
import {spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync,unlinkSync,mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
assert.equal(process.env.B00_LAN_PROBE_AUTHORITY,'OWNER_APPROVED_PRIVATE_LAN_NO_GPS');
assert.equal(process.env.RUNNER_NAME,'SmartCar');
const r=route(process.env.B00_LAN_HOST,process.env.B00_LAN_PEER);
const codeFile=process.env.B00_LOCAL_PAIR_CODE_FILE;assert.ok(codeFile);
const temp=mkdtempSync(join(tmpdir(),'b00-private-probe-'));
const pfx=join(temp,'probe.p12'),cert=join(temp,'probe.pem'),password=randomBytes(24).toString('hex');
let server,owned=false,confirmed=false,served=false,deadline=0;
function keytool(args){const q=spawnSync(join(process.env.ProgramFiles,'Android','Android Studio','jbr','bin','keytool.exe'),args,{encoding:'utf8',windowsHide:true});if(q.status!==0)throw Error('keytool failed');}
function reply(res,status,data){res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data));}
try{
 keytool(['-genkeypair','-alias','probe','-keyalg','RSA','-keysize','2048','-validity','1','-dname','CN='+r.host,'-ext','SAN=ip:'+r.host,'-keystore',pfx,'-storetype','PKCS12','-storepass',password,'-keypass',password]);
 keytool(['-exportcert','-rfc','-alias','probe','-keystore',pfx,'-storepass',password,'-file',cert]);
 const leaf=new X509Certificate(readFileSync(cert));assert.equal(leaf.checkIP(r.host),r.host);
 const seed=randomBytes(16),fingerprint=createHash('sha256').update(leaf.raw).digest().subarray(0,16),token=createHash('sha256').update(seed).digest('hex');
 server=createServer({pfx:readFileSync(pfx),passphrase:password,minVersion:'TLSv1.2'},(req,res)=>{
  if(!peerAllowed(r,req.socket.remoteAddress)||Date.now()>=deadline||served)return reply(res,403,{error:'closed'});
  const auth=req.headers.authorization;
  if(typeof auth!=='string'||!/^Bearer [0-9a-f]{64}$/.test(auth)||!timingSafeEqual(Buffer.from(auth.slice(7)),Buffer.from(token)))return reply(res,401,{error:'denied'});
  if(req.method!=='GET'||req.url!=='/fixture/preflight')return reply(res,404,{error:'not_found'});
  served=true;res.on('finish',()=>{confirmed=true;});return reply(res,200,{confirmed:true,scope:'connectivity-only'});
 });
 server.on('connection',s=>{if(!peerAllowed(r,s.remoteAddress))s.destroy()});
 server.requestTimeout=8000;server.headersTimeout=8000;server.setTimeout(8000,s=>s.destroy());
 await new Promise((ok,no)=>{server.once('error',no);server.listen(r.port,r.host,ok)});
 assert.equal(server.address().address,r.host);
 deadline=Date.now()+600000;
 writeFileSync(codeFile,r.host+'\n'+Buffer.concat([seed,fingerprint]).toString('base64url')+'\n',{flag:'wx',encoding:'utf8',mode:0o600});owned=true;
 console.log('PRIVATE LAN CONNECTIVITY ONLY READY — local host/code file, no GPS or database');
 while(Date.now()<deadline&&!confirmed)await new Promise(ok=>setTimeout(ok,200));
 assert.ok(confirmed,'No authenticated probe response written');
 console.log('PASS private peer and authenticated TLS probe response written; require handset receipt');
}finally{
 try{if(owned)unlinkSync(codeFile)}finally{
  try{if(server?.listening)await new Promise(ok=>{const t=setTimeout(()=>server.closeAllConnections(),5000);server.close(()=>{clearTimeout(t);ok()});server.closeIdleConnections()})}
  finally{rmSync(temp,{recursive:true,force:true})}
 }
 console.log('B00 CONNECTIVITY PROBE CLEANUP COMPLETE');
}
