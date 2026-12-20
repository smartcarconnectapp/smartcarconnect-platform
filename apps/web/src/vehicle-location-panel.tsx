import {VehicleLocationMap} from './vehicle-location-map';
import {readOwnerLocation,type VehicleLocationScope} from './vehicle-location-model';
const label={off:'ปิดการแชร์ตำแหน่ง',waiting:'รอตำแหน่งจากโทรศัพท์',fresh:'ได้รับตำแหน่งจากโทรศัพท์',stale:'ยังไม่ได้รับตำแหน่งใหม่จากโทรศัพท์',unavailable:'ยังตรวจสอบสถานะตำแหน่งไม่ได้'} as const;
/** This component must be mounted only inside the authorized owner UI with a no-store API response. */
export function VehicleLocationPanel({snapshot,scope,now}:{snapshot:unknown;scope:VehicleLocationScope;now:number}){
  const v=readOwnerLocation(snapshot,scope,now);
  return <section className="space-y-2" aria-label="ตำแหน่งรถ">
    <p role={v.kind==='stale'?'alert':'status'}>{label[v.kind]}</p>
    {v.point&&<>
      <p className="text-xs text-muted-foreground">เวลาพิกัดล่าสุด <time dateTime={v.point.occurredAt}>{new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'}).format(new Date(v.point.occurredAt))}</time></p>
      <VehicleLocationMap point={v.point} fresh={v.kind==='fresh'}/>
    </>}
  </section>;
}
