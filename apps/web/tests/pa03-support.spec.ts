import {test,expect} from '@playwright/test';
test('PA03 owner partner roster and explicitly submitted support lifecycle',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/admin/member-overview',r=>r.fulfill({json:{status:'ready',counts:{registered:8,enabled:8,newToday:2,new7d:8,new30d:8,activeVehicles:4,withPersonalVehicle:null,withCareRecord:null,withSavedProduct:null},asOf:'2026-12-13T12:00:00Z',minimumCohort:5}}));

 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 const stamp='2026-12-14T06:00:00Z';
 const row={id:'a3300000-0000-4000-8000-000000000001',category:'ACCOUNT',subject:'Synthetic support request',state:'OPEN',createdAt:stamp,updatedAt:stamp};
 let denied=false,loseClaimResponse=true;
 await page.route('**/api/admin/partner-overview',r=>r.fulfill({status:denied?403:200,json:denied?{error:'support_denied'}:{status:'ready',asOf:stamp,minimumCohort:5,partners:[{kind:'SERVICE_PROVIDER',name:'Synthetic garage',state:'ACTIVE',verification:'VERIFIED',insuranceKind:null},{kind:'FLEET_ORGANIZATION',name:'Synthetic fleet',state:'DRAFT',verification:null,insuranceKind:null}],truncated:false,membersWithOpenSupport:null}}));
 await page.route('**/api/admin/support-cases',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='receipt')return r.fulfill({json:{status:'ready',recorded:row.state==='IN_PROGRESS'}});
  if(p.action==='list')return r.fulfill({json:{status:'ready',items:[{...row,nextAction:row.state==='OPEN'?'claim':row.state==='IN_PROGRESS'?'resolve':row.state==='RESOLVED'?'close':null}],truncated:false}});
  expect(p.caseId).toBe(row.id);expect(p.expectedState).toBe(row.state);expect(typeof p.requestId).toBe('string');
  row.state=p.action==='claim'?'IN_PROGRESS':p.action==='resolve'?'RESOLVED':'CLOSED';
  if(p.action==='claim'&&loseClaimResponse){loseClaimResponse=false;return r.abort();}
  return r.fulfill({json:{status:'ready',item:row}});
 });
 await page.goto('/admin');
 await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 const menu=page.getByRole('button',{name:'เมนู',exact:true}),nav=page.getByRole('navigation',{name:'เมนูหลังบ้าน'});
 async function open(name:string){if(await menu.isVisible()&&await menu.getAttribute('aria-expanded')==='false')await menu.click();await nav.getByRole('button',{name,exact:true}).click();}
 await open('ภาพรวมพาร์ตเนอร์');
 const panel=page.getByRole('region',{name:'พาร์ตเนอร์และบริการ'});
 await expect(panel.getByText('Synthetic garage')).toBeVisible();
 await expect(panel.getByText('ไม่แสดง (กลุ่มข้อมูลขนาดเล็ก)')).toBeVisible();
 await panel.getByLabel('ประเภททะเบียน').selectOption('FLEET_ORGANIZATION');
 await expect(panel.getByText('Synthetic garage')).toHaveCount(0);
 await expect(panel.getByText('Synthetic fleet')).toBeVisible();
 await open('คำขอช่วยเหลือ');
 const support=page.getByRole('region',{name:'จัดการคำขอช่วยเหลือ'});
 await expect(support.getByText(row.subject)).toBeVisible();
 page.once('dialog',d=>d.accept());await support.getByRole('button',{name:'รับเรื่อง',exact:true}).click();
 await expect(support.getByText('ยังยืนยันผลไม่ได้ ตรวจสอบหลักฐานคำขอเดิมก่อนส่งซ้ำ')).toBeVisible();
 const stored=await page.evaluate(()=>sessionStorage.getItem('scc-support-pending-v1:workspace-fixture:owner'));
 expect(stored).not.toBeNull();expect(stored).not.toContain(row.subject);expect(JSON.parse(stored!).action).toBe('claim');
 await page.reload();await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();await open('คำขอช่วยเหลือ');
 await support.getByRole('button',{name:'ตรวจสอบคำขอเดิม'}).click();
 await expect(support.getByText('ยืนยันจากระบบแล้วว่าคำขอเดิมถูกบันทึก')).toBeVisible();
 await expect(support.getByText('บัญชีและการเข้าสู่ระบบ · กำลังดำเนินการ')).toBeVisible();
 expect(await page.evaluate(()=>sessionStorage.getItem('scc-support-pending-v1:workspace-fixture:owner'))).toBeNull();
 for(const [action,label] of [['แก้ไขแล้ว','แก้ไขแล้ว'],['ปิดเรื่อง','ปิดเรื่อง']]){
  page.once('dialog',d=>d.accept());await support.getByRole('button',{name:action,exact:true}).click();
  await expect(support.getByText(new RegExp('บัญชีและการเข้าสู่ระบบ · '+label))).toBeVisible();
 }
 await expect(support.getByRole('button',{name:'ปิดเรื่อง',exact:true})).toHaveCount(0);
 denied=true;await open('ภาพรวมพาร์ตเนอร์');await expect(panel.getByText('ไม่มีสิทธิ์ดูข้อมูลพาร์ตเนอร์')).toBeVisible();
 await expect(panel.getByText('Synthetic fleet')).toHaveCount(0);
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
});

