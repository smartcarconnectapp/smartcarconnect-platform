import {useEffect,useRef,useState} from 'react';
import {ArrowLeft,ArrowRight,CircleHelp,X} from 'lucide-react';
import type {GarageWorkRequest} from './garage';

type GuideWork=GarageWorkRequest['work'];
export type GuideAction=
 |{type:'home'|'install'|'profile'|'help'|'saved'|'more'}
 |{type:'work';work:GuideWork};
type ActionButton={label:string;action:GuideAction};
type Topic={id:string;title:string;icon:string;summary:string;steps:string[];actions:ActionButton[]};

const topics:Topic[]=[
 {id:'start',title:'เริ่มต้นใช้งาน',icon:'🚀',summary:'เข้าสู่ระบบ เพิ่มรถ แล้วเริ่มบันทึกข้อมูลรถได้ทันที',steps:['เข้าสู่ระบบด้วยบัญชีที่คุณใช้ประจำ','เพิ่มรถ หรือเลือกรถที่บันทึกไว้แล้ว','เลือกหัวข้อที่ต้องการบันทึก ข้อมูลที่ยังไม่ทราบข้ามไว้ก่อนได้'],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}}]},
 {id:'install',title:'สร้างไอคอนที่หน้าจอ',icon:'📱',summary:'เปิด SmartCarConnect จากไอคอนบนหน้าจอได้สะดวกขึ้น',steps:['ถ้าเปิดจาก LINE ให้เปิดต่อในเบราว์เซอร์ภายนอกก่อน','iPhone ใช้เมนูแชร์ แล้วเลือกเพิ่มไปยังหน้าจอโฮม','Android ใช้เมนูเบราว์เซอร์เพิ่มเว็บแอปหรือติดตั้ง เมื่อมีตัวเลือก'],actions:[{label:'เปิดคำแนะนำสร้างไอคอน',action:{type:'install'}}]},
 {id:'vehicles',title:'จัดการรถ',icon:'🚘',summary:'เลือกรถเพื่อดูข้อมูลและประวัติ หากต้องการจัดการรถหลายคันใช้เมนูเพิ่มเติม',steps:['เลือกรถที่ต้องการดูหรือบันทึก','เปิด “เพิ่มเติม” เพื่อดูประวัติการครอบครอง ส่งต่อรถ หรือรถที่เก็บเข้าคลัง','ครอบครัวและรถบริษัทแสดงตามสิทธิ์ที่คุณได้รับ'],actions:[{label:'เปิดเมนูจัดการรถ',action:{type:'more'}}]},
 {id:'fuel',title:'เติมน้ำมันและชาร์จไฟ',icon:'⛽',summary:'บันทึกยอดจริงเพื่อดูประวัติและค่าใช้จ่ายของรถ',steps:['เลือกรถที่ต้องการบันทึก','เลือก “เติมน้ำมัน / ชาร์จไฟ”','กรอกข้อมูลที่ทราบ แล้วกดบันทึก'],actions:[{label:'เริ่มบันทึกน้ำมันหรือชาร์จไฟ',action:{type:'work',work:'energy'}}]},
 {id:'odometer',title:'บันทึกเลขไมล์',icon:'🔢',summary:'ใช้เลขจากหน้าปัดรถ เพื่อให้ประวัติระยะทางถูกต้อง',steps:['เลือกรถ','เลือก “เลขไมล์”','กรอกเลขที่เห็นบนหน้าปัด หากยังไม่ทราบให้กลับมาบันทึกภายหลัง'],actions:[{label:'เริ่มบันทึกเลขไมล์',action:{type:'work',work:'odometer'}}]},
 {id:'maintenance',title:'ซ่อมบำรุงและแผนดูแล',icon:'🔧',summary:'แยกงานที่ทำแล้วออกจากงานที่วางแผนไว้',steps:['“ซ่อมบำรุง” ใช้บันทึกงานที่ทำจริง','“แผนดูแลรถ” ใช้กำหนดงานหรือระยะครั้งถัดไป','เลือกข้อมูลที่ทราบได้ ไม่ต้องเดารายละเอียด'],actions:[{label:'บันทึกงานซ่อมบำรุง',action:{type:'work',work:'service'}},{label:'เปิดแผนดูแลรถ',action:{type:'work',work:'plan'}}]},
 {id:'expenses',title:'บันทึกค่าใช้จ่าย',icon:'💰',summary:'เก็บค่าใช้จ่ายไว้ดูย้อนหลังตามรถที่เลือก',steps:['เลือกรถ','เลือก “ค่าใช้จ่าย”','เลือกหมวด กรอกยอดจริง แล้วบันทึก'],actions:[{label:'เริ่มบันทึกค่าใช้จ่าย',action:{type:'work',work:'expense'}}]},
 {id:'cover',title:'ภาษี พ.ร.บ. และประกันภัย',icon:'📅',summary:'บันทึกข้อมูลและวันที่จากเอกสารของรถ',steps:['เลือกรถ','เลือก “ภาษีและ พ.ร.บ.” หรือ “ประกันภัย”','ตรวจสอบวันที่กับเอกสารจริงก่อนบันทึก'],actions:[{label:'บันทึกภาษีหรือ พ.ร.บ.',action:{type:'work',work:'tax'}},{label:'บันทึกประกันภัย',action:{type:'work',work:'insurance'}}]},
 {id:'products',title:'บันทึกสินค้าเพื่อซื้อซ้ำ',icon:'🛒',summary:'เก็บลิงก์สินค้าไว้กลับมาดูหรือซื้อซ้ำได้',steps:['เปิด “สินค้าที่บันทึก” แล้วเพิ่มลิงก์สินค้า','ตรวจชื่อ ราคา และรายละเอียดกับร้านค้าก่อนซื้อ','เมื่อซื้อผ่าน Affiliate Link ที่ระบบแสดง SmartCarConnect อาจได้รับค่าคอมมิชชัน การบันทึกสินค้าไม่ใช่การสั่งซื้อ และไม่จำเป็นต้องซื้อ'],actions:[{label:'เปิดสินค้าที่บันทึก',action:{type:'saved'}}]},
 {id:'account',title:'บัญชีและความปลอดภัย',icon:'🔐',summary:'ดูบัญชีที่เชื่อมและการตั้งค่าของคุณได้ในโปรไฟล์',steps:['เปิด “โปรไฟล์ของฉัน”','ตรวจช่องทางที่เชื่อม หรือเลือกการจัดการบัญชีที่ต้องการ','อย่าส่งรหัสผ่านหรือรหัสยืนยันให้ผู้อื่น'],actions:[{label:'เปิดโปรไฟล์',action:{type:'profile'}}]},
 {id:'help',title:'ขอความช่วยเหลือ',icon:'💬',summary:'ส่งคำขอจากแบบฟอร์มสมาชิกในโปรไฟล์',steps:['เปิดโปรไฟล์แล้วเลื่อนลงไปที่ “ขอความช่วยเหลือ”','เลือกหัวข้อและอธิบายปัญหาสั้น ๆ','ไม่ใส่รหัสผ่าน ทะเบียนรถ เบอร์โทร หรือข้อมูลลับ'],actions:[{label:'เปิดโปรไฟล์เพื่อขอความช่วยเหลือ',action:{type:'help'}}]}
];

