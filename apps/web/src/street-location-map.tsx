import {useEffect,useRef,useState} from 'react';
import {circle,circleMarker,map,tileLayer,latLng,polyline, type Polyline, type Circle, type CircleMarker, type Map} from 'leaflet';
import 'leaflet/dist/leaflet.css';
import type {LocationPoint} from './vehicle-location-model';

const tileSources={
 'osm-standard':{
  url:'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  attribution:'© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap contributors</a>',
  maxZoom:19,
 },
} as const;
export type KnownSource=keyof typeof tileSources;
const precisionLimit=85.05112878;
export function StreetLocationMap({point,fresh,source,onUnavailable,route,trace,onChoose}:{point:LocationPoint|null;fresh:boolean;source:KnownSource;onUnavailable:()=>void;
 route?:[number,number][];trace?:[number,number][][];onChoose?:(point:[number,number])=>void}){
 const host=useRef<HTMLDivElement>(null);
 const view=useRef<{map:Map;pin:CircleMarker;accuracy:Circle;route:Polyline;trace:Polyline}|null>(null);
 const position=useRef(point);position.current=point;
 const unavailable=useRef(onUnavailable);unavailable.current=onUnavailable;
 const choose=useRef(onChoose);choose.current=onChoose;
 const [loading,setLoading]=useState(true);
 useEffect(()=>{
  if(!host.current)return;
  let m:Map|undefined, timer:number|undefined;
  let ready=false;
  try {
   setLoading(true);
   const p=position.current;
   if(p&&Math.abs(p.latitude)>precisionLimit){unavailable.current();return;}
   const start=p?latLng(p.latitude,p.longitude):latLng(15.70,100.13);
   m=map(host.current,{zoomControl:true,attributionControl:true,worldCopyJump:false,maxZoom:tileSources[source].maxZoom}).setView(start,p?15:12);
   m.on('click',e=>choose.current?.([Number(e.latlng.lat.toFixed(6)),Number(e.latlng.lng.toFixed(6))]));
   const provider=tileSources[source];
   const tiles=tileLayer(provider.url,{
    attribution:provider.attribution,maxZoom:provider.maxZoom,noWrap:true,keepBuffer:0,
    updateWhenIdle:true,updateWhenZooming:false,referrerPolicy:'origin',
   });
   tiles.on('tileload',()=>{ready=true;if(timer!==undefined)window.clearTimeout(timer);setLoading(false);});
   tiles.addTo(m);
   timer=window.setTimeout(()=>{if(!ready)unavailable.current();},7500);
   const accuracy=circle(start,{radius:p?.accuracyMeters??0,weight:p?1:0,fillOpacity:p?.accuracyMeters?.valueOf() ? .12 : 0,interactive:false}).addTo(m);
   const pin=circleMarker(start,{radius:p?8:0,weight:p?2:0,color:'#fff',fillColor:'#047857',fillOpacity:p?1:0,interactive:false}).addTo(m);
   const routeLine=polyline([],{color:'#155e75',weight:4,dashArray:'7 7',interactive:false}).addTo(m);
   const traceLine=polyline([],{color:'#047857',weight:4,interactive:false}).addTo(m);
   view.current={map:m,pin,accuracy,route:routeLine,trace:traceLine};
  }catch {unavailable.current();}
  return ()=>{if(timer!==undefined)window.clearTimeout(timer);view.current=null;m?.remove();};
 },[source]);
 useEffect(()=>{
  const v=view.current;
  if(!v||!point)return;
  if(Math.abs(point.latitude)>precisionLimit){unavailable.current();return;}
  const next=latLng(point.latitude,point.longitude), color=fresh?'#047857':'#a16207';
  v.pin.setLatLng(next).setStyle({fillColor:color});
  v.accuracy.setLatLng(next).setRadius(point.accuracyMeters).setStyle({color});
  // Update the existing layer; do not recreate the map or reload tiles on the usual in-view sample.
  if(!v.map.getBounds().pad(-.15).contains(next))v.map.panTo(next,{animate:false});
 },[point?.latitude,point?.longitude,point?.accuracyMeters,fresh]);
 useEffect(()=>{view.current?.route.setLatLngs(route??[]);},[route,source]);
 useEffect(()=>{view.current?.trace.setLatLngs(trace??[]);},[trace,source]);
 return <div className="space-y-1">
  {loading&&<p role="status" className="text-xs text-muted-foreground">กำลังเปิดแผนที่ถนน</p>}
  <div ref={host} role={onChoose?"region":"img"} aria-label={onChoose?"แผนที่สำหรับวาดเส้นทาง":"แผนที่ถนนแสดงตำแหน่งรถล่าสุด"} className="relative z-0 h-72 w-full overflow-hidden rounded-xl border border-border"/>
 </div>;
}
