// USB localhost only, one synthetic incident, one opted-in browser, no GPS collection or hosted database.
import {createServer} from 'node:http';
import {generateKeyPairSync,randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {extname,resolve,sep} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createRoutePushTransport,handleOwnerRoutePush} from '../../apps/api/dist/owner-route-push.js';

const port=41739, origin='http://127.0.0.1:'+port;
const dist=fileURLToPath(new URL('../../apps/web/dist/',import.meta.url));
const id=randomUUID(),sessionId=randomUUID(),openedAt=new Date().toISOString();
const token=randomUUID();
const scope={kind:'PERSONAL',vehicleId:randomUUID(),periodId:randomUUID(),scopeId:randomUUID()};
const event={id:randomUUID(),...scope,label:'รถจำลอง (ไม่ใช่พิกัดจริง)',openedAt};
const key=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({format:'pem',type:'pkcs8'});
const transport=createRoutePushTransport({SCC_OWNER_ROUTE_WATCH_ENABLED:'true',SCC_OWNER_ROUTE_PUSH_ENABLED:'true',
 SCC_OWNER_ROUTE_PUSH_PRIVATE_KEY:key,SCC_OWNER_ROUTE_PUSH_SUBJECT:'https://smartcarconnect.vercel.app'});
if(!transport)throw Error('fixture key');
let endpoint=null,timer,delivered=false,used=false,opened=false;
const report=msg=>console.log(new Date().toISOString(),msg);
const identity={verify:async header=>header==='Bearer '+jwt?{kind:'verified',subject:id,sessionId}:{kind:'unauthorized'}};
const b64=value=>Buffer.from(JSON.stringify(value)).toString('base64url');
const exp=Math.floor(Date.now()/1000)+1800;
const jwt=b64({alg:'HS256',typ:'JWT'})+'.'+b64({sub:id,exp,role:'authenticated'})+'.'+token;
const fixture={access_token:jwt,refresh_token:'local-fixture-only',token_type:'bearer',expires_at:exp,expires_in:1800,
 user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:openedAt}};
const store={owner:async(_sub,_sid,action,supplied)=>{
 if(action==='register'){
  if(used&&endpoint!==supplied)return {status:'conflict'};
  if(!used&&!endpoint){
   endpoint=supplied;report('OPTED_IN_ON_DEVICE');
   timer=setTimeout(async()=>{
    const current=endpoint;if(!current)return;
    used=true;delivered=true;
    const outcome=await transport.send(current);
    report('REAL_PUSH_PROVIDER_'+outcome.toUpperCase());
   },45000);
  }
 }
 if(action==='revoke'&&endpoint===supplied){clearTimeout(timer);endpoint=null;delivered=false;report('OPTED_OUT_ON_DEVICE');}
 if(action==='inbox'){
  if(delivered&&!opened){opened=true;report('AUTHORIZED_INBOX_OPENED_AFTER_TEST_EVENT');}
  return {status:'ready',events:delivered?[event]:[]};
 }
 return {status:'ready',registered:!!endpoint&&supplied===endpoint};
}};
const types={'.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.html':'text/html; charset=utf-8',
 '.svg':'image/svg+xml','.png':'image/png','.webmanifest':'application/manifest+json'};
function send(res,status,json){res.writeHead(status,{'Content-Type':'application/json; charset=utf-8'});res.end(JSON.stringify(json));}
async function read(req){
 let text='';for await(const data of req){text+=data;if(text.length>8192)return null;}
 try{return JSON.parse(text);}catch{return null;}
}
const server=createServer(async(req,res)=>{
 res.setHeader('Cache-Control','no-store');
 if(req.headers.host!=='127.0.0.1:'+port)return send(res,403,{status:'fixture_only'});
 try{
  if(await handleOwnerRoutePush(req,res,identity,{store,transport},read))return;
  const path=new URL(req.url,origin).pathname;
  if(path==='/api/identity/config')return send(res,200,{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:true});
  if(path==='/api/identity/session'&&req.headers.authorization==='Bearer '+jwt)return send(res,200,{status:'active',accountId:id,providers:['facebook']});
  if(path==='/api/health/ready')return send(res,200,{status:'ready',revision:'physical-loopback'});
  if(path==='/api/garage'&&req.headers.authorization==='Bearer '+jwt)return send(res,200,{status:'ready',garageId:scope.scopeId,privateAvailable:true,selectedVehicleId:null,vehicles:[],catalog:{makes:[],models:[],variants:[]}});
  if(path==='/api/vehicles/owner-location'&&req.headers.authorization==='Bearer '+jwt&&delivered){
   const body=await read(req);
   if(body?.vehicleId===scope.vehicleId&&body.periodId===scope.periodId&&body.scopeId===scope.scopeId){
    report('AUTHORIZED_SYNTHETIC_MAP_OPENED');
    const now=new Date().toISOString();
    return send(res,200,{status:'ready',view:'owner',scope,sharingState:'sharing',startedAt:openedAt,endsAt:new Date(Date.now()+900000).toISOString(),
     latest:{latitude:0,longitude:0,occurredAt:now,receivedAt:now,accuracyMeters:10}});
   }
  }
  if(path.startsWith('/api/'))return send(res,403,{status:'denied'});
  if(req.method!=='GET')return send(res,405,{status:'denied'});
  const file=resolve(dist,'.'+(path==='/'?'/index.html':path));
  if(!file.startsWith(dist.endsWith(sep)?dist:dist+sep))return send(res,404,{status:'not_found'});
  let content=await readFile(file);
  if(file===resolve(dist,'index.html')){
   // The fabricated token is confined to USB loopback. Disallow external requests from the fixture page.
   res.setHeader('Content-Security-Policy',"default-src 'self'; script-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; form-action 'none'");
   const local="<script>localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',"+JSON.stringify(JSON.stringify(fixture))+");if(!location.hash)location.hash='scc-route-alerts';</script>";
   content=content.toString('utf8').replace('</head>',local+'</head>').replace('<div id="root">','<p style="margin:12px">ทดสอบ USB เท่านั้น · ไม่มีพิกัดจริง · แจ้งเตือนประมาณ 45 วินาทีหลังเปิดรับ</p><div id="root">');
  }
  res.writeHead(200,{'Content-Type':types[extname(file)]??'application/octet-stream'});
  res.end(content);
 }catch{return send(res,404,{status:'not_found'});}
});
server.listen(port,'127.0.0.1',()=>report('USB_LOOPBACK_FIXTURE_READY'));
setTimeout(()=>{clearTimeout(timer);endpoint=null;server.close();server.closeAllConnections();},900000).unref();
