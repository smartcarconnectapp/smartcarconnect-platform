// Single-process qualification only. Never constructed by the production database or router.
// Runs after authenticated store checks. Do not store coordinates, handset tokens or owner identity.
type Scope={vehicleId:string,periodId:string,scopeId:string};
type Share=Scope&{shareId:string};
type Entry={id:string,at:number,seen:number,until:number,first:number,notified:boolean,parked:boolean};
const ttl=90_000;
const key=(s:Scope)=>[s.vehicleId,s.periodId,s.scopeId].join(':');
const anchor=/^v1:([0-9a-f-]{36}):(\d{13})$/;
export class ParkedSandbox {
 private readonly slots=new Map<string,Entry>();
 constructor(private readonly notice:(s:Share)=>void,private readonly now:()=>number=Date.now,
    private readonly threshold:(s:Share)=>number|null=()=>20,
    readonly signal?:import('./signal-sandbox.js').SignalSandbox){}
 private k(s:Share,device:string){return [key(s),s.shareId,device].join(':')}
 stop(s:Share,device:string){this.slots.delete(this.k(s,device));this.signal?.stop(s,device)}
 // Called only for a foreground batch with an exact positive receipt. No backfill anchors.
 batch(s:Share,device:string,p:Record<string,unknown>){
   const now=this.now(),at=Date.parse(String(p.occurredAt)),k=this.k(s,device);
   const prior=this.slots.get(k);
   if(prior&&prior.at>=at)return;
   this.slots.delete(k);
   if(!Number.isFinite(at)||at>now||now-at>90000||!(Number(p.accuracyMeters)>0&&Number(p.accuracyMeters)<=20))return;
   for(const [id,v] of this.slots)if(now>v.until+420000)this.slots.delete(id);
   if(this.slots.size>=256)return;
   this.slots.set(k,{id:String(p.eventId),at,seen:0,until:now+ttl,first:0,notified:false,parked:false});
 }
 permit(s:Share,device:string,endsAt:string,value:unknown){
   if(typeof value!=='string')return {};
   const now=this.now(),end=Date.parse(endsAt);
   if(!Number.isFinite(end)||end<=now)return {};
   const k=this.k(s,device),row=this.slots.get(k);
   const ack={edgeParkVersion:1,parkConfirmed:false};
   if(value==='v1'){
     if(row?.parked){row.until=0;row.id='';} // retain unknown until a new measured fix
     return ack;
   }
   const token=anchor.exec(value);
   if(!token||!row||token[1]!==row.id||row.until<=now)return ack;
   const at=Number(token[2]);
   if(at<row.at||at<=row.seen||at>now||now-at>30000)return ack;
   if(!row.first)row.first=row.at;
   else if(at-row.seen>ttl)row.first=at;
   row.seen=at;row.until=Math.min(at+ttl,end);row.parked=true;
   const minutes=this.threshold(s);
   if(!row.notified&&minutes!==null&&minutes>0&&at-row.first>=minutes*60000){
      row.notified=true;try{this.notice(s)}catch{/* test notification failure must not interrupt a permit */}
   }
   return {...ack,parkConfirmed:true};
 }
 // Only decorate a currently authorized owner snapshot. A different latest fix never inherits the badge.
 owner(scope:Scope,started:string,ends:string,latest:string){
   const now=this.now(),start=Date.parse(started),end=Date.parse(ends);
   if(!(start<=now&&now<end))return {};
   const entries=[...this.slots].filter(([k,v])=>k.startsWith(key(scope)+':')&&v.at===Date.parse(latest)&&v.at>=start&&v.parked);
   if(entries.length!==1)return {};
   const v=entries[0][1];
   if(now>=v.until||v.until>end)return {parkStatus:'unknown'};
   return {parkStatus:'parked',parkObservedAt:new Date(v.seen).toISOString()};
 }
}
