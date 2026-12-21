export type VehicleLocationScope =
  {kind:'PERSONAL';vehicleId:string;periodId:string;scopeId:string} |
  {kind:'COMPANY';vehicleId:string;periodId:string;scopeId:string;fleetUseId?:string};
export type LocationPoint={occurredAt:string;receivedAt:string;latitude:number;longitude:number;accuracyMeters:number};
export type LocationSnapshot={kind:'off'|'waiting'|'fresh'|'stale'|'unavailable';point:LocationPoint|null};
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
  if(p.latest===null)return {kind:now-began>=ttl?'stale':'waiting',point:null};
  const q=record(p.latest);
  if(!q||!stamp(q.occurredAt)||!stamp(q.receivedAt)||!ranged(q.latitude,-90,90)||!ranged(q.longitude,-180,180)||
     !ranged(q.accuracyMeters,0,10000))return closed;
  const at=Date.parse(q.occurredAt), received=Date.parse(q.receivedAt);
  if(at<began||at>Math.min(now+30_000,Date.parse(p.endsAt))||received<at-30_000||received>now+30_000)return closed;
  return {kind:now-at>=ttl?'stale':'fresh',point:{occurredAt:q.occurredAt,receivedAt:q.receivedAt,latitude:q.latitude,longitude:q.longitude,accuracyMeters:q.accuracyMeters}};
}
