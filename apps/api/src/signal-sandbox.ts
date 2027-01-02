import {onRoad,type Observation,type Coord} from './continuity-road.js';
export type TrialScope={vehicleId:string,periodId:string,scopeId:string,shareId:string};
type Pulse={at:number,state:'gps'|'no_fix'|'network'|'parked'|'acquiring',guides:number[][]};
const id=(s:TrialScope)=>[s.vehicleId,s.periodId,s.scopeId,s.shareId].join(':');
const valid=(v:unknown):v is number=>typeof v==='number'&&Number.isFinite(v);
const ms=(v:unknown):v is number=>valid(v)&&Number.isSafeInteger(v)&&v>0;
export function pulseOK(v:unknown):v is Pulse{
 if(!v||typeof v!=='object'||Array.isArray(v))return false;
 const p=v as Pulse;
 return Object.keys(p).sort().join(',')==='at,guides,state'&&ms(p.at)&&typeof p.state==='string'&&
  ['acquiring','gps','parked','network','no_fix'].includes(p.state)&&Array.isArray(p.guides)&&p.guides.length<=7&&
  p.guides.every((g,i)=>Array.isArray(g)&&g.length===4&&g.every(valid)&&ms(g[0])&&g[0]<=p.at&&p.at-g[0]<=90000&&
     (!i||g[0]-p.guides[i-1][0]>=15000)&&Math.abs(g[1])<=90&&Math.abs(g[2])<=180&&g[3]>0&&g[3]<=1500)
  &&(p.state!=='network'||!!p.guides.length&&p.at-p.guides.at(-1)![0]<=30000);
}
type Slot={ends:number;device:string;seen:number;last:number;lost:boolean;gps?:Observation;prior?:Observation;
  state?:Pulse['state'];guides:Observation[];review?:ReturnType<typeof onRoad>;latest?:string};
// Synthetic-only bounded single-process status. No background tracking or external routing.
export class SignalSandbox {
 private slots=new Map<string,Slot>();
 constructor(private roads:(s:TrialScope,start:Observation)=>Coord[][]=()=>[],private now=Date.now,
     private onLost:(key:string)=>void=()=>{}){}
 watch(){
    const timer=setInterval(()=>this.sweep(),1000);
    timer.unref();
    return ()=>{clearInterval(timer);this.slots.clear()};
 }
 stop(s:TrialScope,device:string){
    if(this.slots.get(id(s))?.device===device)this.slots.delete(id(s));
 }
 sweep(){
    const t=this.now();
    for(const [k,p] of this.slots){
      if(p.ends<=t){this.slots.delete(k);continue}
      if(!p.lost&&p.seen&&t-p.seen>=90000){p.lost=true;try{this.onLost(k)}catch{/* delivery errors cannot alter permits */}}
    }
 }
 update(s:TrialScope,device:string,endsAt:string,data:unknown){
    this.sweep();
    const now=this.now(),ends=Date.parse(endsAt),k=id(s);
    if(!Number.isFinite(ends)||ends<=now)return {};
    let x=this.slots.get(k);
    if(!x){
      if(this.slots.size>=128)return {};
      x={ends,device,seen:0,last:0,lost:false,guides:[]};this.slots.set(k,x);
    }
    if(x.device!==device||x.ends!==ends)return {};
    if(!pulseOK(data)||data.at<=x.last||data.at>now+2000||now-data.at>30000)return {contactVersion:1};
    x.seen=now;x.last=data.at;x.state=data.state;x.lost=false;
    for(const [at,lat,lon,accuracy] of data.guides){
      if(!x.gps||at<=x.gps.at||at<=(x.guides.at(-1)?.at??0))continue;
      if(x.guides.length>=1920)break;
      x.guides.push({at,p:[lat,lon],accuracy});
    }
    return {contactVersion:1,contactReceived:true};
 }
 // Only accepted live batches can close the gap. Backfill and replays never move the live marker.
 fixes(s:TrialScope,device:string,events:Record<string,unknown>[]){
    const x=this.slots.get(id(s));if(!x||x.device!==device||x.ends<=this.now())return;
    for(const row of events){
      const at=Date.parse(String(row.occurredAt)),accuracy=Number(row.accuracyMeters);
      if(!Number.isFinite(at)||at<=Date.parse(x.latest??'1970-01-01')||at>=x.ends||at>this.now())continue;
      x.latest=String(row.occurredAt);
      if(!(accuracy>0&&accuracy<=30))continue;
      const next:Observation={at,accuracy,p:[Number(row.latitude),Number(row.longitude)]};
      if(x.gps&&x.guides.length&&at>x.guides[0].at){
       const trace=x.guides.filter(g=>g.at<at);
       x.review=onRoad(this.roads(s,x.gps),x.gps,trace,x.prior,next);
       x.guides=x.guides.filter(g=>g.at>at);
      }
      x.prior=x.gps;x.gps=next;
      if(at>=x.last||x.guides.length===0)x.state='gps';
    }
 }
 owner(s:Omit<TrialScope,'shareId'>,started:string,ends:string,latest?:string){
    this.sweep();
    const slots=[...this.slots].filter(([k,x])=>k.startsWith([s.vehicleId,s.periodId,s.scopeId,''].join(':'))&&
      x.ends===Date.parse(ends)&&x.seen>=Date.parse(started)&&x.latest===latest);
    if(slots.length!==1)return {};
    const [k,x]=slots[0],now=this.now();
    if(!x.seen)return {};
    const status=x.lost?'lost':x.state==='network'&&now-(x.guides.at(-1)?.at??0)>30000?'no_fix':x.state;
    let estimate;
    if(status==='network'&&x.gps&&x.guides.length>=3&&now-x.guides.at(-1)!.at<=30000){
       const share={...s,shareId:k.split(':').at(-1)!};
       const match=onRoad(this.roads(share,x.gps),x.gps,x.guides,x.prior);
       if(match.kind==='estimated')estimate={road:match.road,at:match.at,kind:'estimated'};
    }
    // Compact separate projection, not a GPS location or an additive mileage ledger.
    const reviewed=x.review?.kind==='estimated'?{metres:x.review.metres,estimated:true}:undefined;
    return {contact32:{status,seen:x.seen,...(estimate?{estimate}:{}),...(reviewed?{reviewed}:{})}};
 }
}
