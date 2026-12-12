import {useEffect,useState} from 'react';
import {Button} from './components/ui/button';
import type {GarageAccess} from './identity';
type Metrics={eligible:number;mature:number;exposed:number;clicked:number;recordedCare:number;reportedCare:number;unknownCare:number;coveragePercent:string|null;completionPercent:string|null};
type Report={status:'ready';availability:'DISABLED'|'INSUFFICIENT'|'AVAILABLE';period?:string;metrics:Metrics|null;uptake:null};
export function CareAnalytics({access}:{access:GarageAccess}){
 const [data,setData]=useState<Report|null>(null),[loading,setLoading]=useState(true),[error,setError]=useState(''),[reload,setReload]=useState(0);
 useEffect(()=>{const ctrl=new AbortController();let current=true;setData(null);setLoading(true);setError('');
  void (async()=>{try{const r=await fetch('/api/admin/care-analytics',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify({action:'list'}),cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error(r.status===403?'ไม่มีสิทธิ์ดูรายงาน':'ไม่สามารถโหลดรายงานได้');
   const d=await r.json() as Report;if(d.status!=='ready'||!['DISABLED','INSUFFICIENT','AVAILABLE'].includes(d.availability)||d.uptake!==null||(d.availability==='AVAILABLE'?!d.metrics:d.metrics!==null))throw Error('รายงานไม่สมบูรณ์');
   if(current)setData(d);
  }catch(e){if(current)setError(e instanceof Error?e.message:'ไม่สามารถโหลดรายงานได้');}finally{if(current)setLoading(false);}})();
  return()=>{current=false;ctrl.abort();};
 },[access.accountId,access.token,reload]);
 const m=data?.metrics;
 const rows=m?[
  ['รอบดูแลที่เข้าเงื่อนไข',m.eligible],['รอบที่ครบช่วงติดตาม',m.mature],['รอบที่แสดงคำแนะนำจริง',m.exposed],['รอบที่มีการกดลิงก์',m.clicked],
  ['ดูแลสำเร็จตามบันทึกบริการ',m.recordedCare],['ผู้ใช้รายงานว่าดูแลแล้ว',m.reportedCare],['ยังไม่ทราบผลในรอบครบช่วงติดตาม',m.unknownCare]
 ]:[];const percent=(v:string|null)=>v===null?'ข้อมูลไม่เพียงพอ':v+'%';
 return <section aria-label="ผลลัพธ์การดูแลรถ" className="admin-panel space-y-4">
 <h2 className="text-xl font-bold">ผลลัพธ์การดูแลรถ</h2>
 <p className="text-sm text-muted-foreground">สรุปรอบที่ตรวจพบในเดือนก่อนตามเวลาไทย เฉพาะข้อมูลที่ได้รับอนุญาต ไม่แสดงข้อมูลรายบุคคล</p>
 <Button className="admin-secondary" disabled={loading} onClick={()=>setReload(x=>x+1)}>โหลดรายงานใหม่</Button>
 {loading&&<p role="status">กำลังโหลดรายงาน…</p>}{error&&<p role="alert">{error}</p>}
 {data?.availability==='DISABLED'&&<p className="rounded-xl bg-accent p-3 text-sm">ยังไม่เปิดการวิเคราะห์ผลลัพธ์จากข้อมูลลูกค้า — รอการรับรองสิทธิ์และนโยบายข้อมูล</p>}
 {data?.availability==='INSUFFICIENT'&&<p className="rounded-xl bg-accent p-3 text-sm">ข้อมูลไม่เพียงพอสำหรับรายงานรวม หรือมีจำนวนผู้ใช้ในกลุ่มย่อยน้อยเกินไป</p>}
 {m&&data?.availability==='AVAILABLE'&&<><p>เดือน {data.period}</p><div className="space-y-2">{rows.map(([label,value])=><div key={label} className="flex flex-wrap justify-between gap-2 rounded-xl border border-border p-3 text-sm"><span>{label}</span><strong>{value}</strong></div>)}</div><p>สัดส่วนรอบที่แสดงคำแนะนำ: {percent(m.coveragePercent)}</p><p>สัดส่วนดูแลสำเร็จ (รวมผู้ใช้รายงาน): {percent(m.completionPercent)}</p></>}
 <p className="text-sm">การซื้อหรือใช้บริการผ่านคำแนะนำ: ยังไม่มีหลักฐาน Provider ที่รับรอง จึงไม่แสดงอัตรา Conversion</p><p className="text-xs text-muted-foreground">การกดลิงก์ไม่ใช่การซื้อ บันทึกบริการและคำยืนยันผู้ใช้ไม่ใช่การยืนยันจากผู้ให้บริการ ไม่รวมรายได้หรือ Cashback</p>
 </section>;
}
