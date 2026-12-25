import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true'||process.env.VITE_SCC_MAP_TILE_PROVIDER!=='osm-standard','Requires local history with street tiles');
test('dense history keeps all 1500 points but mounts only one 50-row page and one canvas',async({page})=>{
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

 const count=1500, base=Date.parse('2026-12-21T04:00:00.000Z');
 const points=Array.from({length:count},(_,i)=>({occurredAt:new Date(base+i*15000).toISOString(),receivedAt:new Date(base+i*15000+1000).toISOString(),latitude:15.7+i*.00001,longitude:100.13+i*.00001,accuracyMeters:12,segmentStart:i===0}));
 let reads=0;
 await page.route('**/api/vehicles/owner-position-history',r=>{reads++;expect(r.request().postDataJSON()).toEqual(scope);return r.fulfill({json:{status:'ready',scope,points}});});
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')}));
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const history=page.getByRole('region',{name:'ประวัติตำแหน่งรถ'});
 expect(reads).toBe(0);
 await history.getByRole('button',{name:'ดูประวัติตำแหน่ง'}).click();
 const map=history.getByRole('img',{name:'แผนที่ประวัติจุดที่ได้รับจริง'});
 await expect(map.locator('.leaflet-scc-history-dense-pane canvas')).toHaveCount(1);
 await expect(map.locator('path.scc-position-history-point')).toHaveCount(0);
 await expect(map.locator('.leaflet-scc-history-dense-pane canvas')).toBeVisible();
 const box=await map.boundingBox();expect(box).not.toBeNull();
 await map.click({position:{x:Math.floor(box!.width/2),y:Math.floor(box!.height/2)}});
 await expect(map.locator('.leaflet-popup-content')).toContainText('จุดที่');
 await expect(history.getByRole('list',{name:'รายการเวลาพิกัด'})).toHaveCount(0);
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true);
 const toggle=history.getByText('ดูรายละเอียดจุดพิกัด',{exact:true});
 await toggle.click();
 const list=history.getByRole('list',{name:'รายการเวลาพิกัด'});
 await expect(list.getByRole('button')).toHaveCount(50);
 await expect(list.locator('time').first()).toHaveAttribute('datetime',points[1499].occurredAt);
 await expect(history.getByRole('button',{name:'ใหม่กว่า',exact:true})).toBeDisabled();
 await history.getByRole('button',{name:'เก่ากว่า',exact:true}).click();
 await expect(list.locator('time').first()).toHaveAttribute('datetime',points[1449].occurredAt);
 await list.getByRole('button').first().click();
 await expect(list.getByRole('button').first()).toHaveAttribute('aria-pressed','true');
 await history.getByRole('button',{name:'ใหม่กว่า',exact:true}).click();
 await expect(list.locator('time').first()).toHaveAttribute('datetime',points[1499].occurredAt);
 await toggle.click();
 await expect(list).toHaveCount(0);
 expect(reads).toBe(1);
 await expect(map.locator('.leaflet-scc-history-dense-pane canvas')).toHaveCount(1);
 await history.getByRole('button',{name:'ปิดประวัติตำแหน่ง'}).click();
 await expect(map).toHaveCount(0);
});
