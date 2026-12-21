import type {RouteSuggester} from './route-suggestion.js';
type Anchor=[number,number];
type Sample={latitude:number;longitude:number;accuracyMeters:number;occurredAt:string;segmentStart:boolean};
const distance=(a:Anchor,b:Anchor)=>111195*Math.hypot(b[0]-a[0],(b[1]-a[1])*Math.cos((a[0]+b[0])*Math.PI/360));
// Cap work per open history map; no routing on the ingest path.
export async function estimateHistoryRoadPairs(points:readonly Sample[],suggest:RouteSuggester,limit=18){
 const valid:{pointIndex:number;anchors:Anchor[];direct:number;seconds:number}[]=[];
 let partial=false;
 for(let i=1;i<points.length;i++){
  const a=points[i-1],b=points[i];
  const seconds=(Date.parse(b.occurredAt)-Date.parse(a.occurredAt))/1000;
  if(b.segmentStart||seconds<=0||seconds>420||a.accuracyMeters>100||b.accuracyMeters>100||
     Math.abs(a.latitude)>80||Math.abs(b.latitude)>80||Math.abs(a.longitude-b.longitude)>180){partial=true;continue;}
  const anchors:Anchor[]=[[a.latitude,a.longitude],[b.latitude,b.longitude]];
  const direct=distance(anchors[0],anchors[1]);
  if(direct>=20)valid.push({pointIndex:i,anchors,direct,seconds});
 }
 const recent=valid.slice(-Math.min(48,Math.max(1,limit)));
 if(recent.length<valid.length)partial=true;
 const lines:(Anchor[]|null)[]=recent.map(()=>null);
 let next=0,expired=false;
 let timeout:ReturnType<typeof setTimeout>|undefined;
 try{
  await Promise.race([Promise.all(Array.from({length:Math.min(3,recent.length)},async()=>{
   while(!expired&&next<recent.length){
    const i=next++, {anchors,direct,seconds}=recent[i];
    try{
     const line=await suggest(anchors);
     if(expired||!line||line.length<2||line.length>384)continue;
     const length=line.reduce((n,p,k)=>n+(k?distance(line[k-1],p):0),0);
     if(length<=Math.max(4*direct,direct+350)&&length/seconds*3.6<=130)lines[i]=line;
    }catch{/* Do not bridge a failed lookup or fall back to public routing. */}
   }
  })),new Promise<void>(res=>{timeout=setTimeout(()=>{expired=true;res();},4700);})]);
 }finally{expired=true;if(timeout!==undefined)clearTimeout(timeout);}
 const rendered=lines.filter((line):line is Anchor[]=>line!==null);
 return {lines:rendered,partial:partial||rendered.length<recent.length,
  pairs:new Map(recent.map((edge,i)=>[edge.pointIndex,lines[i]] as const))};
}

export async function estimateHistoryRoad(points:Sample[],suggest:RouteSuggester){
 const {lines,partial}=await estimateHistoryRoadPairs(points,suggest);
 return {lines,partial};
}
