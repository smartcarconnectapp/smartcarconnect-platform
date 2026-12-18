import {useState} from 'react';
import {ReceiptText} from 'lucide-react';

type CashbackStatus='pending'|'confirmed'|'paid'|'excluded';
type DemoOrder={id:string;orderedAt:string;item:string;purchaseSatang:number;cashbackSatang:number;status:CashbackStatus};

// One fictional member, no links, member IDs, tokens, network requests or persisted balances.
const orders:readonly DemoOrder[]=[
 {id:'DEMO-104',orderedAt:'2026-12-17',item:'ที่วางโทรศัพท์ในรถ',purchaseSatang:49000,cashbackSatang:1250,status:'pending'},
 {id:'DEMO-103',orderedAt:'2026-12-15',item:'ชุดทำความสะอาดรถ',purchaseSatang:79000,cashbackSatang:3000,status:'confirmed'},
 {id:'DEMO-102',orderedAt:'2026-12-10',item:'แปรงล้างล้อ',purchaseSatang:32000,cashbackSatang:1800,status:'paid'},
 {id:'DEMO-101',orderedAt:'2026-12-08',item:'ผ้าเช็ดรถ',purchaseSatang:19900,cashbackSatang:0,status:'excluded'},
];
const statuses={
 pending:{label:'รอตรวจสอบ',hint:'ยอดคาดการณ์ ยังไม่ยืนยัน',style:'bg-amber-50 text-amber-900'},
 confirmed:{label:'ยืนยันแล้ว',hint:'ยอดที่ยืนยันแล้ว แต่ยังไม่คืน',style:'bg-sky-50 text-sky-900'},
 paid:{label:'คืนแล้ว',hint:'ยอดที่คืนให้ผู้ใช้แล้ว',style:'bg-accent text-action-ink'},
 excluded:{label:'ไม่ได้รับเงินคืน',hint:'รายการที่ไม่เข้าเงื่อนไข',style:'bg-slate-100 text-slate-700'},
} satisfies Record<CashbackStatus,{label:string;hint:string;style:string}>;
const categories=['pending','confirmed','paid'] as const;
const filters=['all',...categories,'excluded'] as const;
const amounts=new Intl.NumberFormat('th-TH',{style:'currency',currency:'THB',currencyDisplay:'narrowSymbol'});
const dates=new Intl.DateTimeFormat('th-TH',{day:'numeric',month:'short',year:'numeric',timeZone:'Asia/Bangkok'});
const money=(satang:number)=>amounts.format(satang/100);
const totals=orders.reduce((acc,o)=>{acc[o.status]+=o.cashbackSatang;return acc;},{pending:0,confirmed:0,paid:0,excluded:0});

export function showPurchaseCashbackDemo(hostname:string){
 return hostname==='smartcarconnect-platform.vercel.app'||hostname==='smartcarconnect.vercel.app'||hostname==='localhost'||hostname==='127.0.0.1';
}

export function PurchaseCashbackDemo(){
 const [filter,setFilter]=useState<(typeof filters)[number]>('all');
 const rows=filter==='all'?orders:orders.filter(o=>o.status===filter);
 return <details className="rounded-2xl border border-border bg-surface">
  <summary className="min-h-11 cursor-pointer px-4 py-3 font-semibold text-action-ink">
   <ReceiptText size={16} aria-hidden="true" className="mr-2 inline-block align-text-bottom"/>ประวัติซื้อและเงินคืน <span className="font-normal text-muted-foreground">(ตัวอย่าง)</span>
  </summary>
  <section aria-label="ตัวอย่างประวัติซื้อและเงินคืน" className="min-w-0 space-y-4 border-t border-border p-3 sm:p-4">
   <p className="rounded-xl border border-border bg-accent px-3 py-2 text-sm"><strong>ข้อมูลจำลอง · DEV</strong><br/>ไม่ใช่ยอดของบัญชีคุณ ไม่ได้เชื่อมคำสั่งซื้อจริง และไม่สามารถรับหรือถอนเงินจากหน้านี้</p>
   <div className="space-y-2">
    <h2 className="text-base font-bold">เงินคืนของคุณ</h2>
    <p className="text-xs text-muted-foreground">แสดงเฉพาะส่วนที่คืนให้ผู้ซื้อ ไม่ใช่ค่าคอมมิชชันทั้งหมดของแพลตฟอร์ม</p>
    <div className="grid grid-cols-1 gap-2 sm:grid-cols-3" aria-label="ยอดตามสถานะ">
     {categories.map(status=><div key={status} className={'min-w-0 rounded-xl border border-border px-3 py-2 '+statuses[status].style}>
      <p className="text-sm font-semibold">{statuses[status].label}</p>
      <p className="text-lg font-bold tabular-nums">{money(totals[status])}</p>
      <p className="text-xs">{statuses[status].hint}</p>
     </div>)}
    </div>
    <p className="text-sm">ยอดรวมที่ยืนยันแล้ว (รวมที่คืนแล้ว) <strong className="tabular-nums">{money(totals.confirmed+totals.paid)}</strong></p>
   </div>
   <section aria-label="ประวัติคำสั่งซื้อ" className="min-w-0 space-y-2">
    <div className="flex flex-wrap items-center justify-between gap-2">
     <h2 className="text-base font-bold">ประวัติคำสั่งซื้อ</h2>
     <label className="flex min-w-0 items-center gap-2 text-sm">สถานะเงินคืน <select className="min-h-11 max-w-full rounded-lg border border-border bg-surface px-2" value={filter} onChange={e=>setFilter(e.target.value as (typeof filters)[number])}>
      {filters.map(f=><option value={f} key={f}>{f==='all'?'ทั้งหมด':statuses[f].label}</option>)}
     </select></label>
    </div>
    <p className="text-xs text-muted-foreground" aria-live="polite">แสดง {rows.length} จาก {orders.length} คำสั่งซื้อ</p>
    <div className="divide-y divide-border rounded-xl border border-border">
     {rows.map(o=><article key={o.id} aria-label={'คำสั่งซื้อ '+o.id} className="space-y-1 p-3 text-sm">
      <div className="flex flex-wrap items-start justify-between gap-x-3 gap-y-1">
       <h3 className="min-w-0 break-words font-semibold">{o.item}</h3>
       <span className={'rounded-full px-2 py-1 text-xs font-semibold '+statuses[o.status].style}>{statuses[o.status].label}</span>
      </div>
      <p className="text-xs text-muted-foreground"><time dateTime={o.orderedAt}>{dates.format(new Date(o.orderedAt+'T00:00:00+07:00'))}</time> · {o.id}</p>
      <dl className="flex flex-wrap gap-x-4 gap-y-1"><div className="flex gap-1 text-muted-foreground"><dt>ยอดซื้อ</dt><dd>{money(o.purchaseSatang)}</dd></div><div className="flex gap-1"><dt>{o.status==='pending'?'เงินคืนคาดการณ์':'เงินคืนของคุณ'}</dt><dd className="font-semibold tabular-nums">{money(o.cashbackSatang)}</dd></div></dl>
     </article>)}
    </div>
   </section>
  </section>
 </details>;
}
