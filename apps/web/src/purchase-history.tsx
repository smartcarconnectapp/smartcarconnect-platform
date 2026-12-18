import {useEffect,useState} from 'react';
import {ReceiptText} from 'lucide-react';
import {Button} from './components/ui/button';

type Report={id:string;title:string|null;reportedAt:string};
type History={rows:Report[];total:number;nextCursor:string|null};
const reportTime=new Intl.DateTimeFormat('th-TH',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Bangkok'});
function readHistory(value:unknown):History {
 const h=value as History;
 if(!h||!Number.isSafeInteger(h.total)||h.total<0||!Array.isArray(h.rows)||h.rows.length>25||
    !h.rows.every(r=>r&&typeof r.id==='string'&&(r.title===null||typeof r.title==='string')&&
      typeof r.reportedAt==='string'&&Number.isFinite(Date.parse(r.reportedAt)))||
    (h.nextCursor!==null&&(typeof h.nextCursor!=='string'||h.rows.at(-1)?.id!==h.nextCursor)))throw Error('invalid history');
 return h;
}
export function PurchaseHistory({token,revision}:{token:string;revision:number}) {
 const [open,setOpen]=useState(false),[page,setPage]=useState<{before:string|null;revision:number;sequence:number}>({before:null,revision,sequence:0});
 const before=page.revision===revision?page.before:null;
 const [data,setData]=useState<History|null>(null),[phase,setPhase]=useState<'loading'|'ready'|'error'>('loading');
 useEffect(()=>{
  if(!open)return;
  const controller=new AbortController(),timeout=setTimeout(()=>controller.abort('timeout'),15000);
  setPhase('loading');
  if(!before)setData(null);
  void (async()=>{
   try{
    const response=await fetch('/api/saved-products',{
     method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},cache:'no-store',
     signal:controller.signal,body:JSON.stringify({action:'purchaseHistory',...(before?{before}:{})}),
    });
    if(!response.ok)throw Error('history unavailable');
    const body=await response.json();
    const history=readHistory(body?.purchaseReports);
    if(controller.signal.aborted)return;
    setData(previous=>{
     if(!before||!previous)return history;
     const seen=new Set(previous.rows.map(r=>r.id));
     return {...history,rows:[...previous.rows,...history.rows.filter(r=>!seen.has(r.id))]};
    });
    setPhase('ready');
   }catch{if(!controller.signal.aborted||controller.signal.reason==='timeout'){setData(null);setPhase('error');}}
   finally{clearTimeout(timeout);}
  })();
  return()=>{clearTimeout(timeout);controller.abort();};
 },[open,page,before,token,revision]);
 return <details className="rounded-2xl border border-border bg-surface" onToggle={e=>{const visible=e.currentTarget.open;setOpen(visible);if(!visible){setData(null);setPhase('loading');setPage(p=>({before:null,revision,sequence:p.sequence+1}));}}}>
  <summary className="min-h-11 cursor-pointer px-4 py-3 font-semibold text-action-ink">
   <ReceiptText size={16} aria-hidden="true" className="mr-2 inline-block align-text-bottom"/>ประวัติการซื้อและเงินคืน
  </summary>
  {open&&<section aria-label="ประวัติการซื้อและเงินคืน" className="space-y-4 border-t border-border p-3 sm:p-4">
   <p className="text-sm text-muted-foreground">แสดงเฉพาะรายการที่คุณกด «บันทึกว่าซื้อแล้ว» การกด «ซื้อซ้ำ» อย่างเดียวจะไม่นับเป็นการซื้อ</p>
   {phase==='loading'&&!data&&<p role="status" className="text-sm">กำลังโหลดประวัติการซื้อ…</p>}
   {phase==='error'&&<div className="flex flex-wrap items-center gap-2"><p role="status" className="text-sm">โหลดประวัติการซื้อไม่ได้</p><Button type="button" onClick={()=>{setPage(p=>({before:null,revision,sequence:p.sequence+1}));}}>ลองใหม่</Button></div>}
   {data&&<>
    <dl className="grid grid-cols-1 gap-2 sm:grid-cols-2">
     <div className="rounded-xl border border-border px-3 py-2"><dt className="text-sm">รายการที่แจ้งซื้อ</dt><dd className="text-xl font-bold tabular-nums">{data.total.toLocaleString('th-TH')}</dd></div>
     <div className="rounded-xl border border-border px-3 py-2"><dt className="text-sm">เงินคืนของคุณ</dt><dd className="font-semibold">ยังไม่มียอดยืนยัน</dd></div>
    </dl>
    <p className="text-xs text-muted-foreground">การแจ้งซื้อไม่ใช่การยืนยันคำสั่งซื้อหรือสิทธิ์รับเงินคืน</p>
    {data.rows.length===0?<p className="rounded-xl border border-border p-3 text-sm">ยังไม่มีรายการที่คุณแจ้งซื้อ</p>:
     <div className="divide-y divide-border rounded-xl border border-border">
      {data.rows.map(r=><article key={r.id} className="space-y-1 p-3 text-sm">
       <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="min-w-0 break-all font-semibold">{r.title||'สินค้าที่บันทึก'}</h3>
        <span className="rounded-full bg-amber-50 px-2 py-1 text-xs font-semibold text-amber-900">รอตรวจสอบ</span>
       </div>
       <p className="text-xs text-muted-foreground">แจ้งซื้อ <time dateTime={r.reportedAt}>{reportTime.format(new Date(r.reportedAt))}</time></p>
      </article>)}
     </div>}
    {data.nextCursor&&<Button type="button" disabled={phase==='loading'} onClick={()=>setPage(p=>({before:data.nextCursor,revision,sequence:p.sequence+1}))}>{phase==='loading'?'กำลังโหลด…':'ดูรายการเพิ่มเติม'}</Button>}
   </>}
  </section>}
 </details>;
}
