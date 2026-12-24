import type {LucideIcon} from 'lucide-react';
import {ChevronRight,Gauge} from 'lucide-react';

export type ActivityAction<T extends string>={id:T;label:string;Icon:LucideIcon};
const groups=[
 {label:'บันทึกประจำวัน',ids:['quick','energy','expense'],layout:'primary'},
 {label:'ดูแลและบำรุงรักษา',ids:['service','plan','care','products'],layout:'care'},
 {label:'เอกสารและความคุ้มครอง',ids:['tax','insurance'],layout:'rows'},
 {label:'ข้อมูลและการจัดการรถ',ids:['details','received','connections'],layout:'secondary'}
] as const;
const known=new Set<string>(['odometer','drivers',...groups.flatMap<string>(g=>[...g.ids])]);

/** Presents only actions admitted by the caller. No authorization or record-writing
 * semantics live here. Unknown authorized actions stay reachable. */
export function ActivityWorkspaceMenu<T extends string>({actions,onSelect,disabled=false,latestActualKm}:{actions:readonly ActivityAction<T>[];onSelect:(id:T)=>void;disabled?:boolean;latestActualKm?:number|null}){
 const odometer=actions.find(a=>a.id==='odometer');
 const actual=typeof latestActualKm==='number'&&Number.isFinite(latestActualKm)&&latestActualKm>=0?latestActualKm:null;
 const row=(a:ActivityAction<T>)=><button key={a.id} type="button" disabled={disabled} onClick={()=>onSelect(a.id)} className="flex min-h-12 w-full min-w-0 items-center gap-3 px-3 py-2 text-left focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-deep disabled:opacity-60"><a.Icon size={20} aria-hidden="true" className="shrink-0 text-action-ink"/><span className="min-w-0 flex-1 break-words text-sm font-medium">{a.label}</span><ChevronRight size={18} aria-hidden="true" className="shrink-0 text-muted-foreground"/></button>;
 const tile=(a:ActivityAction<T>,primary:boolean)=><button key={a.id} type="button" disabled={disabled} onClick={()=>onSelect(a.id)} className={'flex min-w-0 flex-col items-center justify-center gap-2 rounded-xl border border-border px-2 py-3 text-center focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-deep disabled:opacity-60 '+(primary?'min-h-24 bg-accent':'min-h-20 bg-surface')}><a.Icon size={primary?25:21} aria-hidden="true" className="shrink-0 text-action-ink"/><span className="break-words text-sm font-semibold leading-snug">{a.label}</span></button>;
 const remaining=actions.filter(a=>!known.has(a.id));
 return <nav aria-label="เมนูงานรถ" className="min-w-0 space-y-4">
  {odometer&&<button type="button" disabled={disabled} aria-label="เลขไมล์ล่าสุดและประวัติเลขไมล์" onClick={()=>onSelect(odometer.id)} className="flex min-h-12 w-full items-center gap-3 rounded-xl border border-border bg-surface px-3 py-2 text-left focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-deep disabled:opacity-60"><Gauge size={23} aria-hidden="true" className="shrink-0 text-action-ink"/><span className="min-w-0 flex-1"><span className="block text-xs text-muted-foreground">เลขไมล์ล่าสุดที่บันทึก</span><span className="block font-semibold">{actual===null?'ยังไม่มีข้อมูลยืนยัน':actual.toLocaleString('th-TH')+' กม.'}</span></span><ChevronRight size={18} aria-hidden="true" className="text-muted-foreground"/></button>}
  {actions.filter(a=>a.id==='drivers').map(a=><div key={a.id} className="rounded-xl border border-border bg-surface">{row(a)}</div>)}
  {groups.map(g=>{const entries=g.ids.flatMap(id=>{const a=actions.find(x=>x.id===id);return a?[a]:[];});if(!entries.length)return null;
   if(g.layout==='secondary')return <details key={g.label} className="rounded-xl border border-border bg-surface"><summary className="min-h-12 cursor-pointer px-3 py-3 font-semibold text-sm">{g.label}</summary><div className="divide-y divide-border border-t border-border">{entries.map(row)}</div></details>;
   return <section key={g.label} aria-label={g.label} className="space-y-2"><h2 className="text-sm font-semibold">{g.label}</h2>{g.layout==='rows'?<div className="divide-y divide-border rounded-xl border border-border bg-surface">{entries.map(row)}</div>:<div className={g.layout==='primary'?'grid grid-cols-2 gap-2':'grid grid-cols-2 gap-2 min-[360px]:grid-cols-3'}>{entries.map(a=>tile(a,g.layout==='primary'))}</div>}</section>;
  })}
  {remaining.length>0&&<section aria-label="งานอื่นๆ" className="space-y-2"><h2 className="text-sm font-semibold">งานอื่นๆ</h2><div className="divide-y divide-border rounded-xl border border-border bg-surface">{remaining.map(row)}</div></section>}
 </nav>;
}
