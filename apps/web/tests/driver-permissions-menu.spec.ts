import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_DRIVER_INVITATION_LINKS_ENABLED!=='true'||process.env.VITE_SCC_VEHICLE_EVIDENCE_PERMISSIONS_ENABLED!=='true','Requires driver and evidence rights UI flags');
for(const kind of ['PERSONAL','COMPANY'] as const)test(kind+' owner enters one driver and rights menu, approves link and edits exact driver permissions',async({page})=>{
 test.skip(kind==='COMPANY'&&(process.env.VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED!=='true'||process.env.VITE_SCC_COMPANY_DRIVER_LINKS_ENABLED!=='true'||process.env.VITE_SCC_COMPANY_EVIDENCE_ENABLED!=='true'),'Requires company links and rights flags');
 const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const account=id(10),organizationId=id(11),garageId=id(12),vehicleId=id(13),periodId=id(14),requestId=id(15),token=id(16);
 const scope={vehicleId,periodId};
 const car={id:vehicleId,periodId,status:'ACTIVE',nickname:'รถทดสอบ',make:'Toyota',model:'Fortuner'};
 let open=false,pending=false,approved=false,caps:string[]=[];
 const mutations:Record<string,unknown>[]=[];
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:false}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:['google']}}));
 await page.addInitScript(id=>{
  const exp=Math.floor(Date.now()/1000)+3600,jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },account);
 const garage={status:'ready',garageId,selectedVehicleId:vehicleId,vehicles:kind==='PERSONAL'?[car]:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.route('**/api/fleet/workspace',r=>{
  const b=r.request().postDataJSON();
  if(b.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:kind==='COMPANY'?[{id:organizationId,name:'บริษัททดสอบ',role:'OWNER',state:'ACTIVE'}]:[]}});
  if(b.action==='vehicles')return r.fulfill({json:{status:'ready',role:'OWNER',vehicles:[car]}});
  if(b.action==='company-driver-list')return r.fulfill({json:{status:'ready',items:approved?[{invitationId:requestId,organizationId,vehicleId,periodId,recipientName:'คนขับทดสอบ',accountSuffix:'00000015',state:'ACTIVE',endsAt:null}]:[]}});
  if(b.action==='company-driver-mine')return r.fulfill({json:{status:'ready',items:[]}});
  return r.fulfill({json:{status:'ready',items:[],eligibleVehicles:[],linkedVehicles:[]}});
 });
 await page.route('**/api/vehicles/driver-invitation-links',r=>{
  const b=r.request().postDataJSON();expect(b).toMatchObject(scope);
  if(b.action==='link-create'){expect(b.days).toBeNull();open=true;mutations.push(b);return r.fulfill({json:{status:'ready',token}});}
  if(b.action==='link-approve'){expect(b.requestId).toBe(requestId);approved=true;open=false;mutations.push(b);return r.fulfill({json:{status:'ready'}});}
  return r.fulfill({json:{status:'ready',open,requests:pending?[{requestId,name:approved?'คนขับทดสอบ':'????? SmartCarConnect',suffix:'00000015',state:approved?'approved':'pending',days:null}]:[]}});
 });
 await page.route('**/api/vehicles/evidence-permissions',r=>{
  const b=r.request().postDataJSON();
  if(b.action==='work-queue')return r.fulfill({json:{status:'ready',vehicles:[],next:null}});
  expect(b).toMatchObject({...scope,...(kind==='COMPANY'?{companyEvidence:true}:{})});
  if(b.action==='member-set'){expect(b.requestId).toBe(requestId);caps=b.capabilities;mutations.push(b);}
  return r.fulfill({json:{status:'ready',capabilities:caps,mode:'SELF',accountantAssigned:false}});
 });
 await page.goto('/');
 if(kind==='COMPANY'){await page.getByRole('button',{name:'รถบริษัท',exact:true}).click();await page.getByRole('button',{name:'เลือกรถบริษัท รถทดสอบ'}).click();}
 else await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await expect(page.getByRole('region',{name:'เชิญคนขับ',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'คนขับและสิทธิ์',exact:true}).click();
 const invite=page.getByRole('region',{name:'เชิญคนขับ',exact:true});
 await invite.getByLabel('ให้สิทธิ์ขับรถหลังยืนยัน').selectOption('no-expiry');
 await invite.getByRole('button',{name:'สร้างลิงก์คำเชิญ',exact:true}).click();
 await expect(invite.getByLabel('ลิงก์สำหรับแชร์')).toHaveValue(new RegExp('#scc-drive-invite='+token+'$'));
 expect(mutations[0]).toMatchObject({action:'link-create',...scope,days:null});
 await expect(page.getByLabel('รหัสบัญชีคนขับ')).toHaveCount(0);
 pending=true;await invite.getByRole('button',{name:'ตรวจคำขอล่าสุด'}).click();
 await expect(invite.getByText('บัญชี SmartCarConnect · บัญชีลงท้าย 00000015')).toBeVisible();
 await expect(invite.getByText('????? SmartCarConnect',{exact:false})).toHaveCount(0);
 page.once('dialog',d=>void d.accept());
 await invite.getByRole('button',{name:'ยืนยันคนขับ'}).click();
 const grant=kind==='COMPANY'?page.getByRole('region',{name:'คำเชิญขับรถคันนี้'}):invite;
 await expect(grant.getByText(/คนขับทดสอบ/)).toBeVisible();
 await grant.getByRole('button',{name:'สิทธิ์บันทึกและหลักฐาน'}).click();
 const checkbox=grant.getByRole('checkbox',{name:'ส่งรูปหลักฐาน',exact:true});await checkbox.check();
 await grant.getByRole('checkbox',{name:'บันทึกเลขไมล์',exact:true}).check();
 await grant.getByRole('button',{name:'บันทึก',exact:true}).click();
 await expect(grant.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();
 expect(mutations.at(-1)).toMatchObject({action:'member-set',...scope,requestId,capabilities:['CAPTURE_SUBMIT','ODOMETER_APPEND'],...(kind==='COMPANY'?{companyEvidence:true}:{})});
});
