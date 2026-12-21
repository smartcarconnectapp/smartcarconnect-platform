import {createServer,type IncomingMessage,type ServerResponse} from 'node:http';
import {timingSafeEqual} from 'node:crypto';
import {ROUTER_PATH,MAX_ROUTER_RESPONSE,loopbackRoadUrl,readBoundedJson,validRouterKey,validRoutePoints} from './route-suggestion.js';

export function createRoadRouterGateway(key:string,fetchRoad:typeof fetch=fetch){
 if(!validRouterKey(key))throw new Error('Router key missing or invalid');
 const expected=Buffer.from('Bearer '+key);
 let busy=0;
 const send=(res:ServerResponse,status:number,body:unknown)=>{
  if(!res.destroyed&&!res.writableEnded)res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'}).end(JSON.stringify(body));
 };
 return createServer({requestTimeout:5000,headersTimeout:5000,maxHeaderSize:8192,connectionsCheckingInterval:1000},(req:IncomingMessage,res:ServerResponse)=>{
  const fail=(status:number)=>{res.setHeader('Connection','close');send(res,status,{status:'unavailable'});};
  if(req.method!=='POST'||req.url!==ROUTER_PATH){fail(404);return;}
  const auth=Buffer.from(req.headers.authorization??'');
  if(auth.length!==expected.length||!timingSafeEqual(auth,expected)){fail(401);return;}
  if(req.headers['content-type']!=='application/json'){fail(415);return;}
  const limit=8192,declared=Number(req.headers['content-length']);
  if(Number.isFinite(declared)&&declared>limit){fail(413);return;}
  if(busy>=3){fail(503);return;}
  busy++;
  void (async()=>{
   const abort=new AbortController();
   const timer=setTimeout(()=>{abort.abort();fail(504);req.destroy();},3900);
   res.once('close',()=>abort.abort());
   try{
    let size=0;const chunks:Buffer[]=[];
    for await(const part of req){
     const buf=Buffer.isBuffer(part)?part:Buffer.from(part);size+=buf.length;
     if(size>limit){fail(413);return;}chunks.push(buf);
    }
    let input:unknown;
    try{input=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(chunks)));}
    catch{fail(400);return;}
    if(!input||typeof input!=='object'||Object.keys(input).length!==1||!('anchors' in input)||!validRoutePoints(input.anchors)){fail(400);return;}
    const upstream=await fetchRoad(loopbackRoadUrl(input.anchors),{redirect:'error',cache:'no-store',signal:abort.signal});
    if(!upstream.ok||!upstream.body){void upstream.body?.cancel().catch(()=>{});fail(502);return;}
    const data=await readBoundedJson(upstream.body,MAX_ROUTER_RESPONSE);
    send(res,200,data);
   }catch{fail(502);}finally{clearTimeout(timer);busy--;}
  })();
 });
}
