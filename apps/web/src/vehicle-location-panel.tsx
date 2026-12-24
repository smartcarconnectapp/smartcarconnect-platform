import {lazy,Suspense,useState} from 'react';
import {useLiveShareTrail} from './vehicle-live-share-trail';
import {VehicleLocationMap} from './vehicle-location-map';
import {readOwnerLocation,type VehicleLocationScope} from './vehicle-location-model';
const StreetMap=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
const thaiTime=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
const label={off:'ปิดการแชร์ตำแหน่ง',waiting:'รอตำแหน่งจากโทรศัพท์',fresh:'ได้รับตำแหน่งจากโทรศัพท์',stale:'ยังไม่ได้รับตำแหน่งใหม่จากโทรศัพท์',unavailable:'ยังตรวจสอบสถานะตำแหน่งไม่ได้'} as const;
/** This component must be mounted only inside the authorized owner UI with a no-store API response. */
export function VehicleLocationPanel({snapshot,scope,now,token}:{snapshot:unknown;scope:VehicleLocationScope;now:number;token?:string}){
  const v=readOwnerLocation(snapshot,scope,now);
  const liveRequested=import.meta.env.VITE_SCC_GPS_EDGE_LIVE_ENABLED==='true'&&
    snapshot!==null&&typeof snapshot==='object'&&(snapshot as {liveViewRequested?:unknown}).liveViewRequested===true&&v.kind!=='off'&&v.kind!=='unavailable';
  const liveWaiting=liveRequested&&(!v.point||now-Date.parse(v.point.occurredAt)>90_000);
  // This panel is only opened from the owner location UI: load street tiles on that action, not in the garage list.
  const [street,setStreet]=useState(true),[unavailable,setUnavailable]=useState(false);
  const source=import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'?'osm-standard':null;
  const trail=useLiveShareTrail(token??'',scope,snapshot,v,Boolean(source&&street&&!unavailable&&import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED==='true'),liveRequested);
  return <section className="space-y-2" aria-label="ตำแหน่งรถ">
    <p role={v.kind==='stale'?'alert':'status'}>{liveWaiting?'รอพิกัดใหม่จากโทรศัพท์':label[v.kind]}</p>
    {(v.kind!=='off'&&v.kind!=='unavailable')&&<p className="text-xs text-muted-foreground">{liveRequested?'ติดตามสดเมื่อโทรศัพท์รองรับ · แสดงเฉพาะพิกัดที่ได้รับจริง':'แผนที่อัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่ · โทรศัพท์ส่งตำแหน่งเป็นระยะระหว่างแชร์'}</p>}
    {v.point&&<>
      <p className="text-xs text-muted-foreground">เวลาพิกัดล่าสุด <time dateTime={v.point.occurredAt}>{thaiTime.format(new Date(v.point.occurredAt))}</time></p>
      <p className="text-xs text-muted-foreground">ระบบได้รับ <time dateTime={v.point.receivedAt}>{thaiTime.format(new Date(v.point.receivedAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(v.point.accuracyMeters).toLocaleString('th-TH')} ม.</p>
      {source&&!unavailable&&<button className="rounded-lg border border-border px-3 py-2 text-sm" type="button" onClick={()=>setStreet(x=>!x)}>{street?'กลับแผนที่ภาพรวม':'เปิดแผนที่ถนน (OpenStreetMap)'}</button>}
      {unavailable&&<p role="status" className="text-sm">แผนที่ถนนไม่พร้อม ยังดูพิกัดล่าสุดในแผนที่ภาพรวมได้</p>}
      {trail&&<div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
       <span>เส้นทางรอบแชร์นี้ · {trail.markers.length} จุดที่ได้รับจริง</span>
       {trail.markers.length>1&&<span>เส้นประเชื่อมจุด ไม่ใช่เส้นทางตามถนน</span>}
      </div>}
      {source&&street&&!unavailable?<Suspense fallback={<p role="status">กำลังเปิดแผนที่ถนน</p>}>
       <StreetMap liveTrail={!!trail} historyPoints={trail?.markers} historyTrace={trail?.lines} point={v.point} fresh={v.kind==='fresh'&&!liveWaiting} source={source} onUnavailable={()=>setUnavailable(true)}/>
      </Suspense>:<VehicleLocationMap point={v.point} fresh={v.kind==='fresh'&&!liveWaiting}/>}
    </>}
  </section>;
}
