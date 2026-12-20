import {expect,test} from '@playwright/test';
test('accountant invitation does not call the driving invitation path',async({page})=>{
 test.skip(process.env.VITE_SCC_VEHICLE_EVIDENCE_PERMISSIONS_ENABLED!=='true','Accountant handoff UI disabled for this build');
 const id='00000000-0000-4000-8000-000000000002',token='50000000-0000-4000-8000-000000000134';
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:id,providers:['facebook']}}));
 await page.addInitScript(({owner})=>{
  const exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:owner,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:owner,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{owner:id});
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 let approvals=false,requested=false,canDirect=false;const drivingCalls:string[]=[];
 await page.route('**/api/vehicles/driver-invitation-links',r=>{drivingCalls.push(r.request().url());return r.fulfill({status:500});});
 await page.route('**/api/vehicles/evidence-permissions',r=>{
  const data=r.request().postDataJSON();
  if(data.action==='work-queue'){
   expect(data).toEqual({action:'work-queue'});
   return r.fulfill({json:{status:'ready',next:null,vehicles:approvals?[{
    vehicleId:id,periodId:'00000000-0000-4000-8000-000000000003',label:'Mitsubishi Triton',canReview:true,canSubmit:true,...(canDirect?{directTypes:['TAX','ODOMETER']}:{}),
    jobs:[{jobId:'00000000-0000-4000-8000-000000000004',eventType:'TIRES',state:'PENDING',
     createdAt:'2026-12-20T10:00:00Z',odometerPhotos:1,billPhotos:2}],
   }]:[]}});
  }

  expect(data).toEqual({action:data.action,token});
  expect(r.request().headers().authorization).toMatch(/^Bearer /);
  expect(['account-preview','account-request']).toContain(data.action);
  if(data.action==='account-request')requested=true;
  return r.fulfill({json:{status:'ready',state:approvals?'approved':requested?'pending':'new'}});
 });
 await page.goto('/#scc-accountant-invite='+token);
 const invite=page.getByRole('region',{name:'คำเชิญพนักงานบัญชี'});
 await expect(invite.getByRole('button',{name:'ขอสิทธิ์บัญชี'})).toBeVisible();
 expect(new URL(page.url()).hash).toBe('');
 await invite.getByRole('button',{name:'ขอสิทธิ์บัญชี'}).click();
 await expect(invite.getByText(/รอเจ้าของรถอนุมัติ/)).toBeVisible();
 approvals=true;
 await invite.getByRole('button',{name:'ตรวจสถานะ'}).click();
 await expect(invite.getByText(/ได้รับสิทธิ์บัญชีแล้ว/)).toBeVisible();
 expect(drivingCalls).toEqual([]);
 await invite.getByRole('button',{name:'ปิด',exact:true}).click();
 await expect(invite).toHaveCount(0);
 await page.reload();
 await expect(invite).toHaveCount(0);
 const queue=page.getByRole('region',{name:'คิวหลักฐานรถ'});
 await expect(queue.getByRole('heading',{name:'Mitsubishi Triton'})).toBeVisible();
 await expect(queue.getByText('เปลี่ยนยาง · รอตรวจหลักฐาน')).toBeVisible();
 await expect(queue.getByText(/รูปเลขไมล์ 1 · รูปบิล 2/)).toBeVisible();

 if(process.env.VITE_SCC_VEHICLE_EVIDENCE_PHOTOS_ENABLED==='true'){
  const body=await page.evaluate(()=>{
   const c=document.createElement('canvas');c.width=16;c.height=16;
   const ctx=c.getContext('2d')!;ctx.fillStyle='blue';ctx.fillRect(0,0,16,16);
   return c.toDataURL('image/png').split(',')[1];
  });
  let uploaded='';let viewed=false;let confirmed=false;
  await page.route('**/api/vehicles/evidence-photos',r=>{
   const data=r.request().postDataJSON();
   expect(data.vehicleId).toBe(id);
   expect(r.request().headers().authorization).toMatch(/^Bearer /);
   if(data.action==='photo-upload'){
    expect(data.kind).toBe('ODOMETER');
    expect(data.eventType).toBe('FUEL');
    expect(data.image).toMatch(/^\/9j\//);
    uploaded=data.image;return r.fulfill({json:{status:'ready'}});
   }
   if(data.action==='photo-list')return r.fulfill({json:{status:'ready',canConfirm:true,canOdometer:true,photos:[{kind:'ODOMETER',photoId:id}]}});
   if(data.action==='photo-confirm'&&data.entry.directEvent){
    expect(data.entry.photos).toEqual([]);
    expect(data.entry.directEvent).toBe('TAX');
    expect(data.entry.documentType).toBe('ROAD_TAX');
    expect(data.entry.expiresOn).toBe('2027-12-01');return r.fulfill({json:{status:'ready',recordId:id,replayed:false}});
   }
   if(data.action==='photo-confirm'){
    expect(data.entry.photos).toEqual([id]);expect(data.entry.odometerKm).toBe('145000');
    confirmed=true;return r.fulfill({json:{status:'ready',recordId:id,replayed:false}});
   }
   expect(data.action).toBe('photo-view');expect(data.photoId).toBe(id);viewed=true;
   return r.fulfill({json:{status:'ready',image:uploaded}});
  });
  await queue.getByText('ส่งรูปหลักฐาน',{exact:true}).click();
  await queue.getByLabel('เลือกรูปหลักฐาน').setInputFiles({mimeType:'image/png',name:'test.png',buffer:Buffer.from(body,'base64')});
  const sent=page.waitForResponse(r=>r.url().endsWith('/api/vehicles/evidence-photos')&&r.request().postDataJSON().action==='photo-upload');
  await queue.getByRole('button',{name:'ส่งรูป',exact:true}).click();await sent;
  await queue.getByRole('button',{name:'ดูรูปหลักฐาน'}).click();
  await queue.getByRole('button',{name:'เลขไมล์',exact:true}).click();
  await expect(queue.getByRole('img',{name:'รูปหลักฐานชั่วคราว'})).toBeVisible();expect(viewed).toBe(true);
  await queue.getByRole('button',{name:'ปิดรูปหลักฐาน'}).click();
  await expect(queue.getByRole('img',{name:'รูปหลักฐานชั่วคราว'})).toHaveCount(0);
  await queue.getByRole('button',{name:'ดูรูปหลักฐาน'}).click();
  const confirm=queue.getByRole('button',{name:'ยืนยันบันทึกและล้างรูป'});
  await expect(confirm).toBeDisabled();
  await queue.getByLabel('เลขไมล์ (กม.)').fill('145000');
  await queue.getByRole('checkbox',{name:'ตรวจข้อมูลแล้ว ล้างรูปได้หลังบันทึกสำเร็จ'}).check();
  await confirm.click();
  await expect(queue.getByText('บันทึกเข้าประวัติรถและล้างรูปชั่วคราวแล้ว')).toBeVisible();
  expect(confirmed).toBe(true);
  await expect(queue.getByRole('button',{name:'กรอกข้อมูลโดยไม่ถ่ายรูป'})).toHaveCount(0);
  canDirect=true;
  await queue.getByRole('button',{name:'อัปเดตคิว'}).click();
  await queue.getByRole('button',{name:'กรอกข้อมูลโดยไม่ถ่ายรูป'}).click();
  await queue.getByLabel('ประเภทงานที่บันทึกตรงได้').selectOption('TAX');
  await queue.getByLabel('วันที่เริ่มมีผล').fill('2026-12-01');
  await queue.getByLabel('วันหมดอายุ').fill('2027-12-01');
  await queue.getByRole('checkbox',{name:/ถ้ามีฉบับปัจจุบัน/}).check();
  await queue.getByRole('checkbox',{name:'ตรวจข้อมูลแล้ว',exact:true}).check();
  await queue.getByRole('button',{name:'ยืนยันบันทึก',exact:true}).click();
  await expect(queue.getByText('บันทึกเข้าประวัติรถแล้ว',{exact:true})).toBeVisible();
 }
 approvals=false;
 await queue.getByRole('button',{name:'อัปเดตคิว'}).click();
 await expect(queue.getByRole('heading',{name:'Mitsubishi Triton'})).toHaveCount(0);

});
