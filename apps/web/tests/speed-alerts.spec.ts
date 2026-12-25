import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED!=='true'||process.env.VITE_SCC_OWNER_SPEED_PUSH_ENABLED!=='true','Requires local speed and push flags');
test('owner sees speed notice, acknowledges, opts in per vehicle and explicitly registers device push',async({page})=>{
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
 const pushed:unknown[]=[],speedWrites:unknown[]=[];let acked=false,registered=false,failRegister=true;
 await page.addInitScript(()=>{
  let subscription:any=null;
  const manager={getSubscription:async()=>subscription,subscribe:async(options:any)=>{
   subscription={endpoint:'https://fcm.googleapis.com/fcm/send/speed-browser-fixture',options,unsubscribe:async()=>{subscription=null;return true;}};return subscription;}};
  const registration={scope:location.origin+'/speed-push/',active:{state:'activated'},pushManager:manager};
  const sw=navigator.serviceWorker,original=sw.getRegistration.bind(sw),register=sw.register.bind(sw);
  Object.defineProperty(sw,'getRegistration',{value:async(path:string)=>path==='/speed-push/'?(subscription?registration:undefined):original(path)});
  Object.defineProperty(sw,'register',{value:async(path:string,options:any)=>path==='/speed-push/sw.js'?registration:register(path,options)});
  Object.defineProperty(Notification,'requestPermission',{value:async()=> 'granted'});
 });
 await page.route('**/api/vehicles/owner-stationary-alerts',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='inbox')return r.fulfill({json:{status:'ready',events:[{id:id(8),kind:'overspeed',label:'รถทดสอบ',limitKmh:100,peakKmh:121,observedSeconds:45,observedAt:'2026-12-24T12:00:00.000Z',acknowledgedAt:acked?'2026-12-24T12:01:00.000Z':null}]}});
  if(p.action==='acknowledge'){expect(p).toEqual({action:'acknowledge',noticeId:id(8),noticeKind:'overspeed'});acked=true;return r.fulfill({json:{status:'ready',noticeId:id(8),noticeKind:'overspeed',acknowledgedAt:'2026-12-24T12:01:00.000Z'}});}
  if(p.action==='speed-get')return r.fulfill({json:{status:'ready',limitKmh:100,enabled:false}});
  if(p.action==='speed-set'){speedWrites.push(p);return r.fulfill({json:{status:'ready',limitKmh:p.limitKmh,enabled:p.enabled}});}
  return r.fulfill({json:{status:'ready',thresholdMinutes:20,enabled:true}});
 });
 await page.route('**/api/vehicles/owner-speed-push',r=>{
  const p=r.request().postDataJSON();pushed.push(p);if(p.action==='register'&&failRegister)return r.fulfill({status:503,json:{status:'unavailable'}});if(p.action==='register')registered=true;if(p.action==='revoke')registered=false;
  return r.fulfill({json:{status:'ready',registered,publicKey:'A'.repeat(87)}});
 });
 await page.goto('/');
 const inbox=page.getByRole('region',{name:'แจ้งเตือนตำแหน่งรถ',exact:true});
 await expect(inbox.getByRole('status')).toContainText('121 กม./ชม. เกินกำหนด 100 กม./ชม.');
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByRole('status')).toHaveCount(0);
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 await page.getByRole('button',{name:'ตั้งค่าแจ้งเตือนความเร็ว',exact:true}).click();
 const settings=page.getByRole('region',{name:'ตั้งค่าแจ้งเตือนความเร็ว',exact:true});
 await expect(settings.getByRole('spinbutton')).toHaveValue('100');
 await expect(settings.getByRole('checkbox')).not.toBeChecked();
 await settings.getByRole('spinbutton').fill('80');await settings.getByRole('checkbox').check();
 await settings.getByRole('button',{name:'บันทึกการตั้งค่า'}).click();
 await expect(settings.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();
 expect(speedWrites).toEqual([{...scope,action:'speed-set',limitKmh:80,enabled:true}]);
 await expect(settings.getByText('ยังไม่ได้เปิดรับแจ้งเตือนบนเครื่องนี้',{exact:true})).toBeVisible();
 expect(pushed.filter((p:any)=>p.action!=='status')).toEqual([]);
 await settings.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'}).click();
 await expect(settings.getByText('ยังเปิดหรือปิดแจ้งเตือนไม่ได้ ตรวจสิทธิ์ของเครื่องแล้วลองใหม่',{exact:true})).toBeVisible();
 await expect(settings.getByText('ยังไม่ได้เปิดรับแจ้งเตือนบนเครื่องนี้',{exact:true})).toBeVisible();
 failRegister=false;
 await settings.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'}).click();
 await expect(settings.getByText('เปิดรับแจ้งเตือนความเร็วบนเครื่องนี้แล้ว',{exact:true})).toBeVisible();
 await expect(settings.getByRole('button',{name:'ปิดแจ้งเตือนความเร็วบนเครื่องนี้'})).toBeVisible();
 await settings.getByRole('button',{name:'ปิดแจ้งเตือนความเร็วบนเครื่องนี้'}).click();
 await expect(settings.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'})).toBeVisible();
 expect(pushed.filter((p:any)=>p.action!=='status')).toEqual([{action:'register',endpoint:'https://fcm.googleapis.com/fcm/send/speed-browser-fixture'},{action:'register',endpoint:'https://fcm.googleapis.com/fcm/send/speed-browser-fixture'},{action:'revoke',endpoint:'https://fcm.googleapis.com/fcm/send/speed-browser-fixture'}]);
});
