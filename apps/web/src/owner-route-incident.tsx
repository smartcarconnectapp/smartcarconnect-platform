import {lazy,Suspense,useEffect,useState} from 'react';
import type {LocationPoint,VehicleLocationScope} from './vehicle-location-model';

const Street=lazy(()=>import('./street-location-map').then(m=>({default:m.StreetLocationMap})));
type Incident=VehicleLocationScope&{id:string;openedAt:string};
type Evidence={point:Omit<LocationPoint,'receivedAt'>;route:[number,number][]};
const time=new Intl.DateTimeFormat('th-TH',{dateStyle:'short',timeStyle:'short',timeZone:'Asia/Bangkok'});
export function OwnerRouteIncident({token,incident}:{token:string;incident:Incident}){
 const {id,openedAt,kind,vehicleId,periodId,scopeId}=incident;
 const [state,setState]=useState<{token:string;result:Evidence|null}|null>(null);
 const [mapOpen,setMapOpen]=useState(false);
 const source=import.meta.env.VITE_SCC_MAP_TILE_PROVIDER==='osm-standard'?'osm-standard':null;
 useEffect(()=>{
  const controller=new AbortController();
  const scope={kind,vehicleId,periodId,scopeId};
  void (async()=>{
   let result:Evidence|null=null;
   try{
    const r=await fetch('/api/vehicles/owner-route-watch',{method:'POST',cache:'no-store',redirect:'error',
     headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
     body:JSON.stringify({scope,details:{action:'incident',incidentId:id}}),
     signal:AbortSignal.any([controller.signal,AbortSignal.timeout(8000)])});
    if(r.ok){
     const b=await r.json(),p=b.point;
     if(b.status==='ready'&&Object.entries(scope).every(([k,v])=>b.scope?.[k]===v)&&p&&
      Number.isFinite(p.lat)&&Math.abs(p.lat)<=90&&Number.isFinite(p.lng)&&Math.abs(p.lng)<=180&&
      Number.isFinite(p.accuracy)&&p.accuracy>0&&p.accuracy<=30&&Number.isFinite(Date.parse(p.at))&&
      Date.parse(p.at)===Date.parse(openedAt)){
      result={point:{latitude:p.lat,longitude:p.lng,occurredAt:p.at,accuracyMeters:p.accuracy},route:Array.isArray(b.route)?b.route:[]};
     }
    }
   }catch{/* Expired, revoked or offline is never replaced by the current position. */}
   if(!controller.signal.aborted)setState({token,result});
  })();
  return()=>controller.abort();
 },[id,openedAt,kind,vehicleId,periodId,scopeId,token]);
 if(state?.token!==token)return <p role="status">กำลังเปิดหลักฐานของเหตุ</p>;
 if(!state.result)return <p role="status">เปิดหลักฐานของเหตุนี้ไม่ได้</p>;
 const {point,route}=state.result;
 return <section className="space-y-2 rounded border p-2" aria-label="หลักฐานเหตุออกนอกเส้นทาง">
  <p>พิกัดขณะตรวจพบเหตุ · {time.format(new Date(point.occurredAt))}</p>
  <p className="text-sm">ข้อมูลย้อนหลัง ไม่ใช่พิกัดปัจจุบัน · ความแม่นยำประมาณ {Math.ceil(point.accuracyMeters)} ม.</p>
  {source&&<button type="button" className="underline" aria-expanded={mapOpen} onClick={()=>setMapOpen(v=>!v)}>{mapOpen?'ปิดแผนที่':'ดูจุดเกิดเหตุบนแผนที่'}</button>}
  {source&&mapOpen&&<Suspense fallback={<p>กำลังเปิดแผนที่</p>}><Street point={point} fresh={false} source={source} route={route} onUnavailable={()=>setMapOpen(false)}/></Suspense>}
 </section>;
}
