import assert from 'node:assert/strict';
import {createRouteSuggester,parseTripAnchors,parsePlanAnchors} from '../../apps/api/dist/route-suggestion.js';
const base='http://127.0.0.1:5000';
const env={SCC_OWNER_ROUTE_WATCH_ENABLED:'true',SCC_OWNER_ROUTE_SUGGEST_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-loopback'};
let native=null, elapsed=0;
const router=createRouteSuggester(env,async (u,opts)=>{
 assert.equal(new URL(u).origin,base);
 const start=performance.now();const response=await fetch(u,opts);
 native=await response.clone().json();elapsed=performance.now()-start;return response;
});
const coord=(p)=>p[1]+','+p[0];
const km=(a,b)=>111.195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos(a[0]*Math.PI/180));
const nearest=async p=>{
 const r=await (await fetch(base+'/nearest/v1/driving/'+coord(p)+'?number=1')).json();
 assert.equal(r.code,'Ok');return r.waypoints[0].location.slice().reverse();
};
const city=await Promise.all([[15.7013,100.124],[15.7112,100.142],[15.6647,100.127]].map(nearest));
const a=parsePlanAnchors([city[0],city[2]]);
const draft=await router(a);
assert.ok(draft?.length>=3);assert.equal(native.code,'Ok');
const direct=native.routes[0];
assert.ok(direct.distance/1000>1);assert.ok(draft.some(p=>km(p,draft[0])+km(p,draft.at(-1))>km(draft[0],draft.at(-1))+.03));
const metrics={nativeVersion:'6.0.0',city:{nativeGeometry:direct.geometry.coordinates.length,vertices:draft.length,distanceKm:Math.round(direct.distance/100)/10,ms:Math.round(elapsed)}};
const via=await router(parsePlanAnchors(city));
assert.ok(via?.length>=3);assert.equal(native.waypoints.length,3);
assert.ok(via.some(p=>km(p,city[1])<.12));metrics.waypoint={vertices:via.length,distanceKm:Math.round(native.routes[0].distance/100)/10,ms:Math.round(elapsed)};
const trace=direct.geometry.coordinates.map(p=>p.slice().reverse());
const picked=[trace[0]];
let acc=0;
for(let i=1;i<trace.length;i++){
 acc+=km(trace[i-1],trace[i]);
 if(acc>=1.0){picked.push(trace[i]);acc=0;}
}
if(km(picked.at(-1),trace.at(-1))>.05)picked.push(trace.at(-1));
const ts=Date.parse('2026-12-20T12:00:00Z');const at=(n)=>new Date(ts+n*60000).toISOString();
const rows=picked.map(([lat,lng],i)=>({lat,lng,at:at(1+5*i),accuracy:12}));
const range={startedAt:at(0),endedAt:at(2+5*(rows.length-1))};
assert.equal(parseTripAnchors(rows.filter((_x,i)=>i!==1),range),null);
const trip=parseTripAnchors(rows,range);assert.ok(trip?.length>=3);
const fromTrip=await router(trip);assert.ok(fromTrip?.length>=3);
metrics.completedSyntheticTrip={fixes:rows.length,vertices:fromTrip.length,ms:Math.round(elapsed),gapRejected:true};

const snapError=(input,line)=>{
 let max=0;
 for(const pair of input){
  const [lng,lat]=pair;let best=Infinity;
  for(let i=1;i<line.length;i++){
   const [ay,ax]=line[i-1],[by,bx]=line[i];
   const c=Math.cos(ay*Math.PI/180),x=(bx-ax)*c,y=by-ay,z=(lng-ax)*c,w=lat-ay;
   const square=x*x+y*y;
   const t=square?Math.min(1,Math.max(0,(z*x+w*y)/square)):0;
   best=Math.min(best,111195*Math.hypot(z-t*x,w-t*y));
  }
  max=Math.max(max,best);
 }
 return max;
};
const regionalCases=[
 ['Nakhon Sawan–Kamphaeng Phet',[16.4833,99.5221]],
 ['Nakhon Sawan–Phitsanulok',[16.8211,100.2662]],
 ['Nakhon Sawan–Bangkok',[13.7564,100.5025]]
];
metrics.regional=[];
for(const [name,cityCenter] of regionalCases){
 const end=await nearest(cityCenter);
 const p=await router(parsePlanAnchors([city[0],end]));
 assert.ok(p?.length>=2,name+' must be saveable at the unchanged geometry accuracy');
 const rt=native.routes[0];
 const worstMeters=snapError(rt.geometry.coordinates,p);
 assert.ok(worstMeters<=10.15,name+' geometry precision: '+worstMeters);
 metrics.regional.push({name,engine:native.code,distanceKm:Math.round(rt.distance/100)/10,vertices:p.length,geometry:rt.geometry.coordinates.length,worstMeters:Number(worstMeters.toFixed(2)),ms:Math.round(elapsed)});
}
const sea=await router(parsePlanAnchors([[0,0],[.2,.2]]));assert.equal(sea,null);
metrics.offNetworkRejected=true;
console.log(JSON.stringify(metrics,null,2));
