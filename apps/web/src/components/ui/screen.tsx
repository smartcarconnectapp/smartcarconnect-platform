import type {ReactNode} from 'react';
import {ArrowLeft} from 'lucide-react';
import {Button} from './button';
export function ScreenHeader({title,backLabel,onBack,disabled=false,action}:{title:string;backLabel:string;onBack:()=>void;disabled?:boolean;action?:ReactNode}){
 return <div className="flex min-w-0 items-center gap-3"><Button type="button" variant="secondary" aria-label={backLabel} disabled={disabled} onClick={onBack} className="grid size-11 shrink-0 place-items-center p-0"><ArrowLeft size={22} aria-hidden="true"/></Button><h1 className="min-w-0 flex-1 break-words text-xl font-bold">{title}</h1>{action}</div>;
}
export function ScreenStatus({children,tone='info',className=''}:{children:ReactNode;tone?:'info'|'loading'|'empty'|'success'|'error';className?:string}){
 return <p role={tone==='error'?'alert':'status'} data-tone={tone} className={'scc-status '+className}>{children}</p>;
}
export function SkipToContent(){return <a href="#main-content" className="scc-skip rounded-xl bg-surface px-4 py-3 font-semibold text-action-ink ring-1 ring-action-ink" onClick={e=>{e.preventDefault();document.getElementById('main-content')?.focus();}}>ข้ามไปยังเนื้อหาหลัก</a>;}
