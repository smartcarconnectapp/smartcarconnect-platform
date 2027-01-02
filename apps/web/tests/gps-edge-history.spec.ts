import {test,expect} from '@playwright/test';
 test.skip(process.env.VITE_SCC_GPS_EDGE_HISTORY_ENABLED!=='true','Requires closed edge history candidate build');
 for(const scenario of ['normal','denied','expired','hidden','background'] as const){
 test('edge round catalog and history: '+scenario,async({page})=>{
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
 const key='a'.repeat(64),other='b'.repeat(64),snapshotAt='2026-12-24T08:00:00.000Z';
 const point=(n:number)=>({occurredAt:new Date(Date.parse('2026-12-24T04:00:00.000Z')+n*15000).toISOString(),receivedAt:new Date(Date.parse('2026-12-24T04:00:00.000Z')+n*15000+1000).toISOString(),latitude:15.7+n*.0001,longitude:100.1,accuracyMeters:n===1?500:12,segmentStart:n===0});
 const catalog=[{roundKey:key,startedAt:point(0).occurredAt,endedAt:point(8).occurredAt,state:'stopped',edge:true,partial:false},{roundKey:other,startedAt:'2026-12-23T04:00:00.000Z',endedAt:'2026-12-23T05:00:00.000Z',state:'stopped',edge:true,partial:false}];
 const calls:any[]=[];let denied=false;
 await page.route('**/api/vehicles/owner-position-history-edge-page',async route=>{
  const b=route.request().postDataJSON();calls.push(b);if(denied)return route.fulfill({status:scenario==='expired'?401:403,json:{status:'denied'}});expect(b.vehicleId).toBe(scope.vehicleId);
  if(b.roundKey===null)return route.fulfill({json:{status:'ready',scope,snapshotAt,roundKey:null,rounds:catalog,points:[],hasMore:false,nextAfter:null}});
  expect(b.snapshotAt).toBe(snapshotAt);
  if(b.roundKey===key&&b.after===null)return route.fulfill({json:{status:'ready',scope,snapshotAt,roundKey:key,rounds:[],points:[point(0),point(1)],hasMore:true,nextAfter:point(1).occurredAt}});
  return route.fulfill({json:{status:'ready',scope,snapshotAt,roundKey:b.roundKey,rounds:[],points:[point(2),point(3)],hasMore:false,nextAfter:point(3).occurredAt}});
 });
 await page.route('https://tile.openstreetmap.org/**',r=>r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')}));
 await page.goto('/');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const history=page.getByRole('region',{name:'ประวัติตำแหน่งรถ'});
 expect(calls.length).toBe(0);
 await history.getByRole('button',{name:'ดูประวัติตำแหน่ง'}).click();
 await expect(page.getByLabel('เลือกรอบเดินทาง')).toBeVisible();expect(calls.length).toBe(1);expect(calls[0].roundKey).toBeNull();
 await page.getByLabel('เลือกรอบเดินทาง').selectOption(key);
 await expect(page.getByText('โหลดแล้ว 2 จุด (ยังไม่ครบรอบ)',{exact:true})).toBeVisible();
 if(scenario!=='normal'){
  denied=true;
  if(scenario==='denied'||scenario==='expired')await page.getByRole('button',{name:'โหลดพิกัดถัดไป'}).click();
  else if(scenario==='background')await page.evaluate(()=>{
   Object.defineProperty(document,'hidden',{configurable:true,value:true});
   document.dispatchEvent(new Event('visibilitychange'));
   Reflect.deleteProperty(document,'hidden');
   document.dispatchEvent(new Event('visibilitychange'));
  });
  else await page.evaluate(()=>window.dispatchEvent(new Event('pagehide')));
  await expect(history.getByText('ซ่อนข้อมูลตำแหน่งแล้ว',{exact:false})).toBeVisible();
  await expect(page.getByLabel('เลือกรอบเดินทาง')).toHaveCount(0);
  await expect(history.getByText(/โหลดแล้ว 2 จุด/)).toHaveCount(0);
  const before=calls.length;
  await history.getByRole('button',{name:'ดูประวัติตำแหน่ง'}).click();
  await expect.poll(()=>calls.length).toBe(before+1);
  await expect(history.getByText('ซ่อนข้อมูลตำแหน่งแล้ว',{exact:false})).toBeVisible();
  await expect(page.getByLabel('เลือกรอบเดินทาง')).toHaveCount(0);
  expect(calls.at(-1).roundKey).toBeNull();
  return;
 }
 await page.getByRole('button',{name:'โหลดพิกัดถัดไป'}).click();
 await expect(page.getByText('โหลดแล้ว 4 จุด',{exact:true})).toBeVisible();
 if(process.env.VITE_SCC_OWNER_SPEED_ALERTS_ENABLED==='true')await expect(page.getByText('ความเร็วสูงสุดจากพิกัด ไม่ทราบ',{exact:false})).toBeVisible();
 expect(calls[2].after).toBe(point(1).occurredAt);
 await page.getByLabel('เลือกรอบเดินทาง').selectOption(other);
 await expect(page.getByText('โหลดแล้ว 2 จุด',{exact:true})).toBeVisible();
 expect(calls[3].roundKey).toBe(other);expect(calls[3].after).toBeNull();
 if(/Android/i.test(await page.evaluate(()=>navigator.userAgent)))await expect(page.getByRole('button',{name:'ประวัติบนโทรศัพท์'})).toBeVisible();
});
}
