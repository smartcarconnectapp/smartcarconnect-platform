import {pulseOK,type TrialScope} from './signal-sandbox.js';
import {onRoad,type Observation,type Coord} from './continuity-road.js';
import {loopbackRoadUrl,readBoundedJson,compactRoad,validRoutePoints} from './route-suggestion.js';

type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
type Row=Record<string,unknown>;
type Scope=Omit<TrialScope,'shareId'>;
type Match=Extract<ReturnType<typeof onRoad>,{kind:'estimated'}>;
type Trace={id:string;expires:number;gps?:Observation;prior?:Observation;guides:Observation[];
 estimate?:Match;review?:Match;generation:number;requested:number};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const record=(x:unknown):Row=>x&&typeof x==='object'&&!Array.isArray(x)?x as Row:{};
const iso=(x:number)=>new Date(x).toISOString();
const ok=(p:unknown):p is Coord=>Array.isArray(p)&&p.length===2&&p.every(Number.isFinite)&&Math.abs(p[0])<=90&&Math.abs(p[1])<=180;

// A separate opt-in for the local regional router. Never use a hosted URL, log coordinates,
// or expose raw evidence. Ambiguous alternatives are evaluated together or not at all.
export async function localRoads(start:Observation,last:Observation,transport=fetch):Promise<Coord[][]>{
 if(!validRoutePoints([start.p,last.p]))return [];
 const url=new URL(loopbackRoadUrl([start.p,last.p]));
 url.searchParams.set('alternatives','true');
 const r=await transport(url,{redirect:'error',cache:'no-store',signal:AbortSignal.timeout(1800)});
 if(!r.ok||!r.body){void r.body?.cancel().catch(()=>{});return []}
 const payload=record(await readBoundedJson(r.body,512000));
 if(payload.code!=='Ok'||!Array.isArray(payload.routes)||payload.routes.length>4)return [];
 const paths:Coord[][]=[];
 for(const row of payload.routes){
   const geo=record(record(row).geometry);
   if(geo.type!=='LineString'||!Array.isArray(geo.coordinates)||geo.coordinates.length>12000)return [];
   const line:Coord[]=[];
   for(const pair of geo.coordinates){
     if(!Array.isArray(pair)||pair.length!==2||!ok([pair[1],pair[0]]))return [];
     line.push([pair[1],pair[0]]);
   }
   const points=compactRoad(line);if(!points)return [];
   paths.push(points);
 }
 return paths;
}

