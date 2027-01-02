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
 await page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'จัดการ',exact:true}).click();
 await page.getByRole('button',{name:'สิทธิ์แชร์รถเดิม',exact:true}).click();
 const family=page.getByRole('region',{name:'สิทธิ์แชร์รถเดิม'});
 await expect(family.getByRole('heading',{name:/สิทธิ์แชร์รถเดิม.*คำเชิญ 1/})).toBeVisible();
 await family.getByRole('button',{name:'ยอมรับคำเชิญ'}).click();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toHaveCount(0);
 await expect(family.getByRole('textbox',{name:'รหัสสมาชิกของฉัน'})).toHaveCount(0);
 await family.getByRole('button',{name:/รถครอบครัวทดสอบ.*ดูข้อมูลเท่านั้น/}).click();
 await expect(family.getByRole('region',{name:'บันทึกประจำวัน'}).getByRole('button')).toHaveCount(2);
 await expect(family.getByRole('region',{name:'ดูแลและบำรุงรักษา'}).getByRole('button')).toHaveCount(2);
 await family.getByRole('button',{name:'เลขไมล์ล่าสุดและประวัติเลขไมล์',exact:true}).click();
 await expect(family.getByText('12,345 กม.',{exact:true})).toBeVisible();
 await expect(family.getByRole('button',{name:'บันทึกเลขไมล์'})).toHaveCount(0);
 await expect(family.getByRole('button',{name:/รีเซ็ตมิเตอร์/})).toHaveCount(0);
 await family.getByRole('button',{name:'กลับเมนูรถ'}).click();
 await family.getByRole('button',{name:'สถานะดูแลรถ',exact:true}).click();
 await expect(family.getByText('ถึงกำหนด · 13,000 กม.')).toBeVisible();
 revoked=true;await family.getByRole('button',{name:'อัปเดตสิทธิ์'}).click();
 await expect(family.getByText('ยังไม่มีรถที่แชร์ให้คุณ')).toBeVisible();
 await expect(family.getByText('12,345 กม.',{exact:true})).toHaveCount(0);
});

test('owner sees shared cars only in family garage, keeps private car and can revoke',async({page})=>{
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


 const car=(id:string,model:string)=>({id,periodId:id+'-period',status:'ACTIVE',nickname:null,make:'Toyota',model,variant:null,engine:null,vehicleType:'CAR',modelYear:null});
 const a=car('20000000-0000-4000-8000-000000000134','Fortuner'),b=car('20000000-0000-4000-8000-000000000135','Yaris');
 const share={inviteId:'30000000-0000-4000-8000-000000000134',vehicleId:a.id,title:'Toyota Fortuner',role:'EDITOR',recipientCode:'00000000-0000-4000-8000-000000000004',state:'ACTIVE'};
 let revoked=false;
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[a,b],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',async r=>{if(r.request().postDataJSON().action==='revoke')revoked=true;await r.fulfill({json:{status:'ready',incoming:[],shared:[],outgoing:revoked?[]:[share]}});});
 await page.goto('/');
 const family=page.getByRole('region',{name:'สิทธิ์แชร์รถเดิม'}),fortuner=page.getByRole('button',{name:'เลือกรถ Toyota Fortuner',exact:true}),yaris=page.getByRole('button',{name:'เลือกรถ Toyota Yaris',exact:true});
 await expect(fortuner).toBeVisible();
 await expect(fortuner).toHaveCount(1);await expect(yaris).toHaveCount(1);
 await page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'จัดการ',exact:true}).click();
 await page.getByRole('button',{name:'สิทธิ์แชร์รถเดิม',exact:true}).click();
 await expect(family.getByRole('button',{name:'ส่งคำเชิญ'})).toHaveCount(0);
 await family.getByRole('button',{name:'จัดการสมาชิก'}).click();
 await expect(family.getByText('Toyota Fortuner',{exact:true})).toBeVisible();
 await expect(family.getByText('Toyota Yaris',{exact:true})).toHaveCount(0);
 await expect(family.getByRole('button',{name:'คัดลอก',exact:true})).toBeVisible();
 page.once('dialog',d=>d.accept());await family.getByRole('button',{name:'ยกเลิกสิทธิ์'}).click();
 await expect(family.getByText('Toyota Fortuner',{exact:true})).toHaveCount(0);
 expect(revoked).toBe(true);
 await page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'หน้าหลัก',exact:true}).click();
 await expect(fortuner).toBeVisible();await expect(yaris).toBeVisible();
});
