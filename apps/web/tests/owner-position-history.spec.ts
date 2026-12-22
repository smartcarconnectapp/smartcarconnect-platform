import {test,expect} from '@playwright/test';

test.skip(process.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true'||process.env.VITE_SCC_MAP_TILE_PROVIDER!=='osm-standard','Requires a local history build with street tiles');

test('owner sees measured dots and road estimates without dashed connections',async({page})=>{
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{error:'not_in_fixture'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 // Isolated UI fixture: no real OAuth credentials or live account writes.
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true})}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 let admissions=0;let admissionStatus=200;
 await page.route('**/api/identity/session',async r=>{admissions++;await r.fulfill({status:admissionStatus,contentType:'application/json',body:JSON.stringify({status:'active',accountId:'fixture',providers:['facebook']})});});
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 const vehicle='30000000-0000-4000-8000-000000000056';
 const period='40000000-0000-4000-8000-000000000056';
 const car={id:vehicle,periodId:period,nickname:'รถทดสอบรอบ',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
 const garage={status:'ready',garageId:'50000000-0000-4000-8000-000000000056',selectedVehicleId:vehicle,vehicles:[car],
  privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));
 await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));

 const scope={kind:'PERSONAL',vehicleId:vehicle,periodId:period,scopeId:garage.garageId};
 let historyReads=0,tileReads=0,deliveryStatus=200,empty=false,roadReads=0;
 const roadEnabled=process.env.VITE_SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED==='true';
 const points=[
  {occurredAt:'2026-12-21T04:00:00.000Z',receivedAt:'2026-12-21T04:00:01.000Z',latitude:15.7,longitude:100.13,accuracyMeters:12,segmentStart:true},
  {occurredAt:'2026-12-21T04:05:00.000Z',receivedAt:'2026-12-21T04:05:01.000Z',latitude:15.7,longitude:100.13,accuracyMeters:12,segmentStart:false},
  {occurredAt:'2026-12-21T04:10:00.000Z',receivedAt:'2026-12-21T04:10:01.000Z',latitude:15.701,longitude:100.131,accuracyMeters:12,segmentStart:false},
  {occurredAt:'2026-12-21T04:22:00.000Z',receivedAt:'2026-12-21T04:22:01.000Z',latitude:15.703,longitude:100.132,accuracyMeters:300,segmentStart:false},
  {occurredAt:'2026-12-21T04:27:00.000Z',receivedAt:'2026-12-21T04:27:01.000Z',latitude:15.704,longitude:100.134,accuracyMeters:12,segmentStart:false},
  {occurredAt:'2026-12-21T04:32:00.000Z',receivedAt:'2026-12-21T04:32:01.000Z',latitude:15.707,longitude:100.137,accuracyMeters:12,segmentStart:true},
 ];
 await page.route('**/api/vehicles/owner-position-history',async r=>{historyReads++;expect(r.request().postDataJSON()).toEqual(scope);await r.fulfill({status:deliveryStatus,json:{status:'ready',scope,points:empty?[]:points}});});
 await page.route('**/api/vehicles/owner-position-history-road-estimate',async r=>{
  roadReads++;
  const through=points.at(-1)!.occurredAt;
  expect(r.request().postDataJSON()).toEqual({...scope,through});
  await r.fulfill({status:200,json:{status:'ready',scope,through,partial:true,lines:[[[15.7,100.13],[15.7008,100.1304],[15.701,100.131]]]}});
 });
 await page.route('https://tile.openstreetmap.org/**',async r=>{
  tileReads++;await r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')});
 });
 const liveRequests:string[]=[];
 page.on('request',r=>{if(/\/api\/vehicles\/(owner-location|personal-phone-location|personal-owner-guest-location|company-owner-location)/.test(r.url()))liveRequests.push(r.url());});
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const history=page.getByRole('region',{name:'ประวัติตำแหน่งรถ'});
 expect(historyReads).toBe(0);expect(tileReads).toBe(0);expect(roadReads).toBe(0);
 await history.getByRole('button',{name:'ดูประวัติตำแหน่ง'}).click();
 await expect(history.getByRole('region',{name:'สรุปช่วงการเดินทาง'})).toBeVisible();
 await history.getByText('ดูรายละเอียดจุดพิกัด',{exact:true}).click();
 const times=history.getByRole('list',{name:'รายการเวลาพิกัด'}).locator('time');
 await expect(times).toHaveCount(6);
 await expect(times.first()).toHaveAttribute('datetime',points[5].occurredAt);
 await expect(history.getByText('ช่วงขาดข้อมูลหรือคนละรอบแชร์ ไม่ทราบตำแหน่งระหว่างจุด')).toHaveCount(2);
 const map=history.getByRole('img',{name:'แผนที่ประวัติจุดที่ได้รับจริง'});
 await expect(map.locator('path[fill="#2f7fa0"]')).toHaveCount(5);
 await expect(history.getByText('มี 1 จุดที่คลาดเคลื่อนเกิน 100 ม. ไม่แสดงบนแผนที่ แต่ยังอยู่ในรายละเอียด')).toBeVisible();
 const unreliable=history.getByRole('list',{name:'รายการเวลาพิกัด'}).getByRole('button',{name:/จุดที่ 4 .*300.*ไม่แสดงบนแผนที่/});
 await expect(unreliable).toBeVisible();
 await unreliable.click();
 await expect(history.getByText('จุดที่ 4 คลาดเคลื่อนสูง ไม่แสดงตำแหน่งบนแผนที่')).toBeVisible();
 await expect(map.locator('path[fill="#2f7fa0"]')).toHaveCount(5);
 await map.locator('path.scc-position-history-point').nth(2).click();
 await expect(map.locator('.leaflet-popup-content')).toContainText('จุดที่ 3');
 await expect(map.locator('.leaflet-popup-content')).toContainText('11:10');
 const dashed=map.locator('path.scc-position-history-line');
 await expect(dashed).toHaveCount(0);
 await expect(history.getByText(/เส้นประเชื่อมพิกัดตามเวลา/)).toHaveCount(0);
 if(roadEnabled){
  await expect(map.locator('.scc-position-history-road-estimate')).toHaveAttribute('stroke','#7e22ce');
  await expect(history.getByText(/เส้นสีม่วงคือเส้นทางประมาณการตามถนน.*เฉพาะช่วง/)).toBeVisible();
  expect(roadReads).toBe(1);
 }else expect(roadReads).toBe(0);
 expect(historyReads).toBe(1);
 const older=history.getByRole('list').getByRole('button').last();
 await older.click();await expect(older).toHaveAttribute('aria-pressed','true');
 expect(historyReads).toBe(1);
 await history.getByRole('button',{name:'ปิดประวัติตำแหน่ง'}).click();
 await expect(map).toHaveCount(0);
 expect(roadReads).toBe(roadEnabled?1:0);
 if(!['VITE_SCC_PERSONAL_GPS_PILOT_ENABLED','VITE_SCC_OWNER_VEHICLE_LOCATION_ENABLED','VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED'].some(k=>process.env[k]==='true')){
  const button=history.getByRole('button',{name:'ตำแหน่งรถ',exact:true});
  const latest=history.getByRole('region',{name:'ตำแหน่งล่าสุดที่บันทึกไว้'});
  await button.click();
  await expect(latest.getByText(/ไม่ได้แชร์สด/)).toBeVisible();
  await expect(latest.locator('time').first()).toHaveAttribute('datetime',points[5].occurredAt);
  await expect(latest.locator('time').last()).toHaveAttribute('datetime',points[5].receivedAt);
  await expect(latest.getByRole('img').locator('path[fill="#a16207"][fill-opacity="1"]')).toHaveCount(1);
  await expect(latest.getByRole('list')).toHaveCount(0);
  expect(historyReads).toBe(2);
  await button.click(); await expect(latest).toHaveCount(0);
  empty=true;
  await button.click(); await expect(latest.getByText('ยังไม่มีพิกัดที่บันทึกไว้ใน 24 ชั่วโมงล่าสุด')).toBeVisible();
  await expect(latest.getByRole('img')).toHaveCount(0);
  await button.click();
  deliveryStatus=401;
  await button.click(); await expect(latest.getByText('ยังเปิดตำแหน่งล่าสุดไม่ได้')).toBeVisible();
  await expect(latest.getByRole('img')).toHaveCount(0);
  expect(liveRequests).toEqual([]);
 }
});
