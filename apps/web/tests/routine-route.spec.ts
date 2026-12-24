import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_GPS_ROUTINE_ROUTE_ENABLED!=='true','Requires routine route flag');
test('first-use route preview, explicit save, activate, acknowledge, disable without extra GPS requests',async({page})=>{ const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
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
 const key='a'.repeat(64),checksum='b'.repeat(64),shape=[[15,100],[15.005,100],[15.005,100.005]];
 const round={roundKey:key,startedAt:'2026-12-24T12:00:00.000Z',endedAt:'2026-12-24T12:01:00.000Z',state:'stopped',edge:true,partial:false};
 const points=shape.map(([latitude,longitude],i)=>({latitude,longitude,occurredAt:'2026-12-24T12:00:'+String(i*15).padStart(2,'0')+'.000Z',receivedAt:'2026-12-24T12:01:00.000Z',accuracyMeters:5,segmentStart:i===0}));
 let saved=false,selected:string|null=null,acknowledged=false;let writes=0;
 await page.route('**/api/vehicles/owner-position-history-edge-page',r=>{
  const p=r.request().postDataJSON();expect(p.vehicleId).toBe(scope.vehicleId);
  return r.fulfill({json:{status:'ready',scope,roundKey:p.roundKey,snapshotAt:'2026-12-24T12:01:00.000Z',rounds:p.roundKey?[]:[round],points:p.roundKey?points:[],hasMore:false,nextAfter:null}});
 });
 await page.route('**/api/vehicles/owner-position-history-routine-route',r=>{
  const p=r.request().postDataJSON();expect(p.scope).toEqual(scope);
  if(p.details.action==='list')return r.fulfill({json:{status:'ready',scope,routes:saved?[{id:id(9),name:'เส้นทางส่งของ',alignment:shape}]:[]}});
  if(p.details.action==='preview'){expect(p.details.roundKey).toBe(key);return r.fulfill({json:{status:'ready',scope,alignment:shape,pointCount:20,shapeChecksum:checksum}});}
  expect(p.details).toEqual({action:'save',name:'เส้นทางส่งของ',roundKey:key,shapeChecksum:checksum});saved=true;writes++;return r.fulfill({json:{status:'ready',scope,savedRoute:{id:id(9),name:'เส้นทางส่งของ',alignment:shape}}});
 });
 await page.route('**/api/vehicles/owner-position-history-routine-policy',r=>{
  const p=r.request().postDataJSON();expect(p.scope).toEqual(scope);
  if(p.details.action==='set'){selected=p.details.routeId;writes++;}
  return r.fulfill({json:{status:'ready',scope,routeId:selected,toleranceMeters:200,notices:[]}});
 });
 await page.route('**/api/vehicles/owner-stationary-alerts',r=>{
  const p=r.request().postDataJSON();if(p.action==='acknowledge'){expect(p.noticeKind).toBe('off_route');acknowledged=true;return r.fulfill({json:{status:'ready',noticeId:id(8),noticeKind:'off_route',acknowledgedAt:'2026-12-24T12:02:00.000Z'}});}
  return r.fulfill({json:{status:'ready',events:[{id:id(8),kind:'off_route',label:'เส้นทางส่งของ',distanceMeters:350,toleranceMeters:200,observedAt:'2026-12-24T12:01:00.000Z',acknowledgedAt:acknowledged?'2026-12-24T12:02:00.000Z':null}]}});
 });
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==','base64')}));
 let registered=false;const pushActions:string[]=[];
 await page.addInitScript(()=>{
  let subscription:any=null;
  const manager={getSubscription:async()=>subscription,subscribe:async(options:any)=>{subscription={endpoint:'https://fcm.googleapis.com/fcm/send/routine-browser-fixture',options,unsubscribe:async()=>{subscription=null;return true;}};return subscription;}};
  const registration={scope:location.origin+'/routine-push/',active:{state:'activated'},pushManager:manager};
  const sw=navigator.serviceWorker,original=sw.getRegistration.bind(sw),register=sw.register.bind(sw);
  Object.defineProperty(sw,'getRegistration',{value:async(path:string)=>path==='/routine-push/'?(subscription?registration:undefined):original(path)});
  Object.defineProperty(sw,'register',{value:async(path:string,options:any)=>path==='/routine-push/sw.js'?registration:register(path,options)});
  Object.defineProperty(Notification,'requestPermission',{value:async()=> 'granted'});
 });
 await page.route('**/api/vehicles/owner-routine-push',r=>{
  const p=r.request().postDataJSON();pushActions.push(p.action);if(p.action==='register')registered=true;if(p.action==='revoke')registered=false;
  return r.fulfill({json:{status:'ready',registered,publicKey:'A'.repeat(87)}});
 });
 await page.goto('/');
 const alert=page.getByRole('status').filter({hasText:'ออกนอกเส้นทางประมาณ 350 ม.'});
 await expect(alert).toBeVisible();
 await alert.locator('..').getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(alert).toHaveCount(0);
 await page.getByRole('button',{name:/Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 await page.getByRole('button',{name:'ดูประวัติตำแหน่ง',exact:true}).click();
 await page.locator('#edge-round-select').selectOption(key);
 await page.getByRole('button',{name:'เส้นทางประจำ / เตือนออกนอกเส้นทาง'}).click();
 await expect(page.getByRole('button',{name:'ใช้เส้นทางจากรถคันอื่น',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'บันทึกรอบนี้เป็นเส้นทางประจำ'}).click();
 await expect(page.getByText('ตรวจสอบแนวเส้นทางจากพิกัดจริง 20 จุด')).toBeVisible();
 expect(writes).toBe(0);
 await page.getByLabel('ชื่อเส้นทาง').fill('เส้นทางส่งของ');
 await page.getByRole('button',{name:'ยืนยันบันทึกเส้นทาง'}).click();
 await expect(page.getByText('บันทึกเส้นทางเรียบร้อยแล้ว')).toBeVisible();
 await page.getByLabel('เส้นทางที่เฝ้าระวัง').selectOption(id(9));
 await page.getByRole('button',{name:'บันทึกการเฝ้าระวัง'}).click();
 await expect(page.getByText('กำหนดเส้นทางแล้ว มีผลในการแชร์รอบใหม่')).toBeVisible();
 await page.getByLabel('เส้นทางที่เฝ้าระวัง').selectOption('');
 await page.getByRole('button',{name:'บันทึกการเฝ้าระวัง'}).click();
 await expect(page.getByText('ปิดการเฝ้าระวังแล้ว')).toBeVisible();
 expect(writes).toBe(3);
 if(process.env.VITE_SCC_OWNER_ROUTINE_PUSH_ENABLED==='true'){
  expect(pushActions).not.toContain('register');
  await page.getByRole('button',{name:'เปิดรับแจ้งเตือนออกนอกเส้นทางบนเครื่องนี้'}).click();
  await page.getByRole('button',{name:'ปิดแจ้งเตือนออกนอกเส้นทางบนเครื่องนี้'}).click();
  await expect(page.getByRole('button',{name:'เปิดรับแจ้งเตือนออกนอกเส้นทางบนเครื่องนี้'})).toBeVisible();
  expect(pushActions.filter(x=>x!=='status')).toEqual(['register','revoke']);
 }
});