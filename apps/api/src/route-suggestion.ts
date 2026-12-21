export const MAX_ROUTE_SHAPE_POINTS=384;
type Point=[number,number];
type Route=(points:Point[])=>Promise<Point[]|null>;
export type RouteSuggester=Route;
const number=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;
const delta=(a:number,b:number)=>((b-a+540)%360)-180;
const rad=Math.PI/180;
const distance=(a:Point,b:Point)=>111195*Math.hypot(b[0]-a[0],delta(a[1],b[1])*Math.cos((a[0]+b[0])*rad/2));
const point=(a:unknown):a is Point=>Array.isArray(a)&&a.length===2&&number(a[0],-80,80)&&number(a[1],-180,180);
const precision=(n:number)=>Math.round(n*1e6)/1e6;
const span=(a:Point,b:Point)=>Math.max(Math.abs(b[0]-a[0]),Math.abs(delta(a[1],b[1])));
const metersToSegment=(p:Point,a:Point,b:Point)=>{
 const c=Math.cos(a[0]*rad), x=delta(a[1],b[1])*c,y=b[0]-a[0],z=delta(a[1],p[1])*c,w=p[0]-a[0],sq=x*x+y*y;
 const s=sq?Math.min(1,Math.max(0,(z*x+w*y)/sq)):0;
 return 111195*Math.hypot(z-s*x,w-s*y);
};
export function parsePlanAnchors(input:unknown):Point[]|null{
 if(!Array.isArray(input)||input.length<2||input.length>7||!input.every(point))return null;
 if(input.some((p,i)=>i>0&&distance(input[i-1],p)<15))return null;
 return input.map(([lat,lng])=>[precision(lat),precision(lng)]);
}
export function parseTripAnchors(history:unknown,range:{startedAt:string;endedAt:string}):Point[]|null{
 if(!Array.isArray(history)||history.length<3||history.length>=100)return null;
 const start=Date.parse(range.startedAt),end=Date.parse(range.endedAt);
 if(!Number.isFinite(start)||!Number.isFinite(end)||end<=start)return null;
 const anchors:Point[]=[];
 let former:Point|null=null, t0=0, first=0, spread=0;
 for(const r of history){
  if(!r||typeof r!=='object'||!number(r.accuracy,1,30)||!point([r.lat,r.lng])||typeof r.at!=='string')continue;
  const t=Date.parse(r.at),p:Point=[precision(r.lat),precision(r.lng)];
  if(!Number.isFinite(t)||t<start||t>end||(former&&(t<=t0||t-t0>420000||distance(former,p)/(t-t0)*3600>150)))return null;
  if(!former)first=t;else spread+=distance(former,p);
  if(!anchors.length||distance(anchors.at(-1)!,p)>=20)anchors.push(p);
  former=p;t0=t;
 }
 if(!former||anchors.length<3||anchors.length>100||first-start>420000||end-t0>420000||spread<250)return null;
 return anchors;
}
export function compactRoad(points:Point[]):Point[]|null{
 if(points.length<2||points.length>12000)return null;
 // Keep short spans for the canonical corridor evaluator, and reject excessive complexity rather than raising tolerance.
 const dense:Point[]=[points[0]];
 for(let i=1;i<points.length;i++){
  const a=points[i-1],b=points[i];
  if(span(a,b)>1)return null;
  const steps=Math.max(1,Math.ceil(span(a,b)/.075));
  for(let j=1;j<=steps;j++){
   const s=j/steps, x=(a[1]+delta(a[1],b[1])*s+540)%360-180;
   const n:Point=[precision(a[0]+(b[0]-a[0])*s),precision(x)];
   if(distance(dense.at(-1)!,n)>.05)dense.push(n);
  }
  if(dense.length>16000)return null;
 }
 if(dense.length<2)return null;
 const keep=new Set<number>([0,dense.length-1]), stack:Array<[number,number]>=[[0,dense.length-1]];
 while(stack.length){
  const [a,b]=stack.pop()!;if(b-a<2)continue;
  let k=0,m=10;
  if(span(dense[a],dense[b])>.095)k=(a+b)>>1;
  else for(let i=a+1;i<b;i++){const d=metersToSegment(dense[i],dense[a],dense[b]);if(d>m){k=i;m=d;}}
  if(k){keep.add(k);if(keep.size>MAX_ROUTE_SHAPE_POINTS)return null;stack.push([a,k],[k,b]);}
 }
 const line=[...keep].sort((a,b)=>a-b).map(i=>dense[i]);
 return line.some((p,i)=>i>0&&span(line[i-1],p)>.1)?null:line;
}
export const ROUTER_PATH='/v1/road-route';
export const MAX_ROUTER_RESPONSE=1_500_000;
export const validRouterKey=(key:string|undefined):key is string=>!!key&&/^[A-Za-z0-9_-]{43,128}$/.test(key);
export const validRoutePoints=(p:unknown):p is Point[]=>Array.isArray(p)&&p.length>=2&&p.length<=100&&p.every(point);
export function loopbackRoadUrl(points:Point[]){
 const anchors=points.map(([lat,lng])=>lng.toFixed(6)+','+lat.toFixed(6)).join(';');
 const query=new URLSearchParams({geometries:'geojson',overview:'full',steps:'false',alternatives:'false',radiuses:points.map(()=>100).join(';')});
 return 'http://127.0.0.1:5000/route/v1/driving/'+anchors+'?'+query;
}
export async function readBoundedJson(body:ReadableStream<Uint8Array>,limit:number):Promise<unknown>{
 const reader=body.getReader(),decoder=new TextDecoder('utf-8',{fatal:true});
 let size=0,raw='',done=false;
 try{
  for(;;){
   const part=await reader.read();if(part.done){done=true;break;}
   size+=part.value.byteLength;if(size>limit)throw new Error('response_too_large');
   raw+=decoder.decode(part.value,{stream:true});
  }
  return JSON.parse(raw+decoder.decode());
 }finally{ if(!done)void reader.cancel().catch(()=>{});reader.releaseLock(); }
}
function hostedEndpoint(input:string|undefined):URL|undefined{
 if(!input)return;
 try{
  const u=new URL(input);
  if(u.protocol==='https:'&&!u.username&&!u.password&&u.pathname===ROUTER_PATH&&!u.search&&!u.hash&&u.href===input)return u;
 }catch{/* invalid deployment configuration */}
}
type OsrmResult={code?:string;routes?:{geometry?:{type?:string;coordinates?:unknown[]}}[];waypoints?:unknown[]};
export function createRouteSuggester(env:NodeJS.ProcessEnv,transport:typeof fetch=fetch,mode:'plan'|'history'='plan'):RouteSuggester|undefined{
 if(mode==='history'?env.SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED!=='true':
    (env.SCC_OWNER_ROUTE_WATCH_ENABLED!=='true'||env.SCC_OWNER_ROUTE_SUGGEST_ENABLED!=='true'))return undefined;
 const loopback=env.SCC_OWNER_ROUTE_ROUTER==='osrm-loopback';
 const hosted=env.SCC_OWNER_ROUTE_ROUTER==='osrm-hosted'?hostedEndpoint(env.SCC_OWNER_ROUTE_ROUTER_URL):undefined;
 const key=env.SCC_OWNER_ROUTE_ROUTER_KEY;
 if(!loopback&&!(hosted&&validRouterKey(key)))return undefined;
 let busy=0;
 return async points=>{
  if(busy>=3||!validRoutePoints(points))return null;
  busy++;
  try{
   const init:RequestInit={redirect:'error',cache:'no-store',signal:AbortSignal.timeout(4500)};
   const res=hosted
    ?await transport(hosted.href,{...init,method:'POST',headers:{authorization:'Bearer '+key,'content-type':'application/json'},body:JSON.stringify({anchors:points})})
    :await transport(loopbackRoadUrl(points),init);
   if(!res.ok||!res.body){void res.body?.cancel().catch(()=>{});return null;}
   const r=await readBoundedJson(res.body,MAX_ROUTER_RESPONSE) as OsrmResult;
   const g=r?.routes?.[0]?.geometry;
   if(r?.code!=='Ok'||!Array.isArray(r.routes)||r.routes.length!==1||g?.type!=='LineString'||!Array.isArray(g.coordinates)||g.coordinates.length>12000||
     !Array.isArray(r.waypoints)||r.waypoints.length!==points.length||!r.waypoints.every((w:unknown,i:number)=>{
      const p=(w as {location?:unknown})?.location;
      return Array.isArray(p)&&p.length===2&&point([p[1],p[0]])&&distance(points[i],[p[1],p[0]])<=100;
     }))return null;
   const line:Point[]=g.coordinates.flatMap((q:unknown)=>Array.isArray(q)&&q.length===2&&point([q[1],q[0]])?[[q[1],q[0]]]:[]);
   if(line.length!==g.coordinates.length||line.length<2||distance(points[0],line[0])>100||distance(points.at(-1)!,line.at(-1)!)>100)return null;
   return compactRoad(line);
  }catch{return null;}finally{busy--;}
 };
}
