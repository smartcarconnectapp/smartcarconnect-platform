import {useState,type ReactNode} from 'react';
import {MapPin} from 'lucide-react';
/** Keep the vehicle menu lightweight; map and history are opened only on demand. */
export function VehicleLocationTools({children}:{children:ReactNode}){
 const [open,setOpen]=useState(false);
 return <details className="rounded-xl border border-border bg-surface px-3" onToggle={e=>setOpen(e.currentTarget.open)}>
  <summary className="flex min-h-11 cursor-pointer items-center gap-2 text-sm font-semibold text-action-ink list-none [&::-webkit-details-marker]:hidden"><MapPin size={16} aria-hidden="true"/><span className="flex-1">ตำแหน่งและประวัติ</span><span aria-hidden="true">{open?'−':'+'}</span></summary>
  {open&&<div className="space-y-2 border-t border-border py-3">{children}</div>}
 </details>;
}