test('PA03 member submits only with consent and reconciles committed request after reload',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/admin/member-overview',r=>r.fulfill({json:{status:'ready',counts:{registered:8,enabled:8,newToday:2,new7d:8,new30d:8,activeVehicles:4,withPersonalVehicle:null,withCareRecord:null,withSavedProduct:null},asOf:'2026-12-13T12:00:00Z',minimumCohort:5}}));

 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });


 const stamp='2026-12-14T06:00:00Z';
 let row:{id:string;category:string;subject:string;state:string;createdAt:string;updatedAt:string}|null=null;
 let creates=0;
 await page.route('**/api/support-cases',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='list')return r.fulfill({json:{status:'ready',items:row?[{...row,nextAction:row.state==='CLOSED'?null:'close'}]:[],truncated:false}});
  if(p.action==='receipt')return r.fulfill({json:{status:'ready',recorded:p.requestId===row?.id}});
  if(p.action==='create'){creates++;expect(p.consent).toBe(true);row={id:p.requestId,category:p.category,subject:p.subject,state:'OPEN',createdAt:stamp,updatedAt:stamp};return r.abort();}
  expect(p.action).toBe('close');expect(p.caseId).toBe(row?.id);if(!row)throw Error('missing fixture');row.state='CLOSED';return r.fulfill({json:{status:'ready',item:row}});
 });
 async function profile(){await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();}
 await page.goto('/');await profile();
 const panel=page.getByRole('region',{name:'ขอความช่วยเหลือ'});
 const title='Synthetic member help';
 await panel.getByLabel('สรุปปัญหาสั้นๆ').fill(title);
 await expect(panel.getByRole('button',{name:'ส่งคำขอ'})).toBeDisabled();
 await panel.getByRole('checkbox').check();await panel.getByRole('button',{name:'ส่งคำขอ'}).click();
 await expect(panel.getByText('ยังยืนยันผลไม่ได้ ตรวจสอบหลักฐานคำขอเดิมก่อนส่งซ้ำ')).toBeVisible();
 const stored=await page.evaluate(()=>sessionStorage.getItem('scc-support-pending-v1:workspace-fixture:member'));
 expect(stored).not.toBeNull();expect(stored).not.toContain(title);expect(JSON.parse(stored!).action).toBe('create');
 await page.reload();await profile();await panel.getByRole('button',{name:'ตรวจสอบคำขอเดิม'}).click();
 await expect(panel.getByText('ยืนยันจากระบบแล้วว่าคำขอเดิมถูกบันทึก')).toBeVisible();await expect(panel.getByText(title)).toBeVisible();expect(creates).toBe(1);
 page.once('dialog',d=>d.accept());await panel.getByRole('button',{name:'ยกเลิกคำขอ',exact:true}).click();
 await expect(panel.getByText('บัญชีและการเข้าสู่ระบบ · ปิดเรื่อง')).toBeVisible();
 await expect(panel.getByRole('button',{name:'รับเรื่อง',exact:true})).toHaveCount(0);
});
