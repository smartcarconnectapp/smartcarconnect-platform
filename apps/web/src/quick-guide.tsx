import {useEffect,useRef,useState} from 'react';
import {ArrowLeft,ArrowRight,CircleHelp,X} from 'lucide-react';
import type {GarageWorkRequest} from './garage';

type GuideWork=GarageWorkRequest['work'];
export type GuideAction=
 |{type:'home'|'install'|'profile'|'help'|'saved'|'more'|'alerts'}
 |{type:'work';work:GuideWork};
type ActionButton={label:string;action:GuideAction};
type Topic={id:string;title:string;icon:string;summary:string;steps:string[];actions:ActionButton[]};

const topics:Topic[]=[
 {id:'start',title:'เริ่มต้นใช้งาน',icon:'🚀',summary:'เข้าสู่บัญชีเดิม แล้วเลือกดูแลรถส่วนตัวหรือเริ่มจัดการกิจการ',steps:['เข้าสู่ระบบด้วยบัญชีที่คุณใช้ประจำ','เพิ่มรถส่วนตัว หรือกด “+” ท้ายแถวเลือกประเภทรถเพื่อเริ่มจัดการกิจการ','เลือกหน้าหลักเพื่อดูรถที่คุณมีสิทธิ์ใช้งาน ข้อมูลที่ยังไม่ทราบข้ามไว้ก่อนได้'],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}}]},
 {id:'install',title:'สร้างไอคอนที่หน้าจอ',icon:'📱',summary:'เปิด SmartCarConnect จากไอคอนบนหน้าจอได้สะดวกขึ้น',steps:['ถ้าเปิดจาก LINE ให้เปิดต่อในเบราว์เซอร์ภายนอกก่อน','iPhone ใช้เมนูแชร์ แล้วเลือกเพิ่มไปยังหน้าจอโฮม','Android ใช้เมนูเบราว์เซอร์เพิ่มเว็บแอปหรือติดตั้ง เมื่อมีตัวเลือก'],actions:[{label:'เปิดคำแนะนำสร้างไอคอน',action:{type:'install'}}]},
 {id:'vehicles',title:'จัดการรถ',icon:'🚘',summary:'เลือกรถเพื่อดูรายละเอียดหรือบันทึกข้อมูล',steps:['ที่หน้าหลัก เลือกแท็บรถส่วนตัว รถบริษัท หรือรถลูกค้า ตามสิทธิ์ที่มี','แตะการ์ดรถเพื่อดูรายละเอียดหรือบันทึกข้อมูล เจ้าของรถเลือก “ข้อมูลรถ” แล้วกด “แก้ไข” ได้ทั้งรถส่วนตัวและรถบริษัท','เมนู “จัดการ” ใช้ดูประวัติการครอบครอง ส่งต่อรถ หรือรถที่เก็บเข้าคลัง'],actions:[{label:'เปิดเมนูจัดการ',action:{type:'more'}}]},
 {id:'navigation',title:'เมนูหลัก 4 ส่วน',icon:'🧭',summary:'รู้จักทางเข้าที่ใช้บ่อยจากแถบด้านล่าง',steps:['หน้าหลัก: ดูรถที่มีสิทธิ์และเลือกคันที่ต้องการ','แจ้งเตือน: ดูรายการเตือนและประวัติย้อนหลัง','สินค้าที่บันทึก: เก็บและกลับมาดูสินค้าที่สนใจ','จัดการ: เพิ่มบริษัทหรือสถานบริการ ดูคำเชิญ สิทธิ์ และโปรไฟล์'],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}},{label:'เปิดเมนูจัดการ',action:{type:'more'}}]},
 {id:'share',title:'แชร์ตำแหน่งขณะขับรถ',icon:'📍',summary:'เปิดและหยุดแชร์ได้จากสวิตช์บนการ์ดรถ',steps:['เปิดหน้าหลักบนโทรศัพท์และเลือกรถที่คุณมีสิทธิ์ขับ','กดสวิตช์ “แชร์” ที่การ์ดรถ ครั้งแรกบน Android ให้ติดตั้งหรือเชื่อมแอปช่วยส่งตำแหน่งหากระบบแจ้ง และอนุญาตตามที่เครื่องขอ','ยืนยันการแชร์เมื่อระบบถาม ไม่ต้องเปิดรายละเอียดรถเพื่อส่งตำแหน่ง','เมื่อเลิกใช้รถ กดสวิตช์ “แชร์” ให้ปิดและยืนยันหยุดแชร์ ตรวจว่าหยุดแล้ว'],actions:[{label:'ไปหน้าหลักเพื่อแชร์',action:{type:'home'}}]},
 {id:'location',title:'ดูตำแหน่งและประวัติการเดินทาง',icon:'🗺️',summary:'เจ้าของรถดูตำแหน่งล่าสุดและรอบแชร์ได้ตามสิทธิ์',steps:['เลือก “ตำแหน่ง” บนการ์ดรถที่คุณมีสิทธิ์ดู','เปิด “ดูประวัติตำแหน่ง” แล้วเลือกรอบแชร์ที่ต้องการ','รอบแชร์เริ่มเมื่อเปิดแชร์และสิ้นสุดเมื่อหยุดแชร์ เส้นทางและระยะทางเป็นค่าประมาณจากข้อมูลที่ได้รับ','ตรวจเวลาและความแม่นยำของพิกัด ตำแหน่งล่าสุดอาจไม่ใช่ตำแหน่งสดเมื่อหยุดแชร์หรือขาดสัญญาณ'],actions:[{label:'ไปหน้าหลักเพื่อเลือกรถ',action:{type:'home'}}]},
 {id:'alerts',title:'แจ้งเตือนและรับทราบ',icon:'🔔',summary:'ดูคำเตือนที่เกี่ยวข้องและเปิดประวัติเมื่อต้องการ',steps:['เปิด “แจ้งเตือน” ที่แถบเมนูล่าง','ดูรายละเอียดแจ้งเตือนตามสิทธิ์และการตั้งค่าของรถ','เมื่ออ่านแล้วกด “รับทราบ” หากมีปุ่ม รายการยังดูย้อนหลังได้','เมื่อเริ่มใช้งาน กดเปิดรับแจ้งเตือนบนหน้าแรกและอนุญาตจากเครื่องครั้งเดียว ระบบเปิดทุกประเภทที่รองรับ รวมเตือนซ่อมบำรุงเมื่อเหลือไม่เกิน 1,000 กม. เพียงครั้งเดียวต่อรอบ; เลือกปิดได้ที่ แจ้งเตือน → ตั้งค่าการแจ้งเตือนบนเครื่องนี้'],actions:[{label:'เปิดแจ้งเตือน',action:{type:'alerts'}}]},
 {id:'company',title:'เพิ่มและจัดการบริษัท',icon:'🏢',summary:'เจ้าของกิจการใช้บัญชีเดิมจัดการรถและพนักงานได้',steps:['กด “+” ท้ายแถวเลือกประเภทรถที่หน้าหลัก หรือเลือก “จัดการ”','เลือก “เพิ่มหรือจัดการบริษัท / หน่วยงาน” ใส่ชื่อบริษัทและกดเพิ่ม','กลับหน้าหลัก เลือกแท็บ “รถบริษัท” และบริษัทที่ต้องการ หากมีหลายบริษัท','กด “เพิ่มรถ” ที่หน้ารถบริษัท หรือเปิด “จัดการบริษัท” เพื่อเชื่อมรถ เชิญฝ่ายบัญชีหรือผู้จัดการตามสิทธิ์'],actions:[{label:'ไปเมนูจัดการบริษัท',action:{type:'more'}}]},
 {id:'mission',title:'แจ้งเตือนรถจอดนานและจุดจอดภารกิจ',icon:'📍',summary:'อนุญาตจุดทำงานประจำและเตือนเมื่อจอดนอกจุดเกินเวลา',steps:['เลือกรถที่เป็นเจ้าของ เปิด “ตำแหน่งและประวัติ” แล้วตั้งค่าแจ้งเตือนจอดนาน เช่น 20 นาที','เปิด “จุดจอดภารกิจ” กดเพิ่มจุด ตั้งชื่อ กด “ใช้พิกัดปัจจุบัน” เมื่ออยู่ที่จุดนั้น หรือเลือกพิกัดบนแผนที่/ใช้พิกัดรถล่าสุด กำหนดรัศมีและเวลาภารกิจ แล้วบันทึก','รถจอดในจุดที่อนุญาตไม่เตือนตามเวลาจอดนานทั่วไป หากต้องการเตือนเมื่อเกินเวลาภารกิจ ให้เปิดตัวเลือกของจุดนั้น','หากอนุญาต Push ครั้งแรกแล้ว จะรับแจ้งเตือนบนเครื่องนี้ตามประเภทที่เปิดไว้; เปลี่ยนได้จากเมนูแจ้งเตือน','ข้อมูลพิกัดไม่พอหรือขาดสัญญาณจะไม่ถือว่าเป็นการจอดรถ เปิดแจ้งเตือนเพื่อดูรายละเอียดและกดรับทราบ'],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}},{label:'เปิดแจ้งเตือน',action:{type:'alerts'}}]},
 {id:'routine',title:'เส้นทางประจำและแจ้งเตือนออกนอกเส้นทาง',icon:'🧭',summary:'ใช้รอบที่เดินทางจริงเป็นเส้นทางเฝ้าระวังของรถ',steps:['เลือกรถที่เป็นเจ้าของ เปิด “ตำแหน่งและประวัติ” แล้วกด “ดูประวัติตำแหน่ง” เลือกรอบที่หยุดแชร์แล้ว','เปิด “เส้นทางประจำ / เตือนออกนอกเส้นทาง” กดบันทึกรอบนี้ ตรวจแนวเส้นทางบนแผนที่ ตั้งชื่อและยืนยันบันทึก','เลือกเส้นทางที่เฝ้าระวังและระยะเบี่ยงเบนที่ยอมรับได้ แล้วบันทึกการเฝ้าระวัง หากไม่ต้องการให้เลือกไม่เฝ้าระวังเส้นทาง','ผู้ขับใช้ Android RC21 ขึ้นไป เมื่อเริ่มแชร์รอบใหม่สามารถเลือกแชร์และเฝ้าระวัง หรือแชร์ตามปกติ ไม่เพิ่มความถี่ส่งพิกัด','ระบบเตือนเมื่อออกนอกเส้นทางต่อเนื่องจากพิกัดที่น่าเชื่อถือ ไม่เตือนจากจุดเดียวหรือขาดสัญญาณ เมื่อเปิด Push บนเครื่องแล้ว ให้กดรับทราบจากเมนูแจ้งเตือน','เส้นทางที่บันทึกไว้ยังใช้ได้แม้ประวัติพิกัดเก่าถูกล้างเมื่อครบ 7 วันที่รถมีข้อมูลตำแหน่งล่าสุด ไม่ใช่ระบบนำทาง',...(import.meta.env.VITE_SCC_GPS_COMPANY_ROUTE_COPY_ENABLED==='true'?['กรณีรถบริษัท เลือก ใช้เส้นทางจากรถคันอื่น เพื่อบันทึกสำเนาจากรถในบริษัทเดียวกัน แล้วกำหนดการเฝ้าระวังแยกรายคัน']:[])],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}},{label:'เปิดแจ้งเตือน',action:{type:'alerts'}}]},
 {id:'speed',title:'แจ้งเตือนความเร็ว',icon:'🚗',summary:'เจ้าของรถตั้งความเร็วสูงสุดรายคันและรับแจ้งเตือนเมื่อเกินต่อเนื่อง',steps:['เลือกรถที่เป็นเจ้าของ เปิด “ตำแหน่งและประวัติ” แล้วเลือก “ตั้งค่าแจ้งเตือนความเร็ว”','เปิดแจ้งเตือนและตั้งความเร็วสูงสุดตามที่เหมาะกับรถของคุณ แล้วบันทึก','เปิดรับ Push ครั้งเดียวที่หน้าแรก; ตรวจหรือเลือกปิดประเภทความเร็วได้จากเมนูแจ้งเตือน','ระหว่างแชร์แบบชุด ระบบประเมินจากพิกัดและค่าความเร็ว GPS ที่มีคุณภาพ หากข้อมูลไม่พอจะไม่สร้างการแจ้งเตือน','เปิดแจ้งเตือนเพื่อดูรายละเอียดและกดรับทราบ ค่าความเร็วบนแผนที่เป็นค่าประมาณ ไม่ใช่หลักฐานวัดความเร็วตามกฎหมาย'],actions:[{label:'ไปหน้าหลัก',action:{type:'home'}},{label:'เปิดแจ้งเตือน',action:{type:'alerts'}}]},
 {id:'driver',title:'เชิญคนขับและกำหนดสิทธิ์',icon:'👥',summary:'ส่งคำเชิญให้คนขับใช้บัญชีของตนเอง',steps:['เจ้าของเลือกรถที่ต้องการเชิญ เปิดส่วนคนขับหรือ “เชิญคนขับ” ตามสิทธิ์','กำหนดสิทธิ์และส่งลิงก์คำเชิญให้คนขับ','คนขับเปิดลิงก์ เข้าบัญชีของตัวเอง และกด “ยืนยันรับคำเชิญ” ตรวจสถานะตามที่ระบบแสดง','กลับหน้าหลัก คนขับจะเห็นรถที่มีสิทธิ์ เจ้าของตรวจสอบหรือยกเลิกสิทธิ์ได้จากรถและเมนูจัดการ'],actions:[{label:'ไปหน้าหลักเพื่อเลือกรถ',action:{type:'home'}},{label:'ดูคำเชิญในเมนูจัดการ',action:{type:'more'}}]},
 {id:'provider',title:'เริ่มใช้สำหรับสถานบริการ',icon:'🛠️',summary:'สำหรับอู่ ร้านยาง สำนักงานประกัน และผู้ให้บริการรถ',steps:['กด “+” ท้ายแถวเลือกประเภทรถบนหน้าหลัก หรือเลือก “จัดการ”','เลือก “เพิ่มหรือจัดการสถานบริการ” กรอกชื่อและประเภท แล้วกด “เพิ่มสถานบริการ”','กลับหน้าหลัก เลือกแท็บ “รถลูกค้า” และสถานบริการที่ต้องการ','รายการรถและข้อมูลที่เข้าถึงได้ขึ้นอยู่กับสิทธิ์ที่เจ้าของรถอนุญาต'],actions:[{label:'ไปเมนูจัดการสถานบริการ',action:{type:'more'}}]},
 {id:'customers',title:'จัดการรถลูกค้าและกำหนดต่ออายุ',icon:'📋',summary:'เพิ่มรถลูกค้า ค้นหา ดูวันครบกำหนด และพิมพ์รายการ',steps:['เลือก “รถลูกค้า” ที่หน้าหลักของสถานบริการ แล้วกด “เพิ่มรถ” เพื่อบันทึกข้อมูลเบื้องต้น','แตะรถลูกค้า สร้างลิงก์เชิญเจ้าของรถแล้วแชร์ทาง LINE เจ้าของเข้าสู่บัญชี LINE เดิมหรือสมัครและยืนยันรถของตนเอง ลิงก์ใช้ได้ครั้งเดียวภายใน 48 ชั่วโมง','หน้าแรกแสดงรถครบกำหนดภายใน 90 วันรวมรถเกินกำหนด โหลดครั้งละ 50 คัน ค้นหารถหรือเจ้าของเพื่อค้นจากรถทั้งหมด หรือเลือก “ทั้งหมด” สีเหลืองคือใกล้ครบกำหนด สีแดงคือครบกำหนดวันนี้หรือเกินกำหนด; หน้ารายการแสดงภาษี ประกันภัย และสถานะการแจ้งเตือน; พ.ร.บ. ซ่อนไว้เมื่อวันตรงกับภาษี (รายละเอียดและรายงานยังแสดงครบ) เลือก “เพิ่มเติม” เพื่อพิมพ์รายการตามตัวกรองหรือจัดการคำเชิญจากบริษัท','แตะชื่อรถเพื่อบันทึก “ติดตามแล้ว” ภาษีและ พ.ร.บ. ที่หมดพร้อมกันติดตามร่วมกัน ประกันภัยแยก หลังติดต่อลูกค้าจริง สถานะเริ่มใหม่เมื่อวันหมดอายุเปลี่ยน; บันทึกบริการหรือต่ออายุได้เฉพาะสิทธิ์ที่ได้รับ','เมื่อเจ้าของเปิดรับแจ้งเตือนต่ออายุแล้ว กดแจ้งเตือนในคอลัมน์สถานะการแจ้งเตือน ลูกค้ากดรับทราบจากแอป ร้านตรวจสถานะและวันเวลาได้ โดยไม่ใช้ LINE OA'],actions:[{label:'ไปหน้าหลักเพื่อเปิดรถลูกค้า',action:{type:'home'}}]},
 {id:'provider-link',title:'เชื่อมรถกับสถานบริการ',icon:'🤝',summary:'ให้สถานบริการดูแลรถส่วนตัวหรือรถบริษัทตามขอบเขตที่เลือก',steps:['เจ้าของเลือกรถ แล้วกด “เชื่อมโยงรถ” ด้านบน เลือก “เชิญสถานบริการผ่าน LINE” สร้างลิงก์ส่งให้ร้านที่ไว้ใจ','สถานบริการเปิดลิงก์ เข้าบัญชีของตนเอง เลือกร้าน แล้วกดยืนยันรับสิทธิ์','เมื่อเชื่อมแล้ว ร้านเห็นข้อมูลพื้นฐานรถ ชื่อเจ้าของ และวันหมดอายุ ไม่รวมพิกัดและค่าใช้จ่าย เจ้าของกำหนดสิทธิ์บันทึกเพิ่มเติมได้','เจ้าของรถยังเป็นเจ้าของข้อมูลและยกเลิกความสัมพันธ์ได้จากส่วนที่จัดการสิทธิ์'],actions:[{label:'ไปหน้าหลักเพื่อเลือกรถ',action:{type:'home'}},{label:'เปิดเมนูจัดการ',action:{type:'more'}}]},
 {id:'fuel',title:'เติมน้ำมันและชาร์จไฟ',icon:'⛽',summary:'บันทึกยอดจริงเพื่อดูประวัติและค่าใช้จ่ายของรถ',steps:['เลือกรถที่ต้องการบันทึก','เลือก “เติมน้ำมัน / ชาร์จไฟ”','กรอกข้อมูลที่ทราบ แล้วกดบันทึก'],actions:[{label:'เริ่มบันทึกน้ำมันหรือชาร์จไฟ',action:{type:'work',work:'energy'}}]},
 {id:'odometer',title:'บันทึกเลขไมล์',icon:'🔢',summary:'ใช้เลขจากหน้าปัดรถ เพื่อให้ประวัติระยะทางถูกต้อง',steps:['เลือกรถ','เลือก “เลขไมล์”','กรอกเลขที่เห็นบนหน้าปัด หากยังไม่ทราบให้กลับมาบันทึกภายหลัง'],actions:[{label:'เริ่มบันทึกเลขไมล์',action:{type:'work',work:'odometer'}}]},
 {id:'maintenance',title:'ซ่อมบำรุงและแผนดูแล',icon:'🔧',summary:'แยกงานที่ทำแล้วออกจากงานที่วางแผนไว้',steps:['“ซ่อมบำรุง” ใช้บันทึกงานที่ทำจริง','“แผนดูแลรถ” ใช้กำหนดงานหรือระยะครั้งถัดไป','เลือกข้อมูลที่ทราบได้ ไม่ต้องเดารายละเอียด'],actions:[{label:'บันทึกงานซ่อมบำรุง',action:{type:'work',work:'service'}},{label:'เปิดแผนดูแลรถ',action:{type:'work',work:'plan'}}]},
 {id:'expenses',title:'บันทึกค่าใช้จ่าย',icon:'💰',summary:'เก็บค่าใช้จ่ายไว้ดูย้อนหลังตามรถที่เลือก',steps:['เลือกรถ','เลือก “ค่าใช้จ่าย”','เลือกหมวด กรอกยอดจริง แล้วบันทึก'],actions:[{label:'เริ่มบันทึกค่าใช้จ่าย',action:{type:'work',work:'expense'}}]},
 {id:'cover',title:'ภาษี พ.ร.บ. และประกันภัย',icon:'📅',summary:'บันทึกข้อมูลและวันที่จากเอกสารของรถ',steps:['เลือกรถ','เลือก “ภาษีและ พ.ร.บ.” หรือ “ประกันภัย”','ตรวจสอบวันที่กับเอกสารจริงก่อนบันทึก'],actions:[{label:'บันทึกภาษีหรือ พ.ร.บ.',action:{type:'work',work:'tax'}},{label:'บันทึกประกันภัย',action:{type:'work',work:'insurance'}}]},
 {id:'products',title:'บันทึกสินค้าเพื่อซื้อซ้ำ',icon:'🛒',summary:'เก็บลิงก์สินค้าไว้กลับมาดูหรือซื้อซ้ำได้',steps:['เปิด “สินค้าที่บันทึก” แล้วเพิ่มลิงก์สินค้า','ตรวจชื่อ ราคา และรายละเอียดกับร้านค้าก่อนซื้อ','เมื่อซื้อผ่าน Affiliate Link ที่ระบบแสดง SmartCarConnect อาจได้รับค่าคอมมิชชัน การบันทึกสินค้าไม่ใช่การสั่งซื้อ และไม่จำเป็นต้องซื้อ'],actions:[{label:'เปิดสินค้าที่บันทึก',action:{type:'saved'}}]},
 {id:'account',title:'บัญชีและความปลอดภัย',icon:'🔐',summary:'ดูบัญชีที่เชื่อมและการตั้งค่าของคุณได้ในโปรไฟล์',steps:['เปิด “จัดการ” แล้วเลือก “โปรไฟล์ของฉัน”','ตรวจช่องทางที่เชื่อม หรือเลือกการจัดการบัญชีที่ต้องการ','อย่าส่งรหัสผ่านหรือรหัสยืนยันให้ผู้อื่น'],actions:[{label:'เปิดโปรไฟล์',action:{type:'profile'}}]},
 {id:'help',title:'ขอความช่วยเหลือ',icon:'💬',summary:'ส่งคำขอจากแบบฟอร์มสมาชิกในโปรไฟล์',steps:['เปิด “จัดการ” แล้วเลือกโปรไฟล์และเลื่อนลงไปที่ “ขอความช่วยเหลือ”','เลือกหัวข้อและอธิบายปัญหาสั้น ๆ','ไม่ใส่รหัสผ่าน ทะเบียนรถ เบอร์โทร หรือข้อมูลลับ'],actions:[{label:'เปิดโปรไฟล์เพื่อขอความช่วยเหลือ',action:{type:'help'}}]}
];

