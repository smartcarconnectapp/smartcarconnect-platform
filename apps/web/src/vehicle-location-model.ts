export type VehicleLocationScope =
  {kind:'PERSONAL';vehicleId:string;periodId:string;scopeId:string} |
  {kind:'COMPANY';vehicleId:string;periodId:string;scopeId:string;fleetUseId?:string};
export type LocationPoint={occurredAt:string;receivedAt:string;latitude:number;longitude:number;accuracyMeters:number};
export type LocationSnapshot=Contact&{kind:'off'|'waiting'|'fresh'|'stale'|'unavailable';point:LocationPoint|null;presence?:'parked'|'unknown'};
type Contact={contactLabel?:string;contactExpiry?:number;estimatedRoad?:[number,number][];reviewMetres?:number};
function contactInfo(raw:unknown,now:number,began:number):Contact{
  const p=record(raw);if(!p||!ranged(p.seen,began,now+30000))return {};
  if(p.status==='lost'||now-p.seen>=90000)return {contactLabel:'ขาดการติดต่อกับโทรศัพท์ · ไม่ใช่ตำแหน่งสด'};
  let contactExpiry=p.seen+90000;
  const e=record(p.estimate),r=record(p.reviewed);
  const reviewMetres=r?.estimated===true&&ranged(r.metres,0,1600000)?r.metres:undefined;
  if(p.status==='network'&&e?.kind==='estimated'&&ranged(e.at,began,now+2000)&&now-e.at<30000&&Array.isArray(e.road)&&
    e.road.length>1&&e.road.length<=385&&e.road.every((v:unknown)=>Array.isArray(v)&&v.length===2&&ranged(v[0],-90,90)&&ranged(v[1],-180,180))){
    return {contactLabel:'ออนไลน์ · ตำแหน่งประมาณตามแนวถนน ไม่ใช่ GPS',estimatedRoad:e.road,contactExpiry:Math.min(contactExpiry,e.at+30000)};
  }
  const contactLabel=p.status==='pending'?'ออนไลน์ · ยังไม่ได้รับพิกัด GPS ใหม่':p.status==='network'?'ออนไลน์ · ยังระบุถนนไม่ได้':p.status==='no_fix'?'ออนไลน์ · ยังไม่มีสัญญาณ GPS ที่ใช้ได้':
    p.status==='acquiring'?'ออนไลน์ · กำลังหาตำแหน่ง':undefined;
  return {contactLabel,contactExpiry,reviewMetres};
}
const closed:LocationSnapshot={kind:'unavailable',point:null};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const record=(x:unknown):Record<string,unknown>|null=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;
const ranged=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;
const stamp=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
// Allow scheduling, upload and fetch latency, including older 5-minute Android clients.
const ttl=7*60_000;
/** Only server-authorized owner snapshots may render; reject stale request scopes on navigation. This is not an authorization boundary. */
export function readOwnerLocation(payload:unknown,scope:VehicleLocationScope,now:number):LocationSnapshot{
  const p=record(payload),s=record(p?.scope);
  if(!p||!s||!Number.isFinite(now)||p.status!=='ready'||p.view!=='owner'||
     ![scope.vehicleId,scope.periodId,scope.scopeId].every(x=>uuid.test(x))||
     (scope.kind==='COMPANY'&&scope.fleetUseId!==undefined&&!uuid.test(scope.fleetUseId))||
     s.kind!==scope.kind||s.vehicleId!==scope.vehicleId||s.periodId!==scope.periodId||s.scopeId!==scope.scopeId||
     (s.fleetUseId??null)!==(scope.kind==='COMPANY'?scope.fleetUseId??null:null))return closed;
  if(p.sharingState==='stopped'||p.sharingState==='not_started')return {kind:'off',point:null};
  if(p.sharingState!=='sharing'||!stamp(p.startedAt)||Date.parse(p.startedAt)>now+30_000||
     !stamp(p.endsAt)||Date.parse(p.endsAt)<=Date.parse(p.startedAt))return closed;
  if(now>=Date.parse(p.endsAt))return {kind:'off',point:null};
  const began=Date.parse(p.startedAt);
  const contact=contactInfo(p.contact32,now,began);
  if(p.latest===null)return {...contact,kind:now-began>=ttl?'stale':'waiting',point:null};
  const q=record(p.latest);
  if(!q||!stamp(q.occurredAt)||!stamp(q.receivedAt)||!ranged(q.latitude,-90,90)||!ranged(q.longitude,-180,180)||
     !ranged(q.accuracyMeters,0,10000))return closed;
  const at=Date.parse(q.occurredAt), received=Date.parse(q.receivedAt);
  if(at<began||at>Math.min(now+30_000,Date.parse(p.endsAt))||received<at-30_000||received>now+30_000)return closed;
  // A presence receipt never changes the measurement timestamp.
  const observed=stamp(p.parkObservedAt)?Date.parse(p.parkObservedAt):NaN;
  const parked=p.parkStatus==='parked'&&observed>=at&&observed<=now+30000&&now-observed<90000;
  const presence=parked?'parked' as const:p.parkStatus!==undefined?'unknown' as const:undefined;
  return {...contact,kind:now-at>=ttl?'stale':'fresh',...(presence?{presence}:{}),point:{occurredAt:q.occurredAt,receivedAt:q.receivedAt,latitude:q.latitude,longitude:q.longitude,accuracyMeters:q.accuracyMeters}};
}
