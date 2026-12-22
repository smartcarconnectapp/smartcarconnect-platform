import {test,expect} from '@playwright/test';
test('owner gets street detail on opening the position panel without background tiles',async({page})=>{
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
 const startedAt=new Date(Date.now()-20*60e3).toISOString(), endsAt=new Date(Date.now()+20*60e3).toISOString();
 let sample=new Date(Date.now()-2500).toISOString(), reads=0,tiles=0,stopped=false;
 await page.route('**/api/vehicles/owner-location',async r=>{
  reads++;
  await r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:stopped?'stopped':'sharing',startedAt,endsAt,
   latest:stopped?null:{occurredAt:sample,receivedAt:sample,latitude:15.70,longitude:100.13,accuracyMeters:8}}});
 });
 await page.route('**/api/vehicles/owner-route-watch',r=>r.fulfill({json:{
  status:'ready',scope,revision:1,mode:'routine',route:[[15.70,100.13],[15.71,100.12]],activeRoute:[],history:[],trips:[],currentState:stopped?'not_sharing':'incident',
  events:[{id:'synthetic-incident',openedAt:sample,closedAt:null}],toleranceMeters:120}}));
 await page.route('https://tile.openstreetmap.org/**',r=>{
  tiles++;
  expect(r.request().url()).toMatch(/^https:\/\/tile\.openstreetmap\.org\/\d+\/\d+\/\d+\.png$/);
  return r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')});
 });
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const access=page.getByRole('region',{name:'การแชร์ตำแหน่งรถ'});
 const watch=access.getByRole('region',{name:'เฝ้าระวังเส้นทางรถ'});
 await expect(watch.getByRole('alert')).toContainText('พบพิกัดนอกเส้นทาง');
 await expect(watch.locator('a[href*="watch=OWNER_WATCH_V1"]')).toHaveCount(0);
 expect(tiles).toBe(0);
 await watch.getByRole('button',{name:'เปิดตำแหน่งล่าสุด'}).click();
 const panel=access.getByRole('region',{name:'ตำแหน่งรถ',exact:true});
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample);
 await expect(panel.getByRole('button',{name:'กลับแผนที่ภาพรวม'})).toBeVisible();
 await expect(panel.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'})).toBeVisible();
 await expect.poll(()=>tiles).toBeGreaterThan(0);
 await expect(panel.getByText('OpenStreetMap contributors')).toBeVisible();
 await panel.getByRole('button',{name:'กลับแผนที่ภาพรวม'}).click();
 await expect(panel.getByTestId('owner-map-pin')).toBeVisible();
 await panel.getByRole('button',{name:'เปิดแผนที่ถนน (OpenStreetMap)'}).click();
 const count=reads;
 sample=new Date(Date.now()-1500).toISOString();
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample,{timeout:9500});
 expect(reads).toBeGreaterThan(count);
 stopped=true;
 await expect(panel.getByText('ปิดการแชร์ตำแหน่ง')).toBeVisible({timeout:9500});
 await expect(panel.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'})).toHaveCount(0);
 await expect(watch.locator('a[href*="watch=OWNER_WATCH_V1"]')).toHaveCount(1,{timeout:18000});
});
