import {test,expect} from '@playwright/test';
test.skip(process.env.VITE_SCC_OWNER_STATIONARY_ALERTS_ENABLED!=='true'||process.env.VITE_SCC_OWNER_VEHICLE_LOCATION_ENABLED!=='true','Requires local stationary alerts and owner location flags');
test('owner sees stationary notices without viewing a map and can change a vehicle threshold',async({page})=>{
 const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
 const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const scope={kind:'PERSONAL',vehicleId:id(4),periodId:id(5),scopeId:id(6)};
 const updates:unknown[]=[],acks:unknown[]=[];const seen=new Set<string>();let newNotice=false,failAck=false;
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'owner-fixture',providers:['google']}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const car={id:scope.vehicleId,periodId:scope.periodId,nickname:'รถทดสอบ',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
 const garage={status:'ready',garageId:scope.scopeId,selectedVehicleId:car.id,vehicles:[car],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));
 await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));
 await page.route('**/api/vehicles/owner-location',r=>r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:'stopped',latest:null}}));
 await page.route('**/api/vehicles/owner-stationary-alerts',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='inbox'){
   const rows=[...(newNotice?[{id:id(10),kind:'signal_lost',label:'รถทดสอบ',observedMinutes:20,observedAt:'2026-12-21T06:11:00.000Z'}]:[]),{id:id(8),kind:'stationary',label:'รถทดสอบ',observedMinutes:20,observedAt:'2026-12-21T06:10:00.000Z'},{id:id(9),kind:'signal_lost',label:'รถทดสอบ',observedMinutes:20,observedAt:'2026-12-21T06:09:00.000Z'}];
   return r.fulfill({json:{status:'ready',events:rows.map(e=>({...e,acknowledgedAt:seen.has(e.id)?'2026-12-21T06:15:00.000Z':null}))}});
  }
  if(p.action==='acknowledge'){acks.push(p);if(failAck)return r.fulfill({status:503,json:{status:'unavailable'}});seen.add(p.noticeId);return r.fulfill({json:{status:'ready',noticeId:p.noticeId,noticeKind:p.noticeKind,acknowledgedAt:'2026-12-21T06:15:00.000Z'}});}
  if(p.action==='set'){updates.push(p);return r.fulfill({json:{status:'ready',thresholdMinutes:p.thresholdMinutes,enabled:p.enabled}});}
  return r.fulfill({json:{status:'ready',thresholdMinutes:20,enabled:true}});
 });
 await page.route('**/api/vehicles/owner-stop-push',r=>r.fulfill({json:{status:'ready',registered:false,publicKey:'A'.repeat(87)}}));
 await page.route('**/api/vehicles/owner-stop-push',r=>r.fulfill({json:{status:'ready',registered:false,publicKey:'A'.repeat(87)}}));
 await page.goto('/');
 const nav=page.getByRole('navigation',{name:'การนำทางหลัก'});
 const history=page.getByRole('region',{name:'ประวัติแจ้งเตือน',exact:true});
 const inbox=page.getByRole('region',{name:'แจ้งเตือนตำแหน่งรถ',exact:true});
 await expect(inbox.getByRole('status')).toHaveText('รถทดสอบ: อยู่บริเวณเดิมอย่างน้อย 20 นาที');
 await expect(page.locator('[data-front-list-header]')).toBeVisible();
 await expect(page.locator('[data-home-secondary-actions]')).toHaveCount(0);
 await expect(nav.getByRole('button',{name:'แจ้งเตือน',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'ตำแหน่งรถ',exact:true})).toBeVisible();
 await expect(page.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'})).toHaveCount(0);
 failAck=true;
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByRole('alert')).toBeVisible();
 await expect(inbox.getByRole('status')).toHaveText('รถทดสอบ: อยู่บริเวณเดิมอย่างน้อย 20 นาที');
 failAck=false;
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByRole('status')).toContainText('ยังไม่ได้รับตำแหน่ง');
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByRole('status')).toHaveCount(0);
 await page.reload();
 await expect(inbox.getByRole('status')).toHaveCount(0);
 await nav.getByRole('button',{name:'แจ้งเตือน',exact:true}).click();
 await expect(history.getByText('· รับทราบแล้ว',{exact:true})).toHaveCount(2);
 await expect(nav.getByRole('button',{name:'แจ้งเตือน',exact:true})).toHaveAttribute('aria-current','page');
 newNotice=true;await page.evaluate(()=>dispatchEvent(new Event('pageshow')));
 await expect(inbox.getByRole('status')).toContainText('ยังไม่ได้รับตำแหน่ง');
 expect(acks.at(-1)).toEqual({action:'acknowledge',noticeId:id(9),noticeKind:'signal_lost'});
 if(process.env.VITE_SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true'){
  await nav.getByRole('button',{name:'จัดการ',exact:true}).click();
  await page.getByRole('button',{name:'คำเชิญและสิทธิ์ขับรถ',exact:true}).click();
  await expect(page.getByRole('heading',{name:'คำเชิญบริษัท',exact:true})).toBeVisible();
 }
 await nav.getByRole('button',{name:'หน้าหลัก',exact:true}).click();
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await expect(history).toHaveCount(0);
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 await page.getByRole('button',{name:'ตั้งค่าแจ้งเตือนจอดนาน'}).click();
 const settings=page.getByRole('region',{name:'ตั้งค่าแจ้งเตือนรถอยู่บริเวณเดิม'});
 await expect(settings.getByRole('spinbutton')).toHaveValue('20');
 await settings.getByRole('spinbutton').fill('30');
 await settings.getByRole('checkbox').uncheck();
 await settings.getByRole('button',{name:'บันทึกการตั้งค่า'}).click();
 await expect(settings.getByRole('status')).toHaveText('บันทึกแล้ว');
 expect(updates).toEqual([{...scope,action:'set',thresholdMinutes:30,enabled:false}]);
});