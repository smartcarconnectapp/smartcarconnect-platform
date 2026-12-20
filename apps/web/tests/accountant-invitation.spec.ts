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
 let approvals=false,requested=false;const drivingCalls:string[]=[];
 await page.route('**/api/vehicles/driver-invitation-links',r=>{drivingCalls.push(r.request().url());return r.fulfill({status:500});});
 await page.route('**/api/vehicles/evidence-permissions',r=>{
  const data=r.request().postDataJSON();
  if(data.action==='work-queue'){
   expect(data).toEqual({action:'work-queue'});
   return r.fulfill({json:{status:'ready',next:null,vehicles:approvals?[{
    vehicleId:id,periodId:'00000000-0000-4000-8000-000000000003',label:'Mitsubishi Triton',canReview:true,canSubmit:false,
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
 approvals=false;
 await queue.getByRole('button',{name:'อัปเดตคิว'}).click();
 await expect(queue).toHaveCount(0);

});
