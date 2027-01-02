const reviewLabels:Record<string,string>={deviceLink:'อุปกรณ์ที่เชื่อมโยง',personalGps:'การแชร์พิกัดของคุณ',vehicleGps:'ประวัติตำแหน่งรถที่คุณมีสิทธิ์เป็นเจ้าของ',retainedEndpoint:'พิกัดล่าสุดที่เก็บไว้สำหรับระยะทางสะสม',gpsMileage:'ข้อมูลเลขไมล์ที่คำนวณจาก GPS',vehiclePolicies:'แผนเส้นทาง จุดจอด ความเร็ว และแจ้งเตือนซ่อมบำรุง',notifications:'การสมัครและรับทราบแจ้งเตือน',providerAndDriverLinks:'การเชื่อมโยงคนขับและสถานบริการ'};

const account=['deviceLink','personalGps','notifications'];
const vehicle=['vehicleGps','retainedEndpoint','gpsMileage','vehiclePolicies','providerAndDriverLinks'];
type Groups={account:string[];vehicle:string[]};

export function reviewGroups(value:unknown):Groups|null {
 if(!value||typeof value!=='object'||Array.isArray(value))return null;
 const scope=value as Record<string,unknown>;
 if(scope.localDeviceReviewRequired!==true||scope.operatorReviewRequired!==true||
    scope.inventoryComplete!==false||Object.keys(reviewLabels).some(key=>typeof scope[key]!=='boolean'))return null;
 const names=(keys:string[])=>keys.filter(key=>scope[key]===true).map(key=>reviewLabels[key]);
 return {account:names(account),vehicle:names(vehicle)};
}

export function AccountScopeReview({kind,groups}:{kind:'export'|'delete';groups:Groups|null}){
 const exporting=kind==='export';
 return <div role="status" className="mt-3 space-y-2 rounded-lg border border-border p-3 text-sm">
  <p className="font-semibold">{exporting?'ตรวจเบื้องต้นเท่านั้น ยังไม่มีการส่งสำเนาข้อมูล':'ยังไม่ได้ลบบัญชีหรือประวัติรถ'}</p>
  {groups&&(groups.account.length>0||groups.vehicle.length>0)?
   <p className="space-y-1">หมวดเพิ่มเติมที่ตรวจพบและต้องทบทวน
    {groups.account.length>0&&<span className="block"><strong>บัญชีและอุปกรณ์ของคุณ: </strong>{groups.account.join(' · ')}</span>}
    {groups.vehicle.length>0&&<span className="block"><strong>ข้อมูลรถที่ต้องตรวจผู้ถือสิทธิ์: </strong>{groups.vehicle.join(' · ')}</span>}
   </p>:
   <p>{groups?'ยังไม่พบหมวดเพิ่มเติมจากการตรวจเบื้องต้น ไม่ได้หมายความว่าไม่มีข้อมูล':'ยังตรวจหมวดข้อมูลเพิ่มเติมได้ไม่ครบ'}</p>}
  <details>
   <summary className="cursor-pointer font-medium">ใครถือสิทธิ์ข้อมูลรถ?</summary>
   <p>ก่อนเจ้าของรถยืนยัน ผู้กรอกคนแรกถือสิทธิ์ในข้อมูลรถที่ลงไว้ การส่งคำเชิญยังไม่โอนสิทธิ์</p>
   <p>เมื่อยืนยันแล้ว เจ้าของรถถือสิทธิ์ข้อมูลรถเพียงผู้เดียว ผู้กรอกเดิมใช้ได้เท่าที่เจ้าของอนุญาต</p>
   <p>การกรอกข้อมูลรถไม่ได้ให้สิทธิ์ดูเลขไมล์ ค่าใช้จ่าย หรือพิกัดจากบัญชีอื่นโดยอัตโนมัติ</p>
  </details>
  <p>{exporting?'ต้องตรวจผู้ถือสิทธิ์ก่อนส่งสำเนาข้อมูลรถ และแยกข้อมูลส่วนตัวของผู้อื่นออก':'ต้องตรวจผู้ถือสิทธิ์และข้อมูลที่ต้องเก็บไว้ก่อนลบ การลบบัญชีผู้รับแชร์ไม่ลบประวัติรถของเจ้าของ'}</p>
  <p>ข้อมูลที่เก็บบนโทรศัพท์ต้องตรวจสอบแยกต่างหาก</p>
 </div>;
}
