import type {LocationPoint} from './vehicle-location-model';
/** Approximation for the map only; never used as authoritative speed or an alert. */
export function displaySpeed(a:LocationPoint|undefined,b:LocationPoint|undefined):number|null{
 if(!a||!b||a.accuracyMeters<1||a.accuracyMeters>30||b.accuracyMeters<1||b.accuracyMeters>30)return null;
 const dt=(Date.parse(b.occurredAt)-Date.parse(a.occurredAt))/1000;
 if(!Number.isFinite(dt)||dt<5||dt>60)return null;
 const rad=Math.PI/180,la=a.latitude*rad,lb=b.latitude*rad;
 const h=Math.sin((lb-la)/2)**2+Math.cos(la)*Math.cos(lb)*Math.sin((b.longitude-a.longitude)*rad/2)**2;
 const d=12742000*Math.asin(Math.sqrt(Math.max(0,Math.min(1,h))));
 const v=d/dt*3.6;
 if(!Number.isFinite(v)||v>360)return null;
 if(d<=a.accuracyMeters+b.accuracyMeters||v<5)return Math.max(0,(d+a.accuracyMeters+b.accuracyMeters)/dt*3.6)<=5?0:null;
 return Math.round(v);
}
export function summarizeDisplaySpeed(points:readonly (LocationPoint&{segmentStart:boolean})[]){
 let peakKmh:number|null=null,movingSeconds=0,stoppedSeconds=0,unknownSeconds=0;
 for(let i=1;i<points.length;i++){
  const a=points[i-1],b=points[i],dt=(Date.parse(b.occurredAt)-Date.parse(a.occurredAt))/1000;if(!Number.isFinite(dt)||dt<=0)continue;
  const speed=b.segmentStart?null:displaySpeed(a,b);
  if(speed===null){unknownSeconds+=dt;continue;}
  peakKmh=Math.max(peakKmh??0,speed);if(speed===0)stoppedSeconds+=dt;else movingSeconds+=dt;
 }
 return {peakKmh,movingSeconds,stoppedSeconds,unknownSeconds};
}
