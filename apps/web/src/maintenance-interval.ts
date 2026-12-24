export const maintenanceKinds=[
 ['ENGINE_OIL','เปลี่ยนน้ำมันเครื่อง'],['OIL_FILTER','เปลี่ยนไส้กรองน้ำมันเครื่อง'],['AIR_FILTER','เปลี่ยนไส้กรองอากาศ'],
 ['TIRE_ROTATION','สลับยาง'],['TIRE_REPLACEMENT','เปลี่ยนยาง'],['TIMING_BELT','เปลี่ยนสายพานไทม์มิง'],
 ['FUEL_FILTER','เปลี่ยนไส้กรองน้ำมันเชื้อเพลิง'],['CABIN_FILTER','เปลี่ยนไส้กรองแอร์'],
 ['TRANSMISSION_FLUID','เปลี่ยนน้ำมันเกียร์'],['DIFFERENTIAL_FLUID','เปลี่ยนน้ำมันเฟืองท้าย'],['TRANSFER_CASE_FLUID','เปลี่ยนน้ำมันเกียร์ทรานส์เฟอร์'],
 ['COOLANT','เปลี่ยนน้ำยาหล่อเย็น'],['BRAKE_FLUID','เปลี่ยนน้ำมันเบรก'],['SPARK_PLUGS','เปลี่ยนหัวเทียน'],['DRIVE_BELT','เปลี่ยนสายพานหน้าเครื่อง'],
 ['BRAKE_SERVICE','ซ่อมบำรุงเบรก'],['BATTERY_REPLACEMENT','เปลี่ยนแบตเตอรี่']
] as const;
export const requiresInterval=(code:string)=>maintenanceKinds.some(([key])=>key===code)&&!['BRAKE_SERVICE','BATTERY_REPLACEMENT'].includes(code);
export const validInterval=(s:string)=>/^[1-9][0-9]{0,6}$/.test(s);
export const validMileage=(s:string)=>/^[0-9]{1,9}$/.test(s);
export const dueAt=(km:string,interval:string)=>validMileage(km)&&validInterval(interval)?Number(km)+Number(interval):null;

// Match only exact catalog labels or explicitly known alternate labels, never fuzzy descriptions.
const taskAliases:Record<string,string[]>={
 ENGINE_OIL:['ถ่ายน้ำมันเครื่อง','เปลี่ยนถ่ายน้ำมันเครื่อง'],
 TRANSMISSION_FLUID:['ถ่ายน้ำมันเกียร์','เปลี่ยนถ่ายน้ำมันเกียร์'],
 BRAKE_FLUID:['ถ่ายน้ำมันเบรก','ถ่ายน้ำมันเบรค','เปลี่ยนน้ำมันเบรค','เปลี่ยนถ่ายน้ำมันเบรก'],
 TIRE_REPLACEMENT:['เปลี่ยนยางรถ','เปลี่ยนยางรถยนต์']
};
const normalize=(s:string)=>s.trim().replace(/\s+/g,'').normalize('NFC');
export function matchMaintenanceTask(work:string,tasks:ReadonlyArray<{code:string;name:string}>):string|null{
 const key=normalize(work); if(!key)return null;
 const matches=tasks.filter(t=>[t.name,...(taskAliases[t.code]??[])].some(v=>normalize(v)===key));
 return matches.length===1?matches[0].code:null;
}
export function plannedIntervals(items:unknown):Record<string,string>{
 const result:Record<string,string>={};
 if(!Array.isArray(items))return result;
 for(const x of items){
  if(!x||typeof x.code!=='string'||x.code.startsWith('CUSTOM:'))continue;
  // An explicitly configured recurring plan is the starting value, not a mandatory fixed interval.
  const n=x.planMode==='INTERVAL'?x.personalKmInterval:null;
  if(typeof n==='number'&&Number.isSafeInteger(n)&&validInterval(String(n)))result[x.code]=String(n);
 }
 return result;
}
