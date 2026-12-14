// Suggestions are derived only from the currently admitted read response.
// No local persistence, writes, inference, or automatic application.
export function recentChoices(values:unknown[],maxLength=240):string[]{
 const seen=new Set<string>(),out:string[]=[];
 for(const value of values){
  if(typeof value!=='string')continue;
  const text=value.trim(),key=text.toLocaleLowerCase('th-TH');
  if(!text||text.length>maxLength||seen.has(key))continue;
  seen.add(key);out.push(text);if(out.length===4)break;
 }
 return out;
}
export function frequentCategories(rows:{vehicleId:string;kind:string;category:string}[],vehicleId:string,allowed:{code:string;name:string}[]){
 const counts=new Map<string,number>(),valid=new Set(allowed.map(x=>x.code));
 for(const row of rows)if(row.vehicleId===vehicleId&&row.kind==='GENERAL'&&valid.has(row.category))counts.set(row.category,(counts.get(row.category)??0)+1);
 return [...counts.entries()].sort((a,b)=>b[1]-a[1]).slice(0,4).map(([code])=>({value:code,label:allowed.find(x=>x.code===code)!.name}));
}
export function ActivityChoices({label,choices,onChoose,disabled=false}:{label:string;choices:{value:string;label:string}[];onChoose:(v:string)=>void;disabled?:boolean}){
 if(!choices.length)return null;
 return <div role="group" aria-label={label} className="space-y-1"><p className="text-xs text-muted-foreground">{label} · เลือกเพื่อใช้กับรายการนี้</p><div className="flex flex-wrap gap-2">{choices.map(x=><button key={x.value} type="button" disabled={disabled} onClick={()=>onChoose(x.value)} className="min-h-11 max-w-full break-words rounded-xl border border-border bg-surface px-3 py-2 text-sm text-action-ink focus-visible:outline-2 disabled:opacity-50">{x.label}</button>)}</div></div>;
}
export const textChoices=(values:unknown[],limit=240)=>recentChoices(values,limit).map(value=>({value,label:value}));
