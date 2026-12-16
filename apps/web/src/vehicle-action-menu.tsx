import type {LucideIcon} from 'lucide-react';
export type VehicleAction<T extends string>={id:T;label:string;Icon:LucideIcon};
export function VehicleActionMenu<T extends string>({actions,onSelect,disabled=false}:{actions:readonly VehicleAction<T>[];onSelect:(id:T)=>void;disabled?:boolean}){
 return <nav aria-label="เมนูงานรถ" className="grid grid-cols-2 gap-2 min-[360px]:grid-cols-3">{actions.map(({id,label,Icon})=><button key={id} type="button" disabled={disabled} onClick={()=>onSelect(id)} className="flex min-h-28 min-w-0 flex-col items-center justify-center gap-2 rounded-2xl border border-border bg-surface px-2 py-3 text-center focus-visible:outline-2 focus-visible:outline-offset-2 disabled:opacity-60"><span className="grid size-11 place-items-center rounded-xl bg-accent text-action-ink"><Icon size={24}/></span><span className="text-sm font-medium leading-snug">{label}</span></button>)}</nav>;
}