const topicGroups=[
 {title:'เริ่มใช้งาน',ids:['start','install','navigation','vehicles']},
 {title:'สำหรับคนขับและเจ้าของรถ',ids:['share','location',...(import.meta.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true'?['speed']:[]),...(import.meta.env.VITE_SCC_OWNER_MISSION_STOPS_ENABLED==='true'?['mission']:[]),...(import.meta.env.VITE_SCC_GPS_ROUTINE_ROUTE_ENABLED==='true'?['routine']:[]),'alerts','driver']},
 {title:'สำหรับบริษัทและสถานบริการ',ids:['company','provider','customers','provider-link']},
 {title:'บันทึกและดูแลรถส่วนตัว',ids:['fuel','odometer','maintenance','expenses','cover','products']},
 {title:'บัญชีและความช่วยเหลือ',ids:['account','help']}
];

export function QuickGuide({open,hasGarageAccess,onClose,onAction}:{open:boolean;hasGarageAccess:boolean;onClose:()=>void;onAction:(action:GuideAction)=>boolean|void}){
 const [topicId,setTopicId]=useState<string|null>(null),[notice,setNotice]=useState('');
 const dialogRef=useRef<HTMLDialogElement|null>(null),closeRef=useRef<HTMLButtonElement|null>(null);
 const scrollRef=useRef<HTMLDivElement|null>(null);
 const topic=topics.find(x=>x.id===topicId)??null;
 useEffect(()=>{
  if(!open){setTopicId(null);setNotice('');return;}
  const previous=document.activeElement as HTMLElement|null,oldOverflow=document.body.style.overflow;
  if(!dialogRef.current?.open)dialogRef.current?.showModal();
  document.body.style.overflow='hidden';closeRef.current?.focus();
  return()=>{if(dialogRef.current?.open)dialogRef.current.close();document.body.style.overflow=oldOverflow;previous?.focus();};
 },[open]);
 useEffect(()=>{if(open)scrollRef.current?.scrollTo(0,0);},[open,topicId]);
 function activate(action:GuideAction){
  const next=!hasGarageAccess&&['work','more','saved','alerts'].includes(action.type)?{type:'home'} as GuideAction:action;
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
   {!topic?<div ref={scrollRef} className="min-h-0 flex-1 space-y-2 overflow-y-auto p-3 sm:p-4">
    <p className="px-1 pb-1 text-sm text-muted-foreground">เลือกหัวข้อที่ต้องการ อ่านสั้น ๆ แล้วไปยังหน้าที่เกี่ยวข้องได้เลย</p>
    {topicGroups.map(group=><section key={group.title} aria-label={group.title} className="space-y-2"><h3 className="px-1 pt-2 text-xs font-semibold text-muted-foreground">{group.title}</h3>{group.ids.map(id=>topics.find(item=>item.id===id)!).map(item=><button key={item.id} type="button" onClick={()=>{setTopicId(item.id);setNotice('');}} className="flex min-h-14 w-full items-center gap-3 rounded-xl border border-border bg-surface px-3 py-2 text-left focus-visible:outline-2 focus-visible:outline-offset-2">
     <span aria-hidden="true" className="text-xl">{item.icon}</span><span className="min-w-0 flex-1"><span className="block font-semibold">{item.title}</span><span className="block text-xs text-muted-foreground">{item.summary}</span></span><ArrowRight size={18} className="shrink-0 text-action-ink"/>
    </button>)}</section>)}
   </div>:<div ref={scrollRef} className="min-h-0 flex-1 space-y-4 overflow-y-auto p-4">
    <button type="button" onClick={()=>{setTopicId(null);setNotice('');}} className="inline-flex min-h-11 items-center gap-1 text-sm font-medium text-action-ink underline"><ArrowLeft size={17}/>ทุกหัวข้อ</button>
    <p className="text-sm leading-relaxed text-muted-foreground">{topic.summary}</p>
    <ol className="list-decimal space-y-2 pl-5 text-sm leading-relaxed">{topic.steps.map((step,i)=><li key={i}>{step}</li>)}</ol>
    <div className="flex flex-wrap gap-2 border-t border-border pt-3">
     {topic.actions.map((item,i)=>{
      const needsVehicle=!hasGarageAccess&&['work','more','saved','alerts'].includes(item.action.type);
      const label=needsVehicle?'เข้าสู่ระบบเพื่อใช้งาน':item.label;
      return <button key={i} type="button" onClick={()=>activate(item.action)} className="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-primary px-4 py-2 text-sm font-semibold text-primary-foreground focus-visible:outline-2 focus-visible:outline-offset-2">{label}<ArrowRight size={17}/></button>;
     })}
    </div>
    {notice&&<p role="status" className="rounded-xl border border-border bg-accent p-3 text-sm">{notice}</p>}
    <p className="border-t border-border pt-3 text-xs text-muted-foreground">คู่มือนี้เป็นทางเลือก คุณปิดได้ทุกเมื่อ</p>
   </div>}
 </dialog>;
}
