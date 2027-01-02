import {test,expect} from '@playwright/test';
test('owner previews road proposals and completed-trip drafts before saving',async({page})=>{
 test.setTimeout(25000);
 const id='30000000-0000-4000-8000-000000000056';
 const scope={kind:'PERSONAL',vehicleId:id,periodId:id,scopeId:id};
 const car={id,periodId:id,nickname:'รถทดสอบ',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
 const history={id,startedAt:'2026-12-20T01:00:00Z',endedAt:'2026-12-20T02:00:00Z'};
 const road=Array.from({length:384},(_,i)=>[15.7+(i%2)*.001,Number((100.1+i*.0002).toFixed(6))]);
 const profile={status:'ready',scope,revision:1,mode:'free',route:[],activeRoute:[],history:[],trips:[history],events:[],currentState:'not_sharing',toleranceMeters:120};
 let configured=0,suggested:Array<{anchors?:unknown[];tripId?:string}>=[],deny=false;
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/**',r=>r.fulfill({status:403,json:{status:'denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'fixture',providers:['facebook']}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const enc=(x:object)=>btoa(JSON.stringify(x)).replace(/=/g,'');
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:enc({alg:'HS256'})+'.'+enc({sub:id,exp,role:'authenticated'})+'.fixture',
   refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const garage={status:'ready',garageId:id,selectedVehicleId:id,vehicles:[car],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));
 await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));
 await page.route('**/api/vehicles/owner-location',r=>r.fulfill({json:{status:'ready',scope,view:'owner',sharingState:'stopped',latest:null}}));
 await page.route('**/api/vehicles/owner-route-watch',r=>{
  const d=r.request().postDataJSON().details;
  if(d.action==='suggest'){
   suggested.push(d);
   return deny?r.fulfill({status:422,json:{status:'trip_incomplete'}}):r.fulfill({json:{status:'ready',scope,revision:1,route:road}});
  }
  if(d.action==='configure'){
   configured++;expect(d.route).toEqual(road);expect(d.revision).toBe(1);
   return r.fulfill({json:{...profile,revision:2,mode:'routine',route:road}});
  }
  return r.fulfill({json:profile});
 });
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')}));
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const panel=page.getByRole('region',{name:'เฝ้าระวังเส้นทางรถ'});
 await panel.getByRole('button',{name:'ตั้งโหมดเที่ยวถัดไป'}).click();
 await panel.getByLabel('โหมด',{exact:true}).selectOption('routine');
 const save=panel.getByRole('button',{name:'บันทึกสำหรับเที่ยวถัดไป'});
 await expect(save).toBeDisabled();
 await panel.getByRole('button',{name:'เลือกต้นทาง'}).click();
 const map=panel.locator('.leaflet-container');
 await map.click({position:{x:110,y:120}});
 await panel.getByRole('button',{name:'เลือกปลายทาง'}).click();
 await map.click({position:{x:151,y:152}});
 await panel.getByRole('button',{name:'เสนอเส้นทางตามถนน'}).click();
 await expect(panel.getByText('ตรวจว่าแนวบนแผนที่ตรงกับถนนที่รถใช้ก่อนกดบันทึก')).toBeVisible();
 await expect(save).toBeEnabled();expect(configured).toBe(0);expect(suggested[0].anchors).toHaveLength(2);
 await panel.getByLabel('วิธีตั้งเส้นทาง').selectOption('trip');
 await expect(save).toBeDisabled();
 await panel.getByLabel('เที่ยวที่จบแล้ว').selectOption(id);
 deny=true;
 await panel.getByRole('button',{name:'สร้างแบบร่างจากเที่ยวนี้'}).click();
 await expect(panel.getByText(/พิกัดเที่ยวนี้ไม่พอ/)).toBeVisible();
 await expect(save).toBeDisabled();
 deny=false;
 await panel.getByRole('button',{name:'สร้างแบบร่างจากเที่ยวนี้'}).click();
 await expect(panel.getByText(/ไม่ใช่หลักฐานว่ารถผ่านทุกถนน/)).toBeVisible();
 expect(suggested[2]).toEqual({action:'suggest',tripId:id});
 expect(configured).toBe(0);
 await expect(save).toBeEnabled();
 await save.click();
 await expect.poll(()=>configured).toBe(1);
});
