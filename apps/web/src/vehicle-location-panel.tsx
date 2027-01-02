import {lazy,Suspense,useState,useMemo} from 'react';
import {PhoneStatusEntry} from './phone-status-entry';
import {useMapPointPlayback} from './use-map-point-playback';
import {historySegments} from './owner-position-history';
import {displaySpeed} from './gps-display-speed';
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
  const liveWaiting=!v.presence&&liveRequested&&(!v.point||now-Date.parse(v.point.occurredAt)>90_000);
  // This panel is only opened from the owner location UI: load street tiles on that action, not in the garage list.
  const [street,setStreet]=useState(true),[unavailable,setUnavailable]=useState(false);
  const source=import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'?'osm-standard':null;
  const trailEnabled=Boolean(source&&street&&!unavailable&&import.meta.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED==='true');
  const trail=useLiveShareTrail(token??'',scope,snapshot,v,trailEnabled,liveRequested);
  // Normal batch mode only; direct demand mode and saved history remain immediate.
  const playbackKey=trailEnabled&&!v.contactLabel&&!v.presence&&!liveRequested&&v.kind==='fresh'&&v.point&&token?
   [scope.kind,scope.vehicleId,scope.periodId,scope.scopeId,scope.kind==='COMPANY'?scope.fleetUseId??'':'',(snapshot as {startedAt:string}).startedAt].join(':'):null;
  const playback=useMapPointPlayback(playbackKey,token??'',v.point,trail?.points);
  const shownTrail=useMemo(()=>{
   if(!trail||!playback.point||!playbackKey)return trail;
   const points=trail.points.filter(p=>p.occurredAt<=playback.point!.occurredAt);
   return {markers:points.map(p=>[p.latitude,p.longitude] as [number,number]),lines:historySegments(points)};
  },[trail,playback.point,playbackKey]);
  const speed=useMemo(()=>{
   if(import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED!=='true'||v.presence||!trail||!playback.point||v.kind!=='fresh')return null;
   const i=trail.points.findIndex(p=>p.occurredAt===playback.point!.occurredAt&&p.receivedAt===playback.point!.receivedAt);
   return i>0?displaySpeed(trail.points[i-1],trail.points[i]):null;
  },[trail,playback.point,v.kind,v.presence]);
  return <section className="space-y-2" aria-label="ตำแหน่งรถ">
    <p role={v.kind==='stale'&&!v.presence?'alert':'status'}>{v.contactLabel?v.contactLabel:v.presence==='parked'?'จอดอยู่ · โทรศัพท์ออนไลน์ · แสดงจุดจอดล่าสุด':v.presence==='unknown'?'ยังยืนยันสถานะรถไม่ได้ · แสดงพิกัดล่าสุด':liveWaiting?'รอพิกัดใหม่จากโทรศัพท์':label[v.kind]}</p>
    {v.reviewMetres!==undefined&&<p>ทบทวนช่วงขาด GPS · ประมาณ {v.reviewMetres} เมตร · ไม่นำไปบวกเลขไมล์</p>}
    {!v.contactLabel&&!v.presence&&(v.kind!=='off'&&v.kind!=='unavailable')&&<p className="text-xs text-muted-foreground">{liveRequested?'ติดตามสดเมื่อโทรศัพท์รองรับ · แสดงเฉพาะพิกัดที่ได้รับจริง':'แผนที่อัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่ · โทรศัพท์ส่งตำแหน่งเป็นระยะระหว่างแชร์'}</p>}
    {token&&scope.kind==='PERSONAL'&&(v.contactExpiry!==undefined||v.contactLabel!==undefined)&&v.kind!=='off'&&v.kind!=='unavailable'&&import.meta.env.VITE_SCC_GPS_EDGE_HISTORY_ENABLED==='true'&&<PhoneStatusEntry token={token} scope={scope}/>}
    {v.point&&<>
      <p className="text-xs text-muted-foreground">เวลาพิกัดล่าสุด <time dateTime={v.point.occurredAt}>{thaiTime.format(new Date(v.point.occurredAt))}</time></p>
      <p className="text-xs text-muted-foreground">ระบบได้รับ <time dateTime={v.point.receivedAt}>{thaiTime.format(new Date(v.point.receivedAt))}</time> · คลาดเคลื่อนประมาณ {Math.ceil(v.point.accuracyMeters).toLocaleString('th-TH')} ม.</p>
      {source&&!unavailable&&<button className="rounded-lg border border-border px-3 py-2 text-sm" type="button" onClick={()=>setStreet(x=>!x)}>{street?'กลับแผนที่ภาพรวม':'เปิดแผนที่ถนน (OpenStreetMap)'}</button>}
      {unavailable&&<p role="status" className="text-sm">แผนที่ถนนไม่พร้อม ยังดูพิกัดล่าสุดในแผนที่ภาพรวมได้</p>}
      {playback.behind&&playback.point&&<div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground"><span>แผนที่กำลังแสดงพิกัดเวลา <time dateTime={playback.point.occurredAt}>{thaiTime.format(new Date(playback.point.occurredAt))}</time></span><button type="button" className="underline text-action-ink" onClick={playback.showLatest}>ดูจุดล่าสุด</button></div>}
      {!v.contactLabel&&!v.presence&&import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true'&&street&&source&&!unavailable&&<p className="text-sm text-muted-foreground">ความเร็ว {speed===null?'ไม่ทราบ':`ประมาณ ${speed} กม./ชม.`}</p>}
      {shownTrail&&<div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
       <span>เส้นทางรอบแชร์นี้ · {shownTrail.markers.length} จุดที่ได้รับจริง</span>
       {shownTrail.markers.length>1&&<span>เส้นประเชื่อมจุด ไม่ใช่เส้นทางตามถนน</span>}
      </div>}
      {source&&street&&!unavailable?<Suspense fallback={<p role="status">กำลังเปิดแผนที่ถนน</p>}>
       <StreetMap estimatedRoad={v.estimatedRoad} liveTrail={!!shownTrail} historyPoints={shownTrail?.markers} historyTrace={shownTrail?.lines} point={playback.point} fresh={!v.contactLabel&&!v.presence&&v.kind==='fresh'&&!liveWaiting} source={source} onUnavailable={()=>setUnavailable(true)}/>
      </Suspense>:<VehicleLocationMap point={v.point} fresh={!v.contactLabel&&!v.presence&&v.kind==='fresh'&&!liveWaiting}/>}
    </>}
  </section>;
}
