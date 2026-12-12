import {test,expect} from '@playwright/test';
test('family recipient accepts invitation, sees scoped read-only care and loses revoked access',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 // Isolated UI fixture: no real OAuth credentials or live account writes.
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true})}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 let admissions=0;let admissionStatus=200;
 await page.route('**/api/identity/session',async r=>{admissions++;await r.fulfill({status:admissionStatus,contentType:'application/json',body:JSON.stringify({status:'active',accountId:'00000000-0000-4000-8000-000000000003',providers:['facebook']})});});
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 const vehicleId='20000000-0000-4000-8000-000000000134',inviteId='30000000-0000-4000-8000-000000000134';
 const share={inviteId,vehicleId,periodId:'period-fixture',title:'รถครอบครัวทดสอบ',role:'VIEWER'};
 let accepted=false,revoked=false;
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',async r=>{const body=r.request().postDataJSON();if(body.action==='accept'){expect(body.inviteId).toBe(inviteId);accepted=true;}
 await r.fulfill({json:{status:'ready',incoming:!accepted&&!revoked?[share]:[],shared:accepted&&!revoked?[share]:[],outgoing:[]}});});
 await page.route('**/api/usage/list',r=>{expect(r.request().postDataJSON().vehicleId).toBe(vehicleId);return r.fulfill({json:{status:'ready',vehicleId,periodId:'period-fixture',latestActual:{valueKm:12345},latestEstimate:null,odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100}});});
 await page.route('**/api/maintenance/list',r=>r.fulfill({json:{status:'ready',vehicleId,periodId:'period-fixture',items:[{code:'ENGINE_OIL',name:'น้ำมันเครื่อง',state:'DUE',dueDate:null,dueKm:13000}],documents:[{type:'ROAD_TAX',expiresOn:'2027-01-01',state:'EXPIRING'}],warranties:[],eligible:[]}}));
 await page.setViewportSize({width:390,height:844});
 await page.goto('/');
 const family=page.getByRole('region',{name:'โรงรถครอบครัว'});
 await family.getByRole('button',{name:/โรงรถครอบครัว.*คำเชิญ 1/}).click();
 await family.getByRole('button',{name:'ยอมรับคำเชิญ'}).click();
 await family.getByRole('button',{name:/รถครอบครัวทดสอบ.*ดูข้อมูลเท่านั้น/}).click();
 await family.getByRole('button',{name:'เลขไมล์',exact:true}).click();
 await expect(family.getByText('12,345 กม.',{exact:true})).toBeVisible();
 await expect(family.getByRole('button',{name:'บันทึกเลขไมล์'})).toHaveCount(0);
 await expect(family.getByRole('button',{name:/รีเซ็ตมิเตอร์/})).toHaveCount(0);
 await family.getByRole('button',{name:'สถานะดูแลรถ',exact:true}).click();
 await expect(family.getByText('ถึงกำหนด · 13,000 กม.')).toBeVisible();
 revoked=true;await family.getByRole('button',{name:'อัปเดตสิทธิ์'}).click();
 await expect(family.getByText('ยังไม่มีรถที่แชร์ให้คุณ')).toBeVisible();
 await expect(family.getByText('12,345 กม.',{exact:true})).toHaveCount(0);
});
