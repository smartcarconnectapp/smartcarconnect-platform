import {test,expect} from '@playwright/test';
for(const role of ['OWNER','FLEET_MANAGER','FINANCE','DRIVER'] as const){
 test('company vehicle profile '+role+' uses only canonical owner edit',async({page})=>{
  const origin='https://dlgqnjsyseshrsetdvte.supabase.co',org='org-fixture',id='car-fixture',period='period-fixture',linked='linked-fixture';
  let profile={id,periodId:period,version:'v1',nickname:'Company car',make:'Toyota',model:'Fortuner',modelYear:2008};
  let reads=0,writes=0;const catalog={makes:[],models:[],variants:[]};
  await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
  await page.route(origin+'/**',r=>r.abort());
  await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'profile-fixture',providers:['google']}}));
  await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
  await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[],privateAvailable:false,catalog}}));
  await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
  await page.route("**/api/partners/links",r=>r.fulfill({json:{status:"ready",links:[],people:[]}}));
  await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
  let summaryRequests=0;
  await page.route('**/api/usage/list',r=>{const body=r.request().postDataJSON();summaryRequests++;expect(body.vehicleId).toBe(id);expect(body.details.action).toBe('list');return r.fulfill({json:{status:'ready',vehicleId:id,periodId:period,latestActual:{valueKm:12345}}});});
  await page.route('**/api/maintenance/list',r=>{const body=r.request().postDataJSON();expect(body.vehicleId).toBe(id);expect(body.details.action).toBe('list');return r.fulfill({json:{status:'ready',vehicleId:id,periodId:period,asOf:'2026-12-24',items:[],documents:[]}});});
  await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
  await page.route('**/api/fleet/workspace',r=>{
   const body=r.request().postDataJSON();
   if(body.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:[{id:org,name:'Company fixture',state:'ACTIVE',role}],eligibleGarages:[]}});
   if(body.action==='vehicles')return r.fulfill({json:{status:'ready',role,vehicles:[{...profile},{id:linked,periodId:'linked-period',nickname:'Personal shared',fleetUseId:'use-fixture',vehicleOwner:false}]}});
   if(body.action==='listVehicleUses')return r.fulfill({json:{status:'ready',eligibleVehicles:[],linkedVehicles:[]}});
   if(body.action==='companyVehicleDetails'){reads++;expect(body).toEqual({action:'companyVehicleDetails',organizationId:org,vehicleId:id,periodId:period});return r.fulfill({json:{status:'ready',vehicle:profile,catalog}});}
   if(body.action==='editCompanyVehicleDetails'){writes++;expect(body.organizationId).toBe(org);expect(body.vehicleId).toBe(id);expect(body.periodId).toBe(period);expect(body.version).toBe('v1');profile={...profile,version:'v2',nickname:body.details.nickname};return r.fulfill({json:{status:'ready',vehicle:profile,catalog}});}
   return r.fulfill({json:{status:'ready',items:[]}});
  });
  await page.addInitScript(()=>{const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));});
  await page.goto('/');
  await page.getByRole('button',{name:role==='DRIVER'?'รถที่ได้รับมอบหมาย':'รถบริษัท',exact:true}).click();
  const home=page.getByRole('region',{name:'รถบริษัท',exact:true});
  await expect(home.getByRole('button',{name:'ตรวจสอบบริษัทและคำเชิญ',exact:true})).toHaveCount(0);
  await expect(home.getByRole('button',{name:'โหลดข้อมูลบริษัทล่าสุด',exact:true})).toHaveCount(0);
  await expect(home.getByText('รหัสบัญชีสำหรับรับคำเชิญ',{exact:true})).toHaveCount(0);
  const card=page.locator('#scc-fleet-car-'+id);
  await expect(card.getByRole('button',{name:'เลือกรถบริษัท Company car'})).toBeVisible();
  await expect(card).toHaveClass(/rounded-2xl/);
  if(role==='OWNER'){
   await expect(card.getByTestId('vehicle-summary-เลขไมล์')).toContainText('12,345 กม.');
   await expect(page.locator('[data-front-title-row]').getByRole('button',{name:'เพิ่มรถ',exact:true})).toBeVisible();
   await page.locator('[data-front-title-row]').getByRole('button',{name:'เพิ่มรถ',exact:true}).click();
   await expect(page.getByRole('heading',{name:'เพิ่มรถบริษัท',exact:true})).toBeVisible();
   await page.getByRole('button',{name:'ยกเลิก',exact:true}).click();
  }else{await expect(card.getByTestId('vehicle-summary-เลขไมล์')).toHaveCount(0);expect(summaryRequests).toBe(0);}
  await page.getByRole('button',{name:'เลือกรถบริษัท Company car'}).click();
  await expect(page.getByRole('heading',{name:'Company car',exact:true})).toBeVisible();
  await expect(page.getByRole('navigation',{name:'เมนูงานรถ'})).toBeVisible();
  const connect=page.getByRole("button",{name:"เชื่อมโยงรถ",exact:true});if(role==="OWNER"){await expect(connect).toBeVisible();await connect.click();await expect(page.getByRole("button",{name:"เชิญสถานบริการผ่าน LINE"})).toBeVisible();await page.getByRole("button",{name:"กลับเมนูรถ",exact:true}).click();await expect(connect).toBeVisible();}else await expect(connect).toHaveCount(0);
  if(role==='FLEET_MANAGER'){
   let recorded=0;
   await page.route('**/api/services/record',r=>{const b=r.request().postDataJSON();expect(b.vehicleId).toBe(id);expect(b.details.odometerKm).toBe('120000');expect(b.details.tasks).toEqual(['TRANSMISSION_FLUID']);expect(b.details.nextIntervalsKm).toEqual({TRANSMISSION_FLUID:'40000'});expect(b.details.payments).toEqual([]);recorded++;return r.fulfill({json:{status:'ready',vehicleId:id,periodId:period}});});
   await page.getByRole('button',{name:'บันทึกการใช้งานรถ',exact:true}).click();
   await page.getByLabel('ประเภทข้อมูล').selectOption('service');
   await page.getByLabel('กำหนดรอบบำรุงรักษา (ไม่บังคับ)').selectOption('TRANSMISSION_FLUID');
   await page.getByLabel('เลขไมล์ (ไม่บังคับ)').fill('120000');
   await page.getByLabel('ระยะถึงรอบถัดไป (กม.)').fill('40000');
   await expect(page.getByText('ครบกำหนดที่ 160,000 กม.')).toBeVisible();
   await page.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();
   await expect(page.getByText('บันทึกข้อมูลรถบริษัทสำเร็จ')).toBeVisible();expect(recorded).toBe(1);
   await page.getByRole('button',{name:'กลับรายการรถบริษัท',exact:true}).click();
  }
  const details=page.getByRole('button',{name:'ข้อมูลรถ',exact:true});
  const infoGroup=page.getByText('ข้อมูลและการจัดการรถ',{exact:true});
  if(await infoGroup.count())await infoGroup.click();
  if(role!=='OWNER'){await expect(details).toHaveCount(0);expect(reads).toBe(0);expect(writes).toBe(0);return;}
  await details.click();const panel=page.getByRole('region',{name:'ข้อมูลรถ',exact:true});
  await expect(panel.getByText(/Company car/)).toBeVisible();
  await panel.getByRole('button',{name:'แก้ไข',exact:true}).click();
  await panel.getByLabel('ชื่อรถ',{exact:true}).fill('Company updated');
  await page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'หน้าหลัก',exact:true}).click();
  await expect(panel.getByRole('heading',{name:'แก้ไขข้อมูลรถ'})).toBeVisible();
  await panel.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();
  await expect(panel.getByText('บันทึกข้อมูลรถแล้ว')).toBeVisible();
  await expect(panel.getByText(/Company updated/)).toBeVisible();expect(writes).toBe(1);expect(reads).toBeGreaterThanOrEqual(1);
  await page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'หน้าหลัก',exact:true}).click();
  await expect(page.getByRole('button',{name:'เลือกรถบริษัท Company updated'})).toBeVisible();
  await page.getByRole('button',{name:'เลือกรถบริษัท Personal shared'}).click();
  await expect(details).toHaveCount(0);await expect(connect).toHaveCount(0);await expect(page.getByRole('button',{name:'แก้ข้อมูลรถ'})).toHaveCount(0);expect(writes).toBe(1);
 });
}
