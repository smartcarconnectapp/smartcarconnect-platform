import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_GPS_COMPANY_ROUTE_COPY_ENABLED!=='true','Requires company route copy flag');
test('company owner lazily selects another car route, reviews and copies independently',async({page})=>{
 const role='OWNER';
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));  const origin='https://dlgqnjsyseshrsetdvte.supabase.co',org='00000000-0000-4000-8000-000000000010',id='00000000-0000-4000-8000-000000000011',period='00000000-0000-4000-8000-000000000012',linked='linked-fixture';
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
 const scope={kind:'COMPANY',vehicleId:id,periodId:period,scopeId:org};
 const src='00000000-0000-4000-8000-000000000021',saved='00000000-0000-4000-8000-000000000022',checksum='a'.repeat(64);
 const shape=[[15,100],[15.01,100]],calls:any[]=[];let copy=false,activated=false;
 await page.route('**/api/vehicles/company-owner-location',r=>r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:'stopped',latest:null}}));
 await page.route('**/api/vehicles/owner-position-history-edge-page',r=>r.fulfill({json:{status:'ready',scope,roundKey:null,snapshotAt:'2026-12-25T12:00:00.000Z',rounds:[],points:[],hasMore:false,nextAfter:null}}));
 await page.route('**/api/vehicles/owner-position-history-routine-route',r=>r.fulfill({json:{status:'ready',scope,routes:copy?[{id:saved,name:'Route for backup truck',alignment:shape}]:[]}}));
 await page.route('**/api/vehicles/owner-position-history-routine-policy',r=>{
  const p=r.request().postDataJSON();if(p.details.action==='set'){expect(p.details.routeId).toBe(saved);activated=true;}
  return r.fulfill({json:{status:'ready',scope,routeId:activated?saved:null,toleranceMeters:200,notices:[]}});
 });
 await page.route('**/api/vehicles/owner-position-history-routine-company-copy',r=>{
  const p=r.request().postDataJSON();expect(p.scope).toEqual(scope);calls.push(p.details);
  if(p.details.action==='company-list')return r.fulfill({json:{status:'ready',scope,routes:[{id:src,name:'Hotel delivery',vehicleLabel:'Truck source'}],hasMore:false,nextAfter:null}});
  if(p.details.action==='company-preview')return r.fulfill({json:{status:'ready',scope,sourceRouteId:src,name:'Hotel delivery',alignment:shape,shapeChecksum:checksum}});
  expect(p.details).toEqual({action:'company-copy',sourceRouteId:src,name:'Route for backup truck',shapeChecksum:checksum});copy=true;
  return r.fulfill({json:{status:'ready',scope,savedRoute:{id:saved,name:'Route for backup truck',alignment:shape}}});
 });
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==','base64')}));
 await page.goto('/');
 await page.getByRole('button',{name:'รถบริษัท',exact:true}).click();
 await page.getByRole('button',{name:'เลือกรถบริษัท Company car'}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 await page.getByRole('button',{name:'ดูประวัติตำแหน่ง',exact:true}).click();
 await page.getByRole('button',{name:'เส้นทางประจำ / เตือนออกนอกเส้นทาง'}).click();
 expect(calls).toHaveLength(0);
 await page.getByRole('button',{name:'ใช้เส้นทางจากรถคันอื่น',exact:true}).click();
 await expect(page.getByText('Truck source',{exact:true})).toBeVisible();
 await page.getByLabel('ค้นหารถหรือชื่อเส้นทาง').fill('Truck');
 await page.getByRole('button',{name:'ค้นหา',exact:true}).click();
 await page.getByRole('button',{name:'Hotel delivery Truck source'}).click();
 await expect(page.getByLabel('ชื่อเส้นทางสำหรับรถคันนี้')).toHaveValue('Hotel delivery');
 expect(copy).toBe(false);expect(activated).toBe(false);
 await page.getByLabel('ชื่อเส้นทางสำหรับรถคันนี้').fill('Route for backup truck');
 await page.getByRole('button',{name:'บันทึกสำเนาเส้นทาง'}).click();
 await expect(page.getByText('บันทึกสำเนาแล้ว หากต้องการเฝ้าระวัง ให้บันทึกการเฝ้าระวังด้านล่าง')).toBeVisible();
 expect(copy).toBe(true);expect(activated).toBe(false);
 await expect(page.getByLabel('เส้นทางที่เฝ้าระวัง')).toHaveValue(saved);
 await page.getByRole('button',{name:'บันทึกการเฝ้าระวัง'}).click();
 await expect(page.getByText('กำหนดเส้นทางแล้ว มีผลในการแชร์รอบใหม่')).toBeVisible();
 expect(activated).toBe(true);
});