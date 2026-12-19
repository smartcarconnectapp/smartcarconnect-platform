// Tri-state delivery evidence comes from the authenticated vehicle endpoint.
// Neither the toggle position nor a cached/mobile timestamp proves delivery.
export type DeliveryHealth = { state:'off'|'waiting'|'receiving'|'stale'; lastFreshAt:string|null };
export function readDeliveryHealth(data:unknown):DeliveryHealth|null {
  if(!data||typeof data!=='object')return null;
  const d=data as Record<string,unknown>;
  const state=d.state, lastFreshAt=d.lastFreshAt;
  if(state!=='off'&&state!=='waiting'&&state!=='receiving'&&state!=='stale')return null;
  if(lastFreshAt!==null&&(typeof lastFreshAt!=='string'||!Number.isFinite(Date.parse(lastFreshAt))))return null;
  return {state,lastFreshAt};
}
export const missingDeliveryCopy='ยังไม่ได้รับตำแหน่งจากโทรศัพท์';
