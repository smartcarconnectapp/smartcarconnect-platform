// In-process qualification engine. Directed candidate polylines are supplied by the offline fixture.
// Local tangent plane, metres; never write these inferred samples to the GPS or mileage tables.
export type Coord=[number,number];
export type Observation={at:number,p:Coord,accuracy:number};
const length=(a:Coord,b:Coord)=>Math.hypot((a[0]-b[0])*111195,(a[1]-b[1])*111195*Math.cos(a[0]*Math.PI/180));
function project(line:Coord[],p:Coord){
 let along=0,min=Infinity,offset=0;
 const cos=Math.cos(p[0]*Math.PI/180);
 for(let i=1;i<line.length;i++){
   const a=line[i-1],b=line[i],dx=(b[1]-a[1])*cos,dy=b[0]-a[0],len=length(a,b);
   if(len<.01)continue;
   const t=Math.max(0,Math.min(1,((p[1]-a[1])*cos*dx+(p[0]-a[0])*dy)/(dx*dx+dy*dy)));
   const error=length(p,[a[0]+dy*t,a[1]+(b[1]-a[1])*t]);
   if(error<min){min=error;offset=along+t*len}
   along+=len;
 }
 return {offset,error:min,along};
}
function clipped(line:Coord[],from:number,to:number):Coord[]{
 const result=[pointAt(line,from)];let s=0;
 for(let i=1;i<line.length;i++){
    s+=length(line[i-1],line[i]);if(s>from&&s<to)result.push(line[i]);
 }
 result.push(pointAt(line,to));return result;
}
function pointAt(line:Coord[],d:number):Coord{
 for(let i=1;i<line.length;i++){
   const a=line[i-1],b=line[i],len=length(a,b);
   if(d<=len&&len>0)return [a[0]+(b[0]-a[0])*d/len,a[1]+(b[1]-a[1])*d/len];
   d-=len;
 }
 return line[line.length-1];
}
export function onRoad(paths:Coord[][],start:Observation,guides:Observation[],prior?:Observation,end?:Observation){
 const unknown={kind:'unknown' as const};
 if(!paths.length||paths.length>32||guides.length<3||start.accuracy>30||end&&end.accuracy>30)return unknown;
 // A close return lane can cause one guide to snap far ahead and reject only
 // one of two practically indistinguishable alternatives. Check the winning
 // span against all paths, even the ones rejected by the progress filter.
 const choices=[];
 const sources=new Map<Coord[],Coord[]>();
 for(const line of paths){
  if(line.length<2||line.length>384||length(line[0],start.p)>Math.max(30,start.accuracy))continue;
  const a=project(line,start.p);
  const origin=a.offset,elapsed=(guides.at(-1)!.at-start.at)/1000;
  if(elapsed<=0||a.error>30)continue;
  // Exclude a U-turn immediately after a well measured, consistent approach.
  if(prior&&prior.at<start.at&&start.at-prior.at<=60000&&length(prior.p,start.p)>prior.accuracy+start.accuracy){
   const b=pointAt(line,origin+25);
   if(length(prior.p,b)+5<length(prior.p,start.p))continue;
  }
  let last=origin,when=start.at,score=0,bad=false;
  const matches=[];
  for(const g of guides){
   const z=project(line,g.p),dt=(g.at-when)/1000;
   if(dt<=0||z.error>g.accuracy+15||z.offset+g.accuracy<last||
      z.offset-last>dt*55.56+g.accuracy||z.offset-origin>(g.at-start.at)*.05556+start.accuracy){bad=true;break}
   score+=z.error/Math.max(1,g.accuracy);when=g.at;
   last=Math.max(last,z.offset);
   matches.push({at:g.at,offset:last,accuracy:g.accuracy});
  }
  if(bad)continue;
  const first=matches[0],tail=matches.at(-1)!;
  let steps=0;
  for(let i=1;i<matches.length;i++)if(matches[i].offset-matches[i-1].offset>2)steps++;
  if(steps<2||tail.offset-first.offset<=first.accuracy+tail.accuracy)continue;
  if(!end){
    const recent=matches.slice(-3);
    if(tail.offset-recent[0].offset<=recent[0].accuracy+tail.accuracy)continue;
  }
  let target=last;
  if(end){
   const b=project(line,end.p);
   if(end.at<=when||b.error>Math.max(20,end.accuracy)||b.offset+tail.accuracy<last||
      b.offset-last>(end.at-when)*.05556+tail.accuracy+end.accuracy||
      b.offset<origin||b.offset-origin>(end.at-start.at)*.05556+start.accuracy+end.accuracy)continue;
   target=b.offset;score+=b.error/Math.max(5,end.accuracy);
  }
  const estimated=matches.map(m=>({at:m.at,point:pointAt(line,Math.min(target,m.offset))}));
  const span=clipped(line,origin,target);
  sources.set(span,line);
  choices.push({kind:'estimated' as const,estimated,metres:Math.round(target-origin),score:score/matches.length,
    final:!!end,point:pointAt(line,target),at:when,road:span});
 }
 choices.sort((a,b)=>a.score-b.score);
 if(!choices.length||choices.length>1&&choices[1].score-choices[0].score<.35)return unknown;
 const best=choices[0],source=sources.get(best.road);
 const tolerance=Math.min(3,start.accuracy,end?.accuracy??Infinity,...guides.map(g=>g.accuracy));
 for(const other of paths){
   if(other===source||other.length<2||other.length>384)continue;
   if(length(other[0],start.p)>Math.max(30,start.accuracy))continue;
   let indistinguishable=true;
   for(let i=0;i<=16;i++){
     if(project(other,pointAt(best.road,best.metres*i/16)).error>tolerance){
       indistinguishable=false;break;
     }
   }
   if(indistinguishable)return unknown;
 }
 return best;
}
