import {useEffect,useRef,useState} from 'react';
import {canvas,circle,circleMarker,map,tileLayer,latLng,latLngBounds,polyline, type Canvas, type Polyline, type Circle, type CircleMarker, type Map} from 'leaflet';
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
export type HistoryMapSample=Pick<LocationPoint,'latitude'|'longitude'|'accuracyMeters'|'occurredAt'>&{sequence:number};
const historyTime=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'medium',timeZone:'Asia/Bangkok'});
const precisionLimit=85.05112878;
export function StreetLocationMap({point,fresh,source,onUnavailable,route,trace,onChoose,anchors,fitRoute,onReady,historyPoints,historySamples,historyTrace,historyRoad,routineGapRoad,estimatedRoad,liveTrail=false}:{point:Pick<LocationPoint,'latitude'|'longitude'|'accuracyMeters'>|null;fresh:boolean;source:KnownSource;onUnavailable:()=>void;
 route?:[number,number][];trace?:[number,number][][];onChoose?:(point:[number,number])=>void;anchors?:[number,number][];fitRoute?:boolean;onReady?:()=>void;historyPoints?:[number,number][];historySamples?:HistoryMapSample[];historyTrace?:[number,number][][];historyRoad?:[number,number][][];routineGapRoad?:[number,number][][];liveTrail?:boolean;estimatedRoad?:[number,number][]}){
 const host=useRef<HTMLDivElement>(null);
 const view=useRef<{map:Map;pin:CircleMarker;accuracy:Circle;route:Polyline;trace:Polyline;historyLine:Polyline;historyRoad:Polyline;routineGap:Polyline;stops:CircleMarker[];samples:CircleMarker[];denseRenderer?:Canvas}|null>(null);
 const position=useRef(point);position.current=point;
 const unavailable=useRef(onUnavailable);unavailable.current=onUnavailable;
 const choose=useRef(onChoose);choose.current=onChoose;
 const reportReady=useRef(onReady);reportReady.current=onReady;
 const [loading,setLoading]=useState(true);
 const [showWhole,setShowWhole]=useState(false);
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
   tiles.on('tileload',()=>{if(!ready)reportReady.current?.();ready=true;if(timer!==undefined)window.clearTimeout(timer);setLoading(false);});
   tiles.addTo(m);
   timer=window.setTimeout(()=>{if(!ready)unavailable.current();},7500);
   const accuracy=circle(start,{radius:p?.accuracyMeters??0,weight:p?1:0,fillOpacity:p?.accuracyMeters?.valueOf() ? .12 : 0,interactive:false}).addTo(m);
   const pin=circleMarker(start,{radius:p?8:0,weight:p?2:0,color:'#fff',fillColor:'#047857',fillOpacity:p?1:0,interactive:false}).addTo(m);
   const routeLine=polyline([],{color:'#155e75',weight:4,dashArray:'7 7',interactive:false}).addTo(m);
   const traceLine=polyline([],{color:'#047857',weight:4,interactive:false}).addTo(m);
   const historyLine=polyline([],{color:'#334155',weight:3,opacity:.85,dashArray:'6 6',lineCap:'butt',className:'scc-position-history-line',interactive:false}).addTo(m);
   const historyRoad=polyline([],{color:'#7e22ce',weight:4,className:'scc-position-history-road-estimate',interactive:false}).addTo(m);
   const routineGap=polyline([],{color:'#b45309',weight:4,dashArray:'6 6',lineCap:'butt',interactive:false}).addTo(m);
   view.current={map:m,pin,accuracy,route:routeLine,trace:traceLine,historyLine,historyRoad,routineGap,stops:[],samples:[]};
  }catch {unavailable.current();}
  return ()=>{if(timer!==undefined)window.clearTimeout(timer);view.current=null;m?.remove();};
 },[source]);
 useEffect(()=>{
  const v=view.current;
  if(!v)return;
  if(!point){if(historySamples){v.pin.setRadius(0).setStyle({weight:0,fillOpacity:0});v.accuracy.setRadius(0).setStyle({weight:0,fillOpacity:0});}return;}
  if(Math.abs(point.latitude)>precisionLimit){unavailable.current();return;}
  const next=latLng(point.latitude,point.longitude), color=fresh?'#047857':'#a16207';
  v.pin.setLatLng(next).setRadius(8).setStyle({weight:2,fillOpacity:1,fillColor:color});
  v.accuracy.setLatLng(next).setRadius(point.accuracyMeters).setStyle({color,weight:1,fillOpacity:point.accuracyMeters ? .12 : 0});
  // Update the existing layer; do not recreate the map or reload tiles on the usual in-view sample.
  if(!showWhole&&!v.map.getBounds().pad(-.15).contains(next))v.map.panTo(next,{animate:false});
 },[point?.latitude,point?.longitude,point?.accuracyMeters,fresh,showWhole]);
 useEffect(()=>{
  const v=view.current;if(!v)return;
  for(const pin of v.samples)pin.remove();
  const samples=historySamples?.filter(p=>Math.abs(p.latitude)<=precisionLimit);
  const visible=samples?samples.map(p=>[p.latitude,p.longitude] as [number,number]):(historyPoints??[]).filter(([lat])=>Math.abs(lat)<=precisionLimit);
  // Keep every measured marker, but avoid hundreds of SVG nodes on slower phones.
  // Use a dedicated lower map pane so the current position remains above the history.
  if(visible.length>200&&!v.denseRenderer){
   const pane=v.map.createPane('scc-history-dense');pane.style.zIndex='399';
   v.denseRenderer=canvas({pane:'scc-history-dense',padding:0.1});
  }
  const renderer=visible.length>200?v.denseRenderer:undefined;
  v.samples=visible.map((p,i)=>{
   const sample=samples?.[i];
   const dot=circleMarker(p,{radius:5,color:'#fff',weight:1,fillColor:'#2f7fa0',fillOpacity:.82,className:'scc-position-history-point',interactive:!!sample,bubblingMouseEvents:false,...(renderer?{renderer}:{})}).addTo(v.map);
   if(sample)dot.bindPopup(()=>{
    const detail=document.createElement('div');
    const title=document.createElement('strong');title.textContent='จุดที่ '+sample.sequence;
    const time=document.createElement('div');time.textContent=historyTime.format(new Date(sample.occurredAt));
    const accuracy=document.createElement('div');accuracy.textContent='คลาดเคลื่อนประมาณ '+Math.ceil(sample.accuracyMeters)+' ม.';
    detail.append(title,time,accuracy);return detail;
   });
   return dot;
  });
  v.accuracy.bringToFront();v.pin.bringToFront();
  if(visible.length>1&&(!liveTrail||showWhole))v.map.fitBounds(latLngBounds(visible),{padding:[24,24],maxZoom:16,animate:false});
  else if(samples&&visible.length===1)v.map.setView(visible[0],15,{animate:false});
 },[historyPoints,historySamples,source,liveTrail,showWhole]);
 useEffect(()=>{
  const v=view.current;if(!v||!estimatedRoad?.length)return;
  const dashed=polyline(estimatedRoad,{color:'#7c3aed',weight:4,dashArray:'5 8',interactive:false}).addTo(v.map);
  const tip=circleMarker(estimatedRoad[estimatedRoad.length-1],{color:'#7c3aed',weight:3,radius:9,fillOpacity:.25,interactive:false}).addTo(v.map);
  if(!v.map.getBounds().contains(tip.getLatLng()))v.map.fitBounds(dashed.getBounds(),{padding:[24,24],animate:false,maxZoom:16});
  return ()=>{tip.remove();dashed.remove()};
 },[estimatedRoad,source]);
 useEffect(()=>{view.current?.route.setLatLngs(route??[]);},[route,source]);
 useEffect(()=>{view.current?.trace.setLatLngs(trace??[]);},[trace,source]);
 useEffect(()=>{const v=view.current;if(!v)return;if(!historyTrace?.some(line=>line.length>1)){v.historyLine.remove();return;}v.historyLine.setLatLngs(historyTrace);if(!v.map.hasLayer(v.historyLine))v.historyLine.addTo(v.map);},[historyTrace,source]);
 useEffect(()=>{view.current?.historyRoad.setLatLngs(historyRoad??[]);},[historyRoad,source]);
 useEffect(()=>{view.current?.routineGap.setLatLngs(routineGapRoad??[]);},[routineGapRoad,source]);
 useEffect(()=>{
  const v=view.current;if(!v)return;
  for(const pin of v.stops)pin.remove();
  v.stops=(anchors??[]).map((p,i)=>circleMarker(p,{radius:7,color:'#fff',weight:2,fillOpacity:1,fillColor:i===0?'#047857':'#0e7490',interactive:false}).addTo(v.map));
 },[anchors,source]);
 useEffect(()=>{
  if(!fitRoute||!route||route.length<2||!view.current)return;
  view.current.map.fitBounds(latLngBounds(route),{padding:[20,20],maxZoom:16,animate:false});
 },[fitRoute,route,source]);
 return <div className="space-y-1">
  {loading&&<p role="status" className="text-xs text-muted-foreground">กำลังเปิดแผนที่ถนน</p>}
  {liveTrail&&(historyPoints?.length??0)>1&&<button type="button" className="rounded-lg border border-border px-3 py-2 text-sm" onClick={()=>setShowWhole(x=>!x)}>{showWhole?'กลับไปที่ตำแหน่งรถ':'ดูเส้นทางทั้งเที่ยว'}</button>}
  <div ref={host} role={onChoose?"region":"img"} aria-label={onChoose?"แผนที่สำหรับวาดเส้นทาง":(historyPoints||historySamples)&&!liveTrail?"แผนที่ประวัติจุดที่ได้รับจริง":"แผนที่ถนนแสดงตำแหน่งรถล่าสุด"} className="relative z-0 h-72 w-full overflow-hidden rounded-xl border border-border"/>
 </div>;
}
