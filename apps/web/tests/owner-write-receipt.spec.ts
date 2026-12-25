import {test,expect,type Page} from '@playwright/test';
test.use({serviceWorkers:'block'});
const owner='00000000-0000-4000-8000-000000000001';
const vehicle={id:'30000000-0000-4000-8000-000000000056',periodId:'40000000-0000-4000-8000-000000000056',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
async function fixture(page:Page){
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:owner,providers:['facebook']}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 const garage={status:'ready',garageId:'50000000-0000-4000-8000-000000000056',selectedVehicleId:vehicle.id,vehicles:[vehicle],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],shared:[],outgoing:[]}}));
 await page.route('**/api/evidence/capture',r=>r.fulfill({json:{status:'ready',items:[]}}));
 await page.addInitScript(({owner})=>{const exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:owner,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:owner,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{owner});
}
async function openUsage(page:Page){
 await page.getByRole('button',{name:'เลือกรถ Toyota Fortuner',exact:true}).click();
 await page.getByRole('button',{name:'เติมน้ำมัน / ชาร์จไฟ',exact:true}).click();
 return page.getByRole('region',{name:'บันทึกการใช้งานรถ'});
}
const inspect=async(page:Page)=>page.evaluate(()=>Object.entries(localStorage).filter(([k])=>k.startsWith('scc:owner-write-receipt:v1:')));
test('lost successful response then browser reload confirms exact persisted receipt without a second write',async({page})=>{
 await fixture(page);let writes=0;const entries:any[]=[];
 await page.route('**/api/usage/*',async r=>{const req=r.request().postDataJSON();
  if(req.details.action==='fuel'){writes++;entries.push({id:req.details.requestId,kind:'FUEL',occurredAt:req.details.occurredAt,amount:Number(req.details.amount),quantity:null,fuelType:null,station:null});await r.fulfill({status:503,json:{error:'usage_unavailable'}});return;}
  await r.fulfill({json:{status:'ready',vehicleId:vehicle.id,periodId:vehicle.periodId,latestActual:null,latestEstimate:null,odometer:[],estimates:[],energy:entries,metrics:null,historyLimit:100}});
 });
 await page.goto('/');let panel=await openUsage(page);
 await panel.getByLabel('ยอดเงิน (บาท)').fill('561');
 await panel.getByRole('button',{name:'บันทึก',exact:true}).click();await expect(panel.getByRole('alert')).toBeVisible();expect(writes).toBe(1);
 const marker=await inspect(page);expect(marker).toHaveLength(1);expect(marker[0][0]).toMatch(/^scc:owner-write-receipt:v1:[a-f0-9]{64}$/);expect(marker[0][1]).toBe(entries[0].id);
 page.on('dialog',d=>d.accept());await page.reload();panel=page.getByRole('region',{name:'บันทึกการใช้งานรถ'});
 await expect(panel.getByText('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ')).toBeVisible();
 await expect(panel.getByLabel('ยอดเงิน (บาท)')).toHaveCount(0);expect(writes).toBe(1);expect(await inspect(page)).toEqual([]);
});
test('unconfirmed after reload uses the same request id without storing amounts',async({page})=>{
 await fixture(page);let writes:string[]=[];const entries:any[]=[];
 await page.route('**/api/usage/*',async r=>{const req=r.request().postDataJSON();
  if(req.details.action==='fuel'){writes.push(req.details.requestId);if(writes.length===1){await r.fulfill({status:503,json:{error:'usage_unavailable'}});return;}entries.push({id:req.details.requestId,kind:'FUEL',occurredAt:req.details.occurredAt,amount:Number(req.details.amount),quantity:null,fuelType:null,station:null});}
  await r.fulfill({json:{status:'ready',vehicleId:vehicle.id,periodId:vehicle.periodId,latestActual:null,latestEstimate:null,odometer:[],estimates:[],energy:entries,metrics:null,historyLimit:100}});
 });
 await page.goto('/');let panel=await openUsage(page);await panel.getByLabel('ยอดเงิน (บาท)').fill('561');await panel.getByRole('button',{name:'บันทึก',exact:true}).click();await expect(panel.getByRole('alert')).toBeVisible();expect(writes).toHaveLength(1);
 page.on('dialog',d=>d.accept());await page.reload();panel=page.getByRole('region',{name:'บันทึกการใช้งานรถ'});await expect(panel.getByText(/รายการก่อนหน้ายังไม่ยืนยันผล/)).toBeVisible();
 await expect(panel.getByLabel('ยอดเงิน (บาท)')).toHaveValue('');await panel.getByLabel('ยอดเงิน (บาท)').fill('561');await panel.getByRole('button',{name:'บันทึก',exact:true}).click();
 await expect(panel.getByText('บันทึกการใช้งานสำเร็จ')).toBeVisible();expect(writes).toEqual([writes[0],writes[0]]);expect(await inspect(page)).toEqual([]);
});

