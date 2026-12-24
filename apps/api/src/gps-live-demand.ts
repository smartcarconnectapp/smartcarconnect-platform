/**
 * Ephemeral demand signal only; never a location entitlement or position store.
 * A verified owner snapshot and a later independently authorized handset permit
 * must agree on the exact vehicle/period/scope and authoritative share end.
 * A missed refresh, server restart or capacity pressure falls back to normal.
 */
type Scope={vehicleId:string;periodId:string;scopeId:string};
type Kind='PERSONAL'|'COMPANY';
export const LIVE_UPLOAD_SECONDS=15;
export const LIVE_VIEW_LEASE_MS=25_000;
export const MAX_LIVE_VIEWS=32;
export class GpsLiveDemand {
 private readonly leases=new Map<string,number>();
 constructor(private readonly now:()=>number=Date.now,private readonly max=MAX_LIVE_VIEWS,private readonly allowed:(vehicle:string)=>boolean=()=>true){}
 private key(kind:Kind,s:Scope,endsAt:string) {
  return [kind,s.vehicleId,s.periodId,s.scopeId,endsAt].join(':');
 }
 private prune(t:number){for(const[k,until] of this.leases)if(until<=t)this.leases.delete(k);}
 request(kind:Kind,s:Scope,endsAt:string):boolean{
  const now=this.now(),end=Date.parse(endsAt);
  this.prune(now);
  if(!this.allowed(s.vehicleId)||!Number.isFinite(end)||end<=now)return false;
  const k=this.key(kind,s,endsAt);
  if(!this.leases.has(k)&&this.leases.size>=this.max)return false;
  this.leases.set(k,Math.min(end,now+LIVE_VIEW_LEASE_MS));return true;
 }
 interval(kind:Kind,s:Scope,endsAt:string):number|undefined{
  const now=this.now();this.prune(now);
  return this.allowed(s.vehicleId)&&this.leases.has(this.key(kind,s,endsAt))?LIVE_UPLOAD_SECONDS:undefined;
 }
}