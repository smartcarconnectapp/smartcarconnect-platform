import {test,expect,type Page} from '@playwright/test';
test.use({serviceWorkers:'block'});
const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
const account='fixture-owner';
const exportId='20000000-0000-4000-8000-000000000191',deleteId='20000000-0000-4000-8000-000000000192';
const summary={deviceLink:true,personalGps:true,vehicleGps:true,retainedEndpoint:true,gpsMileage:false,vehiclePolicies:true,notifications:true,providerAndDriverLinks:false,localDeviceReviewRequired:true,operatorReviewRequired:true,inventoryComplete:false,endpoint:'PRIVATE_FIXTURE_ENDPOINT'};
async function setup(page:Page){
 const prepared:any[]=[];
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:['facebook']}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 const item=(id:string)=>({id,state:'PENDING',requestedAt:'2026-12-25T00:00:00.000Z',completedAt:null});
 await page.route('**/api/identity/requests/status',r=>r.fulfill({json:{status:'ready',exports:[item(exportId)],deletions:[item(deleteId)],moreExports:false,moreDeletions:false}}));
 await page.route('**/api/identity/requests/prepare',r=>{const req=r.request().postDataJSON();prepared.push(req);return r.fulfill({json:{status:'prepared',kind:req.kind,requestId:req.requestId,completed:false,...(req.kind==='export'?{completeness:'PARTIAL',released:false}:{reviewRequired:true,executionAllowed:false}),reviewScope:summary}});});
 await page.addInitScript(()=>{const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/');await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 return prepared;
}
test('owner account scope review lists relevant phone and GPS domains without raw data or claiming delivery/deletion',async({page})=>{
 const prepared=await setup(page);const panel=page.getByRole('region',{name:'สถานะคำขอข้อมูลบัญชี'});await expect(panel).toBeVisible();
 await panel.getByRole('button',{name:'ตรวจสอบขอบเขตคำขอ'}).first().click();
 await expect(panel.getByText(/หมวดเพิ่มเติมที่ตรวจพบและต้องทบทวน.*อุปกรณ์ที่เชื่อมโยง.*พิกัดล่าสุดที่เก็บไว้สำหรับระยะทางสะสม/)).toBeVisible();
 await expect(panel.getByText(/ข้อมูลที่เก็บบนโทรศัพท์ต้องตรวจสอบแยกต่างหาก/)).toBeVisible();
 await expect(panel.getByText('บัญชีและอุปกรณ์ของคุณ:',{exact:true})).toBeVisible();
 await expect(panel.getByText('ข้อมูลรถที่ต้องตรวจผู้ถือสิทธิ์:',{exact:true})).toBeVisible();
 await expect(panel.getByText(/แยกข้อมูลส่วนตัวของผู้อื่น/)).toBeVisible();
 await panel.getByText('ใครถือสิทธิ์ข้อมูลรถ?').click();
 await expect(panel.getByText(/การส่งคำเชิญยังไม่โอนสิทธิ์/)).toBeVisible();
 await expect(panel.getByText(/เจ้าของรถถือสิทธิ์ข้อมูลรถเพียงผู้เดียว/)).toBeVisible();
 await expect(panel.getByText(/เลขไมล์ ค่าใช้จ่าย หรือพิกัด/)).toBeVisible();
 await expect(panel.getByText(/PRIVATE_FIXTURE_ENDPOINT/)).toHaveCount(0);
 await panel.getByRole('button',{name:'ตรวจสอบขอบเขตคำขอ'}).last().click();
 await expect(panel.getByText(/ยังไม่ได้ลบบัญชีหรือประวัติรถ/)).toBeVisible();
 await expect(panel.getByText('รับคำขอแล้ว',{exact:true})).toHaveCount(2);
 expect(prepared).toEqual([{kind:'export',requestId:exportId},{kind:'delete',requestId:deleteId}]);
});

for(const scenario of ['absent','empty','invalid','completed'] as const){
 test('account scope stays partial: '+scenario,async({page})=>{
  await setup(page);
  const panel=page.getByRole('region',{name:'สถานะคำขอข้อมูลบัญชี'});
  const empty=Object.fromEntries(Object.keys(summary).map(k=>[k,false]));
  const reviewScope=scenario==='absent'?undefined:scenario==='empty'?
    {...empty,operatorReviewRequired:true,localDeviceReviewRequired:true}:
    {...summary,inventoryComplete:true};
  await page.route('**/api/identity/requests/prepare',route=>route.fulfill({json:{
   status:'prepared',kind:'export',requestId:exportId,completed:scenario==='completed',
   completeness:'PARTIAL',released:false,reviewScope
  }}));
  await panel.getByRole('button',{name:'ตรวจสอบขอบเขตคำขอ'}).first().click();
  await expect(panel.getByText(scenario==='completed'?/ยังไม่สามารถตรวจสอบข้อมูลเบื้องต้นได้/:
    scenario==='empty'?/ไม่ได้หมายความว่าไม่มีข้อมูล/:/ยังตรวจหมวดข้อมูลเพิ่มเติมได้ไม่ครบ/)).toBeVisible();
  await expect(panel.getByText(/PRIVATE_FIXTURE_ENDPOINT|อุปกรณ์ที่เชื่อมโยง/)).toHaveCount(0);
  await expect(panel.getByText('รับคำขอแล้ว',{exact:true})).toHaveCount(2);
 });
}
