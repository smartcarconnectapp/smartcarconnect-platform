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