// One admitted handset/vehicle pair only. Durable contact comes from PostgreSQL;
// the optional route overlay is disposable, bounded to the active share, not a mileage source.
export class Contact33 {
 private trace?:Trace;
 private sweeping=false;
 private awake=true;
 private revision=0;
 constructor(private query:Query,private device:string,private vehicle:string,
   private notify?:(share:string)=>void,private roads?:typeof localRoads){}
 allows(d:string,s:Scope){return d===this.device&&s.vehicleId===this.vehicle}
 stop(s:TrialScope,d:string){if(this.allows(d,s)&&this.trace?.id===s.shareId)this.trace=undefined}
 async sweep(){
   if(this.trace&&this.trace.expires<=Date.now())this.trace=undefined;
   if(this.sweeping||!this.awake)return;
   const revision=this.revision;
   this.sweeping=true;
   try{
     const count=(await this.query('SELECT scc.contact33_sweep($1::uuid,$2::uuid) AS result',[this.device,this.vehicle])).rows[0]?.result;
     if(count===-1&&this.revision===revision)this.awake=false;
   }
   catch{/* no synthetic alert when the database is unreachable */}
   finally{this.sweeping=false}
 }
 watch(){
   const timer=setInterval(()=>void this.sweep(),15000);
   timer.unref();return ()=>{clearInterval(timer);this.trace=undefined};
 }
 private match(x:Trace,end?:Observation){
   const start=x.gps,prior=x.prior,guides=x.guides.filter(g=>!end||g.at<end.at);
   const tail=guides.at(-1);
   if(!this.roads||!start||guides.length<3||!tail||(!end&&tail.at<=x.requested))return;
   x.requested=tail.at;
   const generation=x.generation;
   void this.roads(start,end??tail).then(paths=>{
     if(this.trace!==x||x.expires<=Date.now()||generation!==x.generation||(!end&&x.requested!==tail.at))return;
     const hit=onRoad(paths,start,guides,prior,end);
     if(end)x.review=hit.kind==='estimated'?hit:undefined;
     else x.estimate=hit.kind==='estimated'?hit:undefined;
   }).catch(()=>{/* missing graph never interrupts a permit */});
 }
 fixes(s:TrialScope,d:string,points:Row[]){
   const x=this.trace;
   if(!x||!this.allows(d,s)||x.id!==s.shareId||x.expires<=Date.now())return;
   for(const row of points){
     const at=Date.parse(String(row.occurredAt)),accuracy=Number(row.accuracyMeters);
     if(!Number.isFinite(at)||at<=(x.gps?.at??0)||at>Date.now()||at>=x.expires||!(accuracy>0&&accuracy<=30))continue;
     const p:Coord=[Number(row.latitude),Number(row.longitude)];if(!ok(p))continue;
     const next={at,p,accuracy};
     if(x.guides.length&&at>x.guides[0].at){x.generation++;x.review=undefined;this.match(x,next)}
     x.estimate=undefined;x.prior=x.gps;x.gps=next;x.guides=x.guides.filter(g=>g.at>at);
   }
 }
 async permit(s:TrialScope,d:string,digest:string,ends:string,header:unknown,value:unknown){
   if(!this.allows(d,s)||typeof header!=='string')return {};
   const token=/^v1:([a-f0-9-]{36}):(\d{13})$/.exec(header);
   if(header!=='v1'&&(!token||!uuid.test(token[1])))return {};
   const pulse=pulseOK(value)?value:undefined;
   if(pulse&&Math.abs(Date.now()-pulse.at)>30000)return {};
   try{
     const data=record((await this.query(
       'SELECT scc.contact33_write($1::uuid,$2::text,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::timestamptz,$8::text,$9::uuid,$10::timestamptz) AS result',
       [d,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId,pulse?iso(pulse.at):null,pulse?.state??null,
        token?.[1]??null,token?iso(Number(token[2])):null])).rows[0]?.result);
     if(data.contactVersion!==1||data.edgeParkVersion!==1)return {};
     this.awake=true;this.revision++;
     if(data.notify===true)try{this.notify?.(s.shareId)}catch{/* notice remains in inbox */}
     const expires=Date.parse(ends);
     if(this.roads&&expires>Date.now()){
       if(this.trace?.id!==s.shareId)this.trace={id:s.shareId,expires,guides:[],generation:0,requested:0};
       const x=this.trace;
       if(pulse&&data.contactReceived===true&&x.gps&&x.expires===expires){
         for(const [at,lat,lon,accuracy] of pulse.guides){
           if(at<=x.gps.at||at-(x.guides.at(-1)?.at??0)<15000||x.guides.length>=1920)continue;
           x.guides.push({at,p:[lat,lon],accuracy});
         }
         if(pulse.state==='network')this.match(x);
       }
     }
     return {edgeParkVersion:1,contactVersion:1,parkConfirmed:data.parkConfirmed===true,
       ...(data.contactReceived===true?{contactReceived:true}:{})};
   }catch{return {}} // No optional capability on missing schema or scope. Keep legacy permit.
 }
 async owner(subject:string,session:string,s:Scope,started:string,ends:string,latest?:string){
   if(s.vehicleId!==this.vehicle)return {};
   try{
     const data=record((await this.query(
       'SELECT scc.contact33_read($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::timestamptz,$8::timestamptz,$9::timestamptz) AS result',
       [subject,session,s.vehicleId,s.periodId,s.scopeId,this.device,started,ends,latest??null])).rows[0]?.result);
     const {seen,status,parkAt,id}=data,now=Date.now();
     if(typeof id!=='string'||!uuid.test(id)||typeof seen!=='number'||!Number.isSafeInteger(seen)||seen<Date.parse(started)||seen>now+2000||
       now>=Date.parse(ends)||typeof status!=='string'||!['gps','no_fix','network','parked','lost','acquiring','pending'].includes(status))return {};
     const x=this.trace?.id===id&&this.trace.expires===Date.parse(ends)?this.trace:undefined;
     const e=x?.estimate,review=x?.review;
     const estimate=status==='network'&&e&&e.at>now-30000&&latest&&x?.gps?.at===Date.parse(latest)?
       {kind:'estimated',at:e.at,road:e.road}:undefined;
     return {contact32:{seen,status,...(estimate?{estimate}:{}),...(review?{reviewed:{estimated:true,metres:review.metres}}:{})},
       ...(status==='parked'&&typeof parkAt==='string'&&Number.isFinite(Date.parse(parkAt))?
        {parkStatus:'parked',parkObservedAt:iso(Date.parse(parkAt))}:{})};
   }catch{return {}}
 }
}
export function createContact33(env:NodeJS.ProcessEnv,query:Query,notify?:(share:string)=>void){
 const d=env.SCC_CONTACT33_DEVICE,v=env.SCC_CONTACT33_VEHICLE;
 if(env.SCC_CONTACT33_ENABLED!=='true'||!d||!v||!uuid.test(d)||!uuid.test(v))return;
 return new Contact33(query,d,v,notify,env.SCC_CONTACT33_LOCAL_ROADS==='true'&&env.SCC_OWNER_ROUTE_ROUTER==='osrm-loopback'?localRoads:undefined);
}
