import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_OWNER_MISSION_STOPS_ENABLED!=='true'||process.env.VITE_SCC_OWNER_STOP_PUSH_ENABLED!=='true','Requires local mission stop and push flags');
test('owner adds three mission stops, edits dwell, acknowledges overrun and separately opts in stop push',async({page},testInfo)=>{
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
 const pushed:unknown[]=[],missionWrites:unknown[]=[];let acked=false,registered=false,stops:any[]=[];
 await page.addInitScript(()=>{
  let subscription:any=null;
  const manager={getSubscription:async()=>subscription,subscribe:async(options:any)=>{
   subscription={endpoint:'https://fcm.googleapis.com/fcm/send/stop-browser-fixture',options,unsubscribe:async()=>{subscription=null;return true;}};return subscription;}};
  const registration={scope:location.origin+'/stop-push/',active:{state:'activated'},pushManager:manager};
  const sw=navigator.serviceWorker,original=sw.getRegistration.bind(sw),register=sw.register.bind(sw);
  Object.defineProperty(sw,'getRegistration',{value:async(path:string)=>path==='/stop-push/'?(subscription?registration:undefined):original(path)});
  Object.defineProperty(sw,'register',{value:async(path:string,options:any)=>path==='/stop-push/sw.js'?registration:register(path,options)});
  Object.defineProperty(Notification,'requestPermission',{value:async()=> 'granted'});
 });
 await page.route('**/api/vehicles/owner-stationary-alerts',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='inbox')return r.fulfill({json:{status:'ready',events:[{id:id(8),kind:'stationary',label:'รถทดสอบ',observedMinutes:32,missionLabel:'Hotel A',missionThresholdMinutes:30,observedAt:'2026-12-24T12:00:00.000Z',acknowledgedAt:acked?'2026-12-24T12:01:00.000Z':null}]}});
  if(p.action==='acknowledge'){expect(p).toEqual({action:'acknowledge',noticeId:id(8),noticeKind:'stationary'});acked=true;return r.fulfill({json:{status:'ready',noticeId:id(8),noticeKind:'stationary',acknowledgedAt:'2026-12-24T12:01:00.000Z'}});}
  if(p.action==='mission-get')return r.fulfill({json:{status:'ready',stops,missionStatus:null}});
  if(p.action==='mission-set'){expect(p.kind).toBe('PERSONAL');expect(p.vehicleId).toBe(scope.vehicleId);stops=p.stops;missionWrites.push(p);return r.fulfill({json:{status:'ready',stops,missionStatus:null}});}
  return r.fulfill({json:{status:'ready',thresholdMinutes:20,enabled:true}});
 });
 await page.route('**/api/vehicles/owner-stop-push',r=>{
  const p=r.request().postDataJSON();pushed.push(p);if(p.action==='register')registered=true;if(p.action==='revoke')registered=false;
  return r.fulfill({json:{status:'ready',registered,publicKey:'A'.repeat(87)}});
 });
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==','base64')}));
 await page.context().grantPermissions(['geolocation']);
 await page.context().setGeolocation({latitude:15.123456,longitude:100.123456,accuracy:8});
 await page.addInitScript(()=>{
  const g=navigator.geolocation,real=g.getCurrentPosition.bind(g);
  const state:any={calls:0,mode:'native',options:null,release:null};
  (window as any).__missionGeo=state;
  Object.defineProperty(g,'getCurrentPosition',{value:(ok:PositionCallback,fail:PositionErrorCallback,options:PositionOptions)=>{
   state.calls++;state.options=options;
   const fix=(accuracy:number)=>({coords:{latitude:15.9,longitude:100.9,accuracy},timestamp:Date.now()} as GeolocationPosition);
   if(state.mode==='denied'){fail({code:1} as GeolocationPositionError);return;}
   if(state.mode==='inaccurate'){ok(fix(600));return;}
   if(state.mode==='late'){state.release=()=>ok(fix(5));return;}
   real(ok,fail,options);
  }});
  Object.defineProperty(g,'watchPosition',{value:()=>{throw Error('continuous location must not start');}});
 });
 await page.goto('/');
 const inbox=page.getByRole('region',{name:'แจ้งเตือนตำแหน่งรถ',exact:true});
 await expect(inbox.getByRole('status')).toContainText('จอดที่ Hotel A 32 นาที เกินเวลาภารกิจ 30 นาที');
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByRole('status')).toHaveCount(0);
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 await page.getByRole('button',{name:'จุดจอดภารกิจ',exact:true}).click();
 const settings=page.getByRole('region',{name:'จุดจอดภารกิจ',exact:true});
 await expect(settings.getByText('ยังไม่มีจุดจอดภารกิจ')).toBeVisible();
 for(const [index,label] of ['Hotel A','Hotel B','Hotel C'].entries()){
  await settings.getByRole('button',{name:'+ เพิ่มจุดจอด'}).click();
  await settings.getByLabel('ชื่อจุดจอด').fill(label);
  await expect(settings.getByLabel('ละติจูด')).toHaveCount(0);
  await expect(settings.getByText('ยังไม่ได้เลือกพิกัด',{exact:true})).toBeVisible();
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true);
  if(index===0&&testInfo.project.name==='small-mobile')await settings.screenshot({path:testInfo.outputPath('mission-simple.png')});
  await settings.getByRole('button',{name:'กรอกพิกัดเอง',exact:true}).click();
  if(index===0){
   expect(await page.evaluate(()=>(window as any).__missionGeo.calls)).toBe(0);
   const locate=settings.getByRole('button',{name:'ใช้พิกัดปัจจุบัน',exact:true});
   await page.evaluate(()=>(window as any).__missionGeo.mode='denied');await locate.click();
   await expect(settings.getByText(/ยังไม่ได้อนุญาตตำแหน่ง/)).toBeVisible();
   await expect(settings.getByLabel('ละติจูด')).toHaveValue('');
   await page.evaluate(()=>(window as any).__missionGeo.mode='inaccurate');await locate.click();
   await expect(settings.getByText(/คลาดเคลื่อนประมาณ 600 เมตร/)).toBeVisible();
   await expect(settings.getByLabel('ละติจูด')).toHaveValue('');
   await page.evaluate(()=>(window as any).__missionGeo.mode='late');await locate.click();
   await expect(settings.getByRole('button',{name:'กำลังหาพิกัด…'})).toBeDisabled();
   await settings.getByLabel('ละติจูด').fill('15.12');
   await page.evaluate(()=>(window as any).__missionGeo.release());
   await expect(settings.getByLabel('ละติจูด')).toHaveValue('15.12');
   await page.evaluate(()=>(window as any).__missionGeo.mode='native');await locate.click();
   await expect(settings.getByLabel('ละติจูด')).toHaveValue('15.123456');
   await expect(settings.getByLabel('ลองจิจูด')).toHaveValue('100.123456');
   await expect(settings.getByText(/ได้พิกัดจากเครื่องนี้แล้ว/)).toBeVisible();
   expect(await page.evaluate(()=>(window as any).__missionGeo.options)).toEqual({enableHighAccuracy:true,maximumAge:0,timeout:15000});
   expect(missionWrites).toHaveLength(0);
   await settings.getByRole('button',{name:'ซ่อนตัวเลขพิกัด'}).click();
   await expect(settings.getByLabel('ละติจูด')).toHaveCount(0);
   await expect(settings.getByText('เลือกพิกัดแล้ว ตรวจสอบก่อนบันทึก')).toBeVisible();
  }else{
   if(index===1){
    await settings.getByRole('button',{name:'เลือกจุดบนแผนที่'}).click();
    const map=settings.getByRole('region',{name:'แผนที่สำหรับวาดเส้นทาง'});
    await expect(map).toBeVisible();await map.click({position:{x:100,y:100}});
    await expect(settings.getByLabel('ละติจูด')).not.toHaveValue('');
   }
   await settings.getByLabel('ละติจูด').fill(String(15+index*.02));
   await settings.getByLabel('ลองจิจูด').fill('100');
  }
  await settings.getByLabel('รัศมี (เมตร)').fill('120');
  await settings.getByLabel('เวลาภารกิจ (นาที)').fill(String(30+index*15));
  if(index===2)await settings.getByLabel('แจ้งเตือนหากเกินเวลาภารกิจ').check();
  await settings.getByRole('button',{name:'บันทึกจุดจอด',exact:true}).click();
  await expect(settings.getByText(label,{exact:true})).toBeVisible();
 }
 expect(stops[0]).toMatchObject({latitude:15.123456,longitude:100.123456});
 expect(stops.map((s:any)=>[s.label,s.dwellMinutes,s.notifyOverrun])).toEqual([['Hotel A',30,false],['Hotel B',45,false],['Hotel C',60,true]]);
 await settings.getByRole('button',{name:'แก้ไข',exact:true}).nth(1).click();
 await settings.getByLabel('เวลาภารกิจ (นาที)').fill('50');
 await settings.getByRole('button',{name:'บันทึกจุดจอด',exact:true}).click();
 await expect(settings.getByText('120 ม. · 50 นาที · ไม่เตือนในจุดนี้')).toBeVisible();
 await page.getByRole('button',{name:'ตั้งค่าแจ้งเตือนจอดนาน',exact:true}).click();
 const stationary=page.getByRole('region',{name:'ตั้งค่าแจ้งเตือนรถอยู่บริเวณเดิม'});
 await expect(stationary.getByRole('spinbutton')).toHaveValue('20');
 await stationary.getByRole('button',{name:'เปิดรับแจ้งเตือนจอดนานบนเครื่องนี้'}).click();
 await expect(stationary.getByRole('button',{name:'ปิดแจ้งเตือนจอดนานบนเครื่องนี้'})).toBeVisible();
 await stationary.getByRole('button',{name:'ปิดแจ้งเตือนจอดนานบนเครื่องนี้'}).click();
 await expect(stationary.getByRole('button',{name:'เปิดรับแจ้งเตือนจอดนานบนเครื่องนี้'})).toBeVisible();
 expect(pushed.filter((p:any)=>p.action!=='status')).toEqual([{action:'register',endpoint:'https://fcm.googleapis.com/fcm/send/stop-browser-fixture'},{action:'revoke',endpoint:'https://fcm.googleapis.com/fcm/send/stop-browser-fixture'}]);
});