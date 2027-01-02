import type {RouteSuggester} from './route-suggestion.js';

type Pair=[number,number];
type Scope=[string,string,string,string,string];
type Query=(statement:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const point=(v:unknown):v is Pair=>Array.isArray(v)&&v.length===2&&Number.isFinite(v[0])&&Number.isFinite(v[1])&&Math.abs(v[0])<=80&&Math.abs(v[1])<=180;
function metres(a:Pair,b:Pair){
 const r=Math.PI/180,dlat=(b[0]-a[0])*r,dlon=(b[1]-a[1])*r;
 const h=Math.sin(dlat/2)**2+Math.cos(a[0]*r)*Math.cos(b[0]*r)*Math.sin(dlon/2)**2;
 return 12742000*Math.asin(Math.sqrt(Math.min(1,h)));
}
const read='SELECT scc.road_gap_review_v1($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::bigint) AS result';
/** A failure deliberately leaves the existing straight-line estimate untouched.
 * No public route, caller-supplied points, geometry storage, coordinates in logs or network fallback. */
export function roadGapReview(query:Query,suggest:RouteSuggester|undefined,timeoutMs=1500){
 let busy=false;
 return async(scope:Scope):Promise<boolean>=>{
  if(!suggest||busy)return false;
  busy=true;
  let timer:ReturnType<typeof setTimeout>|undefined;
  try{
   const {rows}=await query(read,[...scope,null,null]);
   const candidate=rows[0]?.result;
   if(rows.length!==1||!candidate||typeof candidate!=='object')return false;
   const {key,anchors,direct,seconds}=candidate as Record<string,unknown>;
   if(typeof key!=='string'||!/^[a-f0-9]{64}$/.test(key)||!Array.isArray(anchors)||anchors.length!==2||
      !point(anchors[0])||!point(anchors[1])||typeof direct!=='number'||!Number.isSafeInteger(direct)||direct<=20||
      typeof seconds!=='number'||!Number.isFinite(seconds)||seconds<12||
      Math.abs(metres(anchors[0],anchors[1])-direct)>1)return false;
   const line=await Promise.race([suggest([anchors[0],anchors[1]]),
    new Promise<null>(resolve=>{timer=setTimeout(()=>resolve(null),timeoutMs);})]);
   if(!Array.isArray(line)||line.length<2||line.length>384||!line.every(point))return false;
   const snap=Math.min(75,direct/5);
   if(metres(anchors[0],line[0])>snap||metres(anchors[1],line[line.length-1])>snap)return false;
   const distance=Math.round(line.reduce((sum,p,i)=>i?sum+metres(line[i-1],p):0,0));
   if(!Number.isSafeInteger(distance)||distance<direct||distance>Math.max(direct*4,direct+350)||distance*3.6>130*seconds)return false;
   const saved=await query(read,[...scope,key,distance]);
   return saved.rows.length===1&&(saved.rows[0].result as {applied?:unknown}|null)?.applied===true;
  }catch{return false;}
  finally{if(timer!==undefined)clearTimeout(timer);busy=false;}
 };
}
