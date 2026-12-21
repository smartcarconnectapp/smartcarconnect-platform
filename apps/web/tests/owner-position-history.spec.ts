import {test,expect} from '@playwright/test';

test.skip(process.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true'||process.env.VITE_SCC_MAP_TILE_PROVIDER!=='osm-standard','Requires a local history build with street tiles');

test('owner sees measured dots, repeated positions, and explicit time gaps',async({page})=>{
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
 let historyReads=0,tileReads=0;
 const points=[
  {occurredAt:'2026-12-21T04:00:00.000Z',receivedAt:'2026-12-21T04:00:01.000Z',latitude:15.7,longitude:100.13,accuracyMeters:12,segmentStart:true},
  {occurredAt:'2026-12-21T04:05:00.000Z',receivedAt:'2026-12-21T04:05:01.000Z',latitude:15.7,longitude:100.13,accuracyMeters:12,segmentStart:false},
  {occurredAt:'2026-12-21T04:22:00.000Z',receivedAt:'2026-12-21T04:22:01.000Z',latitude:15.703,longitude:100.132,accuracyMeters:40,segmentStart:true},
 ];
 await page.route('**/api/vehicles/owner-position-history',async r=>{historyReads++;expect(r.request().postDataJSON()).toEqual(scope);await r.fulfill({json:{status:'ready',scope,points}});});
 await page.route('https://tile.openstreetmap.org/**',async r=>{
  tileReads++;await r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')});
 });
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 const history=page.getByRole('region',{name:'ประวัติตำแหน่งรถ'});
 expect(historyReads).toBe(0);expect(tileReads).toBe(0);
 await history.getByRole('button',{name:'ดูประวัติตำแหน่ง'}).click();
 const times=history.getByRole('list',{name:'รายการเวลาพิกัด'}).locator('time');
 await expect(times).toHaveCount(3);
 await expect(times.first()).toHaveAttribute('datetime',points[2].occurredAt);
 await expect(history.getByText('ช่วงขาดข้อมูลหรือคนละรอบแชร์ ไม่ทราบตำแหน่งระหว่างจุด')).toHaveCount(1);
 const map=history.getByRole('img',{name:'แผนที่ประวัติจุดที่ได้รับจริง'});
 await expect(map.locator('path[fill="#2f7fa0"]')).toHaveCount(3);
 expect(historyReads).toBe(1);
 const older=history.getByRole('list').getByRole('button').last();
 await older.click();await expect(older).toHaveAttribute('aria-pressed','true');
 expect(historyReads).toBe(1);
 await history.getByRole('button',{name:'ปิดประวัติตำแหน่ง'}).click();
 await expect(map).toHaveCount(0);
});