test('expense receipt confirms in matching vehicle history after reload, no second charge',async({page})=>{
 await fixture(page);let writes=0;const entries:any[]=[];
 await page.route('**/api/expenses/*',async r=>{const req=r.request().postDataJSON();
  if(req.details.action==='record'){writes++;entries.push({id:req.details.requestId,vehicleId:vehicle.id,vehicleName:'Toyota Fortuner',occurredAt:req.details.occurredAt,amount:req.details.amount,currency:'THB',kind:'GENERAL',category:req.details.category,categoryName:'อื่น ๆ',note:null});await r.fulfill({status:503,json:{error:'expenses_unavailable'}});return;}
  await r.fulfill({json:{status:'ready',vehicleId:vehicle.id,periodId:vehicle.periodId,period:req.details.period,scope:req.details.scope,entries,totals:[],byCategory:[],byVehicle:[],categories:[{code:'OTHER',name:'อื่น ๆ'}],count:entries.length,truncated:false,cashPerKm:null}});
 });
 const open=async()=>{await page.getByRole('button',{name:'เลือกรถ Toyota Fortuner',exact:true}).click();await page.getByRole('button',{name:'ดูค่าใช้จ่ายเดือนนี้',exact:true}).click();return page.getByRole('region',{name:'บัญชีค่าใช้จ่ายรถ'});};
 await page.goto('/');let panel=await open();await panel.getByLabel('ยอดค่าใช้จ่าย (บาท)').fill('125.50');await panel.getByRole('button',{name:'บันทึกค่าใช้จ่าย',exact:true}).click();await expect(panel.getByRole('alert')).toBeVisible();expect(writes).toBe(1);
 const marker=await inspect(page);expect(marker).toHaveLength(1);expect(marker[0][1]).toBe(entries[0].id);
 page.on('dialog',d=>d.accept());await page.reload();panel=page.getByRole('region',{name:'บัญชีค่าใช้จ่ายรถ'});await expect(panel.getByText('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ')).toBeVisible();expect(writes).toBe(1);expect(await inspect(page)).toEqual([]);
});

test('service record with a lost reply reconciles the original work and payment on reload',async({page})=>{
 await fixture(page);let writes=0;const entries:any[]=[];
 await page.route('**/api/services/*',async r=>{const req=r.request().postDataJSON();
  if(req.details.action==='record'){writes++;entries.push({id:req.details.requestId,performedAt:req.details.performedAt,workType:req.details.workType,provider:null,paymentState:'RECORDED',summary:null,odometerKm:null,lines:[],payments:[],warranties:[],tasks:[]});await r.fulfill({status:503,json:{error:'services_unavailable'}});return;}
  await r.fulfill({json:{status:'ready',vehicleId:vehicle.id,periodId:vehicle.periodId,entries,eligible:[],tasks:[],historyLimit:100}});
 });
 await page.goto('/');await page.getByRole('button',{name:'เลือกรถ Toyota Fortuner',exact:true}).click();await page.getByRole('button',{name:'ซ่อมบำรุง',exact:true}).click();
 let panel=page.getByRole('region',{name:'ประวัติซ่อมบำรุง'});await panel.getByLabel('งานที่ทำ').fill('ตรวจเบรกทดสอบ');await panel.getByLabel('ยอดจ่ายใหม่ (บาท)').fill('200');
 await panel.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();await expect(panel.getByRole('alert')).toBeVisible();expect(writes).toBe(1);
 const marker=await inspect(page);expect(marker).toHaveLength(1);expect(marker[0][1]).toBe(entries[0].id);
 page.on('dialog',d=>d.accept());await page.reload();panel=page.getByRole('region',{name:'ประวัติซ่อมบำรุง'});await expect(panel.getByText('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ')).toBeVisible();expect(writes).toBe(1);expect(await inspect(page)).toEqual([]);
});
