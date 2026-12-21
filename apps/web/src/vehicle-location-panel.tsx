import {lazy,Suspense,useMemo,useState} from 'react';
import {HistoryRoadDescription,historySegments,useAutomaticRoadEstimate,useLiveHistory} from './owner-position-history';
import {VehicleLocationMap} from './vehicle-location-map';
import {readOwnerLocation,type VehicleLocationScope} from './vehicle-location-model';
const StreetMap=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
const thaiTime=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
const label={off:'ปิดการแชร์ตำแหน่ง',waiting:'รอตำแหน่งจากโทรศัพท์',fresh:'ได้รับตำแหน่งจากโทรศัพท์',stale:'ยังไม่ได้รับตำแหน่งใหม่จากโทรศัพท์',unavailable:'ยังตรวจสอบสถานะตำแหน่งไม่ได้'} as const;
/** This component must be mounted only inside the authorized owner UI with a no-store API response. */
export function VehicleLocationPanel({snapshot,scope,now,historyToken}:{snapshot:unknown;scope:VehicleLocationScope;now:number;historyToken?:string}){
  const v=readOwnerLocation(snapshot,scope,now);
  // This panel is only opened from the owner location UI: load street tiles on that action, not in the garage list.
  const [street,setStreet]=useState(true),[unavailable,setUnavailable]=useState(false);
  const source=import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'?'osm-standard':null;
  const fix=source&&street&&!unavailable&&v.point?JSON.stringify([v.point.occurredAt,v.point.receivedAt]):undefined;
  const points=useLiveHistory(historyToken,scope,fix);
  const trace=useMemo(()=>points?historySegments(points):undefined,[points]);
  const estimate=useAutomaticRoadEstimate(historyToken??'',scope,points);
  return <section className="space-y-2" aria-label="ตำแหน่งรถ">
    <p role={v.kind==='stale'?'alert':'status'}>{label[v.kind]}</p>
    {(v.kind!=='off'&&v.kind!=='unavailable')&&<p className="text-xs text-muted-foreground">แผนที่อัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่ · โทรศัพท์ส่งตำแหน่งทุกประมาณ 5 นาที</p>}
    {v.point&&<>
      <p className="text-xs text-muted-foreground">เวลาพิกัดล่าสุด <time dateTime={v.point.occurredAt}>{thaiTime.format(new Date(v.point.occurredAt))}</time></p>
      <p className="text-xs text-muted-foreground">ระบบได้รับ <time dateTime={v.point.receivedAt}>{thaiTime.format(new Date(v.point.receivedAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(v.point.accuracyMeters).toLocaleString('th-TH')} ม.</p>
      {source&&!unavailable&&<button className="rounded-lg border border-border px-3 py-2 text-sm" type="button" onClick={()=>setStreet(x=>!x)}>{street?'กลับแผนที่ภาพรวม':'เปิดแผนที่ถนน (OpenStreetMap)'}</button>}
      {unavailable&&<p role="status" className="text-sm">แผนที่ถนนไม่พร้อม ยังดูพิกัดล่าสุดในแผนที่ภาพรวมได้</p>}
      {source&&street&&!unavailable&&<HistoryRoadDescription result={estimate}/>}
      {source&&street&&!unavailable?<Suspense fallback={<p role="status">กำลังเปิดแผนที่ถนน</p>}>
       <StreetMap point={v.point} fresh={v.kind==='fresh'} source={source} historyTrace={trace} historyRoad={estimate?.lines} onUnavailable={()=>setUnavailable(true)}/>
      </Suspense>:<VehicleLocationMap point={v.point} fresh={v.kind==='fresh'}/>}
    </>}
  </section>;
}
