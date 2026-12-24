import {expect,test} from '@playwright/test';

test('M53 owner sets staff capabilities and driver accepts one vehicle without accepting another',async({page})=>{
 test.skip(process.env.VITE_SCC_COMPANY_DRIVER_LINKS_ENABLED==='true','Legacy direct-account invite fixture; link mode has a separate test');
 test.skip(process.env.VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED!=='true'||process.env.VITE_SCC_COMPANY_LEDGER_PERMISSIONS_ENABLED!=='true','Requires a web build with both company flags enabled');
 const org='20000000-0000-4000-8000-000000000531',staff='40000000-0000-4000-8000-000000000531',recipient='50000000-0000-4000-8000-000000000532';
 const a={id:'30000000-0000-4000-8000-000000000531',periodId:'31000000-0000-4000-8000-000000000531',nickname:'รถทดสอบ A'};
 const b={id:'30000000-0000-4000-8000-000000000532',periodId:'31000000-0000-4000-8000-000000000532',nickname:'รถทดสอบ B'};
 const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
 let employee=false,caps:string[]=[];
 const sent:Record<string,unknown>[]=[];
 const grants:{invitationId:string;organizationId:string;organizationName:string;vehicleId:string;periodId:string;vehicleName:string;state:'ACTIVE'|'PENDING';recipientName:string;endsAt:null}[]=[];
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:employee?'driver-fixture':'owner-fixture',providers:['google']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.route('**/api/expenses/*',async r=>{
  const body=r.request().postDataJSON();
  const details=body.details;
  if(details.action==='record')sent.push(details);
  await r.fulfill({json:{status:'ready',vehicleId:body.vehicleId,periodId:a.periodId,period:details.period,scope:details.scope,entries:[],totals:[],byCategory:[],byVehicle:[],categories:[{code:'OTHER',name:'อื่น ๆ'}],count:0,truncated:false,cashPerKm:null,canAppend:true,canRead:false}});
 });
 await page.route('**/api/fleet/workspace',async r=>{
  const p=r.request().postDataJSON();const role=employee?'FINANCE':'OWNER';
  let reply:Record<string,unknown>={status:'ready'};
  let code=200;
  switch(p.action){
   case 'workspaces':reply={...reply,accountCode:recipient,eligibleGarages:[],workspaces:[{id:org,name:'บริษัททดสอบ',role,state:'ACTIVE'}]};break;
   case 'vehicles':reply={...reply,role,vehicles:[a,b]};break;
   case 'members':reply.items=[{id:staff,name:'พนักงานทดสอบ',accountCode:recipient,state:'ACTIVE',role:'FINANCE'}];break;
   case 'assignments':reply.items=[];break;
   case 'listVehicleUses':reply={...reply,eligibleVehicles:[],linkedVehicles:[]};break;
   case 'company-staff-read':reply.capabilities=caps;break;
   case 'company-staff-set':caps=p.capabilities;sent.push(p);reply.capabilities=caps;break;
   case 'company-driver-list':reply.items=grants.filter(g=>g.vehicleId===p.vehicleId);break;
   case 'company-driver-mine':reply.items=employee?grants:[];break;
   case 'company-driver-issue':{
    if(employee){code=403;break;}
    const v=[a,b].find(x=>x.id===p.vehicleId&&x.periodId===p.periodId);
    if(!v){code=400;break;}
    sent.push(p);
    grants.push({invitationId:p.invitationId,organizationId:org,organizationName:'บริษัททดสอบ',vehicleId:v.id,periodId:v.periodId,vehicleName:v.nickname,state:'PENDING',recipientName:'พนักงานทดสอบ',endsAt:null});
    break;
   }
   case 'company-driver-accept':{
    const g=grants.find(x=>x.invitationId===p.invitationId);if(!employee||!g){code=403;break;}
    sent.push(p);g.state='ACTIVE';break;
   }
   case 'company-driver-close':{const i=grants.findIndex(x=>x.invitationId===p.invitationId);if(i<0){code=403;break;}sent.push(p);grants.splice(i,1);break;}
  }
  await r.fulfill({status:code,json:reply});
 });
 const companyPhotos=process.env.VITE_SCC_COMPANY_EVIDENCE_ENABLED==='true';
 const proofJob='61000000-0000-4000-8000-000000000531',photo='62000000-0000-4000-8000-000000000531';
 const evidenceCalls:Record<string,unknown>[]=[];
 let reviewed=false;
 if(companyPhotos){
  await page.route('**/api/vehicles/evidence-permissions',r=>{
   const req=r.request().postDataJSON();
   const vehicles=req.companyEvidence&&employee?[{vehicleId:a.id,periodId:a.periodId,label:a.nickname,canReview:true,canSubmit:false,jobs:reviewed?[]:[{jobId:proofJob,eventType:'EXPENSE',state:'PENDING',createdAt:new Date().toISOString(),odometerPhotos:0,billPhotos:1}]}]:[];
   return r.fulfill({json:{status:'ready',vehicles,next:null}});
  });
  await page.route('**/api/vehicles/evidence-photos',r=>{
   const req=r.request().postDataJSON();evidenceCalls.push(req);
   if(req.companyEvidence!==true||req.vehicleId!==a.id||req.periodId!==a.periodId||req.jobId!==proofJob)return r.fulfill({status:403,json:{status:'denied'}});
   if(req.action==='photo-confirm'){reviewed=true;return r.fulfill({json:{status:'ready',recordId:proofJob,replayed:false}});}
   return r.fulfill({json:{status:'ready',photos:[{photoId:photo,kind:'BILL'}],canConfirm:true,canOdometer:false}});
  });
 }
 await page.goto('/');
 await page.getByRole('button',{name:'รถบริษัท',exact:true}).click();
 await page.getByRole('button',{name:'จัดการบริษัท',exact:true}).click();
 await page.getByRole('button',{name:'สมาชิก',exact:true}).click();
 const permissions=page.getByRole('region',{name:'สิทธิ์ทำงานของ พนักงานทดสอบ'});
 await permissions.getByRole('button',{name:'ตั้งสิทธิ์ทำงาน'}).click();
 await permissions.getByRole('checkbox',{name:'ดูหลักฐาน'}).check();
 await permissions.getByRole('checkbox',{name:'บันทึกค่าใช้จ่าย'}).check();
 await permissions.getByRole('button',{name:'บันทึกสิทธิ์ทำงาน'}).click();
 await expect(permissions.getByRole('status')).toHaveText('บันทึกสิทธิ์พนักงานแล้ว');
 expect(sent[0]).toEqual({action:'company-staff-set',organizationId:org,membershipId:staff,capabilities:['CAPTURE_REVIEW','EXPENSE_APPEND']});
 await page.getByRole('button',{name:'รถ',exact:true}).click();
 for(const [i,v] of [a,b].entries()){
  await page.getByRole('button',{name:'เลือกรถบริษัท '+v.nickname}).click();
  await page.getByRole('button',{name:'คนขับและสิทธิ์',exact:true}).click();
  const panel=page.getByRole('region',{name:'คำเชิญขับรถคันนี้',exact:true});
  await panel.getByLabel('รหัสบัญชีคนขับ').fill(recipient);
  await panel.getByRole('button',{name:'ส่งคำเชิญขับรถคันนี้'}).click();
  await expect(panel.getByText('พนักงานทดสอบ · รอตอบรับ')).toBeVisible();
  expect(sent[i+1]).toMatchObject({action:'company-driver-issue',organizationId:org,vehicleId:v.id,periodId:v.periodId,recipientCode:recipient,endsAt:null});
  await page.getByRole('button',{name:'กลับเมนูรถ',exact:true}).first().click();
  await page.getByRole('button',{name:'กลับรายการรถบริษัท',exact:true}).click();
 }
 expect(grants[0].invitationId).not.toEqual(grants[1].invitationId);
 employee=true;
 await page.reload();
 const mainNav=page.getByRole('navigation',{name:'การนำทางหลัก'});
 await mainNav.getByRole('button',{name:'จัดการ',exact:true}).click();
 await page.getByRole('button',{name:'คำเชิญและสิทธิ์ขับรถ (2)',exact:true}).click();
 const inbox=page.getByRole('region',{name:'คำเชิญและสิทธิ์ขับรถ',exact:true});
 const carA=inbox.locator('article').filter({hasText:a.nickname});
 const carB=inbox.locator('article').filter({hasText:b.nickname});
 await carA.getByRole('button',{name:'ตอบรับสิทธิ์ขับคันนี้'}).click();
 await expect(carA.getByText('ตอบรับสิทธิ์ขับรถแล้ว')).toBeVisible();
 await expect(carB.getByRole('button',{name:'ตอบรับสิทธิ์ขับคันนี้'})).toBeVisible();
 expect(sent.at(-1)).toEqual({action:'company-driver-accept',organizationId:org,invitationId:grants[0].invitationId});
 await expect(mainNav.getByRole('button',{name:'จัดการ',exact:true})).toHaveAttribute('aria-current','page');
 page.once('dialog',d=>void d.accept());
 await carA.getByRole('button',{name:'ยกเลิกสิทธิ์ขับของฉัน'}).click();
 await expect(carA).toHaveCount(0);
 await expect(carB.getByRole('button',{name:'ตอบรับสิทธิ์ขับคันนี้'})).toBeVisible();
 expect(grants.map(g=>g.vehicleId)).toEqual([b.id]);
 await mainNav.getByRole('button',{name:'หน้าหลัก',exact:true}).click();
 await expect(page.getByRole('button',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await page.getByRole('button',{name:'รถบริษัท',exact:true}).click();
 await page.getByRole('button',{name:'เลือกรถบริษัท '+a.nickname}).click();
 await page.getByRole('button',{name:'ค่าใช้จ่ายรถ',exact:true}).click();
 const costs=page.getByRole('region',{name:'บัญชีค่าใช้จ่ายรถ',exact:true});
 await expect(costs.getByText('บัญชีนี้บันทึกค่าใช้จ่ายได้ แต่ไม่มีสิทธิ์ดูประวัติ')).toBeVisible();
 await expect(costs.getByText('ยอดจ่ายจริง (กระแสเงินสด)',{exact:true})).toHaveCount(0);
 await expect(costs.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ')).toHaveCount(0);
 await costs.getByLabel('ยอดค่าใช้จ่าย (บาท)').fill('123.45');
 await costs.getByRole('button',{name:'บันทึกค่าใช้จ่าย',exact:true}).click();
 await expect(costs.getByText(/บันทึกค่าใช้จ่ายสำเร็จ/)).toBeVisible();
 expect(sent.at(-1)).toMatchObject({action:'record',scope:'vehicle',amount:'123.45'});
 if(companyPhotos){
  const proofs=page.getByRole('region',{name:'คิวหลักฐานรถบริษัท',exact:true});
  await proofs.getByRole('button',{name:'ดูรูปหลักฐาน',exact:true}).click();
  await proofs.getByLabel('ยอดเงิน (บาท)').fill('89.50');
  await proofs.getByRole('checkbox').check();
  await proofs.getByRole('button',{name:'ยืนยันบันทึกและล้างรูป',exact:true}).click();
  await expect(proofs.getByRole('status')).toHaveText('บันทึกเข้าประวัติรถและล้างรูปชั่วคราวแล้ว');
  expect(evidenceCalls.at(-1)).toMatchObject({action:'photo-confirm',companyEvidence:true,vehicleId:a.id,periodId:a.periodId,jobId:proofJob,entry:{photos:[photo],amount:'89.50'}});
 }


});