export function QuickGuide({open,hasGarageAccess,onClose,onAction}:{open:boolean;hasGarageAccess:boolean;onClose:()=>void;onAction:(action:GuideAction)=>boolean|void}){
 const [topicId,setTopicId]=useState<string|null>(null),[notice,setNotice]=useState('');
 const dialogRef=useRef<HTMLDialogElement|null>(null),closeRef=useRef<HTMLButtonElement|null>(null);
 const topic=topics.find(x=>x.id===topicId)??null;
 useEffect(()=>{
  if(!open)return;
  const previous=document.activeElement as HTMLElement|null,oldOverflow=document.body.style.overflow;
  if(!dialogRef.current?.open)dialogRef.current?.showModal();
  document.body.style.overflow='hidden';closeRef.current?.focus();
  return()=>{if(dialogRef.current?.open)dialogRef.current.close();document.body.style.overflow=oldOverflow;previous?.focus();};
 },[open]);
 function activate(action:GuideAction){
  const next=!hasGarageAccess&&['work','more','saved'].includes(action.type)?{type:'home'} as GuideAction:action;
  const result=onAction(next);
  if(result===false){setNotice('กรุณาบันทึก ตรวจสอบ หรือยกเลิกรายการเดิมก่อนออกจากหน้านี้');return;}
  setNotice('');onClose();
 }
 if(!open)return null;
 return <dialog ref={dialogRef} aria-modal="true" aria-labelledby="quick-guide-title" onCancel={e=>{e.preventDefault();onClose();}} className="fixed inset-0 m-auto flex max-h-[92dvh] w-[calc(100%-1rem)] max-w-xl flex-col overflow-hidden rounded-3xl border border-border bg-background p-0 shadow-xl backdrop:bg-black/50">
   <header className="flex items-start justify-between gap-3 border-b border-border bg-surface p-4">
    <div><p className="flex items-center gap-2 text-xs font-semibold text-action-ink"><CircleHelp size={16}/>คู่มือฉบับย่อ</p><h2 id="quick-guide-title" className="mt-1 text-xl font-bold">{topic?.title??'วิธีใช้งาน SmartCarConnect'}</h2></div>
    <button ref={closeRef} type="button" aria-label="ปิดวิธีใช้งาน" onClick={onClose} className="grid size-11 shrink-0 place-items-center rounded-full bg-accent text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2"><X size={20}/></button>
   </header>
   {!topic?<div className="min-h-0 flex-1 space-y-2 overflow-y-auto p-3 sm:p-4">
    <p className="px-1 pb-1 text-sm text-muted-foreground">เลือกหัวข้อที่ต้องการ อ่านสั้น ๆ แล้วไปยังหน้าที่เกี่ยวข้องได้เลย</p>
    {topics.map(item=><button key={item.id} type="button" onClick={()=>{setTopicId(item.id);setNotice('');}} className="flex min-h-14 w-full items-center gap-3 rounded-xl border border-border bg-surface px-3 py-2 text-left focus-visible:outline-2 focus-visible:outline-offset-2">
     <span aria-hidden="true" className="text-xl">{item.icon}</span><span className="min-w-0 flex-1"><span className="block font-semibold">{item.title}</span><span className="block text-xs text-muted-foreground">{item.summary}</span></span><ArrowRight size={18} className="shrink-0 text-action-ink"/>
    </button>)}
   </div>:<div className="min-h-0 flex-1 space-y-4 overflow-y-auto p-4">
    <button type="button" onClick={()=>{setTopicId(null);setNotice('');}} className="inline-flex min-h-11 items-center gap-1 text-sm font-medium text-action-ink underline"><ArrowLeft size={17}/>ทุกหัวข้อ</button>
    <p className="text-sm leading-relaxed text-muted-foreground">{topic.summary}</p>
    <ol className="list-decimal space-y-2 pl-5 text-sm leading-relaxed">{topic.steps.map((step,i)=><li key={i}>{step}</li>)}</ol>
    <div className="flex flex-wrap gap-2 border-t border-border pt-3">
     {topic.actions.map((item,i)=>{
      const needsVehicle=!hasGarageAccess&&['work','more','saved'].includes(item.action.type);
      const label=needsVehicle?'เข้าสู่ระบบและเลือกรถ':item.label;
      return <button key={i} type="button" onClick={()=>activate(item.action)} className="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-primary px-4 py-2 text-sm font-semibold text-primary-foreground focus-visible:outline-2 focus-visible:outline-offset-2">{label}<ArrowRight size={17}/></button>;
     })}
    </div>
    {notice&&<p role="status" className="rounded-xl border border-border bg-accent p-3 text-sm">{notice}</p>}
    <p className="border-t border-border pt-3 text-xs text-muted-foreground">คู่มือนี้เป็นทางเลือก คุณปิดได้ทุกเมื่อ</p>
   </div>}
 </dialog>;
}
