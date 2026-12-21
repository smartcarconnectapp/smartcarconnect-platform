import {test,expect} from '@playwright/test';

test.skip(process.env.VITE_SCC_PERSONAL_GPS_PILOT_ENABLED!=='true'||process.env.VITE_SCC_MAP_TILE_PROVIDER!=='osm-standard','Requires a local owner position build with street tiles');

test('owner map advances on accepted fixes without navigation or route monitoring',async({page})=>{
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
 const iso=(ms:number)=>new Date(ms).toISOString(), at=Date.now();
 const startedAt=iso(at-8*60_000),endsAt=iso(at+20*60_000);
 let sample=iso(at-5*60_000-2000),latitude=15.70,reads=0,tiles=0,watchReads=0,accessDenied=false;
 await page.route('**/api/vehicles/owner-location',async r=>{
  reads++;
  if(accessDenied){await r.fulfill({status:403,json:{error:'denied'}});return;}
  await r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:'sharing',startedAt,endsAt,
   latest:{occurredAt:sample,receivedAt:sample,latitude,longitude:100.13,accuracyMeters:8}}});
 });
 await page.route('**/api/vehicles/owner-route-watch',async r=>{watchReads++;await r.abort();});
 await page.route('https://tile.openstreetmap.org/**',async r=>{
  tiles++;
  await r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')});
 });
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 const owner=page.getByRole('region',{name:'การแชร์ตำแหน่งรถ'});
 await expect(owner.getByText('เปิดแชร์ตำแหน่งอยู่')).toBeVisible();
 expect(tiles).toBe(0);
 await owner.getByRole('button',{name:'ตำแหน่งรถ',exact:true}).click();
 const panel=owner.getByRole('region',{name:'ตำแหน่งรถ',exact:true});
 const map=panel.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'});
 const pin=map.locator('path[stroke-width="2"][fill-opacity="1"]');
 await expect(panel.getByText('แผนที่อัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่',{exact:false})).toBeVisible();
 await expect(panel.getByRole('alert')).toContainText('ยังไม่ได้รับตำแหน่งใหม่');
 await expect(pin).toHaveAttribute('fill','#a16207');
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample);
 await expect(panel.getByText('OpenStreetMap contributors')).toBeVisible();
 const mapNode=await map.elementHandle();
 const initialPin=await pin.getAttribute('d');
 const readsAtFirst=reads;

 // Parked phone: a fresh fix updates time and freshness even if the pin does not move.
 sample=iso(Date.now()-100);
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample,{timeout:10500});
 await expect(pin).toHaveAttribute('fill','#047857');
 await expect(pin).toHaveAttribute('d',initialPin!);

 // Next accepted fix: update the existing map, not the page.
 latitude=15.701;
 sample=iso(Date.now()-100);
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample,{timeout:10500});
 await expect(pin).not.toHaveAttribute('d',initialPin!);
 expect(await mapNode!.evaluate(n=>n.isConnected)).toBe(true);
 expect(reads).toBeGreaterThanOrEqual(readsAtFirst+2);
 expect(watchReads).toBe(0);

 // Authorization loss must remove the map on the next read.
 accessDenied=true;
 await expect(map).toHaveCount(0,{timeout:10500});
 await expect(owner.getByText('ยังตรวจสอบสถานะการแชร์ไม่ได้')).toBeVisible();
});
