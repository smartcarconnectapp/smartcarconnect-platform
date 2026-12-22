import {test,expect} from '@playwright/test';
test('closed sharing leaves a passive status on an owned car',async({page})=>{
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

 let locationRequests=0,tiles=0;
 await page.route('**/api/vehicles/owner-location',r=>{locationRequests++;return r.fulfill({status:404});});
 await page.route('https://tile.openstreetmap.org/**',r=>{tiles++;return r.abort();});
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const section=page.getByRole('region',{name:'การแชร์ตำแหน่งรถ',exact:true});
 await expect(section.getByRole('heading',{name:'ตำแหน่งรถ',exact:true})).toBeVisible();
 await expect(section.getByRole('status')).toHaveText('ปิดการแชร์ตำแหน่ง');
 await expect(section.getByRole('button')).toHaveCount(0);
 await expect(section.getByRole('link')).toHaveCount(0);
 await expect(section.getByRole('img')).toHaveCount(0);
 expect(locationRequests).toBe(0);
 expect(tiles).toBe(0);
});
