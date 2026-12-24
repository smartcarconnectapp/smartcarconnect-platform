/** Short-lived diagnostic for one consenting test handset. No point, ID, credentials,
 * free text, or durable row is recorded. Existing authorized permit remains required. */
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const fields=['edge','provider','registered','lease','callbacks','valid','stored','fixAgeSeconds','pending','batchHttp','abandoned'] as const;
const limits=[1,1,1,1,999999,999999,999999,3601,16,599,1];
export function parseEdgeDiagnostic(raw:unknown){
 if(typeof raw!=='string'||raw.length>96)return undefined;
 const a=raw.split(',');if(a.length!==fields.length+1||a[0]!=='v1')return undefined;
 const values=a.slice(1).map((x,i)=>/^(0|[1-9][0-9]{0,5})$/.test(x)&&Number(x)<=limits[i]?Number(x):NaN);
 if(values.some(x=>!Number.isFinite(x)))return undefined;
 if(values[5]>values[4]||values[6]>values[5])return undefined;
 if(values[9]!==0&&values[9]<100)return undefined;
 return Object.fromEntries(fields.map((k,i)=>[k,values[i]]));
}
export class EdgeDiagnostics {
 private readonly last={permit:0,'batch-v1':0};
 constructor(private readonly device:string,private readonly until:number,private readonly now=Date.now,
             private readonly write:(line:string)=>void=line=>console.info(line)){}
 allowed(device:string){return uuid.test(this.device)&&device===this.device&&this.now()<this.until;}
 log(device:string,action:'permit'|'batch-v1',status:string,raw:unknown,events:number,live:boolean){
  if(!this.allowed(device)||this.now()-this.last[action]<5000)return;
  if(!['ready','denied','invalid','conflict','rate_limited','unavailable'].includes(status))return;
  this.last[action]=this.now();
  // Only a ready authenticated permit may attach a device report. No raw header on failure.
  const report=action==='permit'&&status==='ready'?parseEdgeDiagnostic(raw):undefined;
  this.write('SCC_EDGE_DIAG '+JSON.stringify({action,status,events:Math.min(16,Math.max(0,events)),live,...(report?{report}:{report:'absent'})}));
 }
}
export function createEdgeDiagnostics(env:NodeJS.ProcessEnv,now=Date.now):EdgeDiagnostics|undefined{
 const id=env.SCC_GPS_EDGE_DIAGNOSTIC_DEVICE_ID??'',until=Date.parse(env.SCC_GPS_EDGE_DIAGNOSTIC_UNTIL??'');
 if(!uuid.test(id)||!Number.isFinite(until)||until<=now()||until-now()>30*60_000)return undefined;
 return new EdgeDiagnostics(id,until,now);
}