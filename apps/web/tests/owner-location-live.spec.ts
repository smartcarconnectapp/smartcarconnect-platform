import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});

test.skip(process.env.VITE_SCC_PERSONAL_GPS_PILOT_ENABLED!=='true'||process.env.VITE_SCC_MAP_TILE_PROVIDER!=='osm-standard','Requires a local owner position build with street tiles');

for(const scenario of ['PERSONAL','COMPANY','COMPANY_DRIVER'] as const)test(scenario+' owner-only map and card status',async({page,isMobile,baseURL})=>{
 const driver=scenario==='COMPANY_DRIVER',kind=scenario==='PERSONAL'?'PERSONAL':'COMPANY';
 await page.clock.install();
 test.skip(kind==='COMPANY'&&process.env.VITE_SCC_B09_COMPANY_OWNER_LOCATION_ENABLED!=='true','Requires company owner position');
 test.skip(process.env.VITE_SCC_OWNER_POSITION_HISTORY_ENABLED!=='true','Requires owner-only saved position');
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{error:'not_in_fixture'}}));
 const withSwitch=kind==='PERSONAL'&&isMobile&&process.env.VITE_SCC_HOME_SHARE_ENABLED==='true';
 if(withSwitch){
  // Keep the phone's production-origin checks, but fulfill every resource from the local fixture.
  await page.route('https://smartcarconnect.vercel.app/**',async r=>{
   const u=new URL(r.request().url());
   if(u.pathname.startsWith('/api/'))return r.fallback();
   const response=await r.fetch({url:new URL(u.pathname+u.search,baseURL).href});
   return r.fulfill({response});
  });
  await page.route('**/api/b09/home-share/context',r=>r.fulfill({json:{status:'ready',recipient:'owner fixture',deviceId:'00000000-0000-4000-8000-000000000011',audienceOwnerId:null,sharingState:'stopped'}}));
  await page.route('**/api/b09/home-share/issue',()=>{throw Error('Map button must never issue a share command');});
 }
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

 const org='50000000-0000-4000-8000-000000000001';
 if(kind==='COMPANY')await page.route('**/api/fleet/workspace',r=>{
  const {action}=r.request().postDataJSON();
  const workspaces=[{id:org,name:'บริษัททดสอบตำแหน่ง',role:driver?'DRIVER':'OWNER',state:'ACTIVE'}];
  return r.fulfill({json:action==='workspaces'?{status:'ready',workspaces,eligibleGarages:[]}:
    action==='vehicles'?{status:'ready',role:driver?'DRIVER':'OWNER',vehicles:[car]}:{status:'ready',items:[],linkedVehicles:[],eligibleVehicles:[]}});
 });
 const scope={kind,vehicleId:vehicle,periodId:period,scopeId:kind==='COMPANY'?org:garage.garageId};
 const iso=(ms:number)=>new Date(ms).toISOString(), at=Date.now();
 let startedAt=iso(at-10*60_000),endsAt=iso(at+20*60_000);
 let sample=iso(at-7*60_000-2000),latitude=15.70,reads=0,tiles=0,watchReads=0,accessDenied=false,sharing=true,savedReads=0;
 const sampleRow=(time:string,lat:number,segmentStart=false)=>({occurredAt:time,receivedAt:time,latitude:lat,longitude:100.13,accuracyMeters:8,segmentStart});
 const stored=[sampleRow(iso(at-11*60_000),15.697,true),sampleRow(iso(at-8*60_000),15.699,true)];
 const path=kind==='COMPANY'?'company-owner-location':process.env.VITE_SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true'?'personal-owner-guest-location':'owner-location';
 const ownerRequest={vehicleId:scope.vehicleId,periodId:scope.periodId,scopeId:scope.scopeId};
 await page.route('**/api/vehicles/owner-position-history',async r=>{
  savedReads++;
  expect(r.request().postDataJSON()).toEqual(scope);
  await r.fulfill({json:{status:'ready',scope,points:[...stored,sampleRow(sample,latitude)]}});
 });
 await page.route('**/api/vehicles/'+path,async r=>{
  expect(r.request().postDataJSON()).toEqual(ownerRequest);
  reads++;
  if(accessDenied){await r.fulfill({status:403,json:{error:'denied'}});return;}
   if(!sharing){await r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:'stopped',latest:null}});return;}
  await r.fulfill({json:{status:'ready',view:'owner',scope,sharingState:'sharing',startedAt,endsAt,
   latest:{occurredAt:sample,receivedAt:sample,latitude,longitude:100.13,accuracyMeters:8}}});
 });
 await page.route('**/api/vehicles/owner-route-watch',async r=>{watchReads++;await r.abort();});
 await page.route('https://tile.openstreetmap.org/**',async r=>{
  tiles++;
  await r.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9wko0AAAAASUVORK5CYII=','base64')});
 });
 sharing=false;
 await page.goto(withSwitch?'https://smartcarconnect.vercel.app/':'/');
 if(kind==='COMPANY'){
  const personal=page.getByRole('region',{name:'โรงรถส่วนตัว'});
  const tabs=personal.getByRole('navigation',{name:'มุมมองรถ'});
  const add=personal.getByRole('button',{name:'เพิ่มรถ',exact:true});
  await expect(tabs).toBeVisible();await expect(tabs.getByRole('button',{name:'รถส่วนตัว',exact:true})).toHaveAttribute('aria-current','page');
  await expect(page.getByRole('navigation',{name:'มุมมองรถ'})).toHaveCount(1);
  if(!driver)await personal.locator('[data-front-list-header]').screenshot({path:test.info().outputPath('compact-home-header.png')});
  const a=await tabs.boundingBox(),b=await add.boundingBox();
  expect(a&&b&&Math.abs(a.y+a.height/2-b.y-b.height/2)<18).toBeTruthy();
  await tabs.getByRole('button',{name:driver?'รถที่ได้รับมอบหมาย':'รถบริษัท',exact:true}).click();
  const fleet=page.getByRole('region',{name:'รถบริษัท',exact:true});
  await expect(fleet.getByRole('navigation',{name:'มุมมองรถ'}).getByRole('button',{name:driver?'รถที่ได้รับมอบหมาย':'รถบริษัท',exact:true})).toHaveAttribute('aria-current','page');
  await expect(page.getByRole('navigation',{name:'มุมมองรถ'})).toHaveCount(1);
  await expect(page.getByRole('button',{name:'เพิ่มรถ',exact:true})).toHaveCount(0);
 }
 if(driver){
  const company=page.getByRole('region',{name:'รถบริษัท',exact:true});
  await expect(company.getByRole('button',{name:/เลือกรถบริษัท รถทดสอบรอบ/})).toBeVisible();
  await expect(company.getByRole('button',{name:'ตำแหน่งรถ',exact:true})).toHaveCount(0);
  await company.getByRole('button',{name:/เลือกรถบริษัท รถทดสอบรอบ/}).click();
  await expect(company.getByRole('button',{name:'ตำแหน่งรถ',exact:true})).toHaveCount(0);
  await expect(company.getByRole('region',{name:/^สถานะตำแหน่ง |ประวัติตำแหน่งรถ|การแชร์ตำแหน่งรถ/})).toHaveCount(0);
  expect(reads).toBe(0);expect(savedReads).toBe(0);expect(tiles).toBe(0);
  return;
 }
 const cardStatus=page.getByRole('region',{name:kind==='COMPANY'?/^สถานะตำแหน่ง รถทดสอบรอบ/:/^สถานะตำแหน่ง Toyota Fortuner/});
 await cardStatus.scrollIntoViewIfNeeded();
 await expect.poll(()=>reads).toBeGreaterThan(0);
 await expect(cardStatus.getByText('กำลังตรวจสอบ',{exact:true})).toHaveCount(0);
 await expect(cardStatus.getByText('ไม่ได้แชร์',{exact:true})).toHaveCount(0);
 sharing=true;
 await page.evaluate(()=>dispatchEvent(new Event('pageshow')));

 await expect(cardStatus.getByText('ยังไม่ได้รับพิกัดใหม่',{exact:true})).toBeVisible();
 expect(tiles).toBe(0);
 expect(savedReads).toBe(0);
 const icon=cardStatus.getByRole('button',{name:'ตำแหน่งรถ',exact:true});
 await expect(icon).toBeVisible();
 await expect(icon).toHaveText('');
 const title=cardStatus.getByRole('button',{name:kind==='COMPANY'?/เลือกรถบริษัท รถทดสอบรอบ/:/เลือกรถ Toyota Fortuner/});
 const titleBox=await title.boundingBox(),iconBox=await icon.boundingBox();
 expect(titleBox&&iconBox&&Math.abs(titleBox.y+titleBox.height/2-iconBox.y-iconBox.height/2)<3).toBeTruthy();
 expect(titleBox&&iconBox&&iconBox.x>=titleBox.x+titleBox.width).toBeTruthy();
 if(withSwitch){
  const toggle=cardStatus.getByRole('switch');
  await expect(toggle).toBeVisible();
  const toggleBox=await toggle.boundingBox(),mapBox=await icon.boundingBox();
  expect(toggleBox&&mapBox&&Math.abs(toggleBox.y+toggleBox.height/2-mapBox.y-mapBox.height/2)<3).toBeTruthy();
  expect(toggleBox&&mapBox&&mapBox.x>=toggleBox.x+toggleBox.width).toBeTruthy();
  await expect(toggle).not.toBeChecked();
 }
 await icon.click();
 await expect(cardStatus.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'})).toBeVisible();
 await cardStatus.getByRole('button',{name:'ปิดแผนที่',exact:true}).click();
 await expect(cardStatus.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'})).toHaveCount(0);
 tiles=0;
 if(kind==='COMPANY')await page.getByRole('button',{name:/เลือกรถบริษัท รถทดสอบรอบ/}).click();
 else await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 await expect(page.locator('[data-vehicle-detail]')).toBeVisible();
 await expect(page.getByRole('navigation',{name:'มุมมองรถ'})).not.toBeVisible();
 await expect(page.getByRole('region',{name:'การแชร์ตำแหน่งรถ'})).toHaveCount(0);
 await page.getByText('ตำแหน่งและประวัติ',{exact:true}).click();
 const owner=page.getByRole('region',{name:'การแชร์ตำแหน่งรถ'});
 if(kind==='PERSONAL'&&!withSwitch)await expect(owner.getByText('เปิดแชร์ตำแหน่งอยู่')).toBeVisible();
 if(kind==='PERSONAL'&&withSwitch)await expect(owner.getByText(/เปิดแชร์ตำแหน่ง|เชื่อมโทรศัพท์/)).toHaveCount(0);
 await owner.getByRole('button',{name:'ตำแหน่งรถ',exact:true}).click();
 const panel=owner.getByRole('region',{name:'ตำแหน่งรถ',exact:true});
 const map=panel.getByRole('img',{name:'แผนที่ถนนแสดงตำแหน่งรถล่าสุด'});
 const pin=map.locator('path[stroke-width="2"][fill-opacity="1"]');
 await expect(panel.getByText('แผนที่อัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่',{exact:false})).toBeVisible();
 await expect(panel.getByRole('alert')).toContainText('ยังไม่ได้รับตำแหน่งใหม่');
 await expect(pin).toHaveAttribute('fill','#a16207');
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample);
 await expect(panel.getByText('OpenStreetMap contributors')).toBeVisible();
 const markers=map.locator('.scc-position-history-point');
 const line=map.locator('.scc-position-history-line');
 await expect(markers).toHaveCount(2);
 await expect(line).toHaveAttribute('stroke-dasharray','6 6');
 const mapNode=await map.elementHandle();
 const initialPin=await pin.getAttribute('d');
 const readsAtFirst=reads;

 // Parked phone: a fresh fix updates time and freshness even if the pin does not move.
 stored.push(sampleRow(sample,latitude));
 sample=iso(Date.now()-100);
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample,{timeout:10500});
 await expect(markers).toHaveCount(3);
 await expect(pin).toHaveAttribute('fill','#047857');
 await expect(pin).toHaveAttribute('d',initialPin!);

 // Next accepted fix: update the existing map, not the page.
 stored.push(sampleRow(sample,latitude));
 latitude=15.701;
 sample=iso(Date.now()-100);
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample,{timeout:10500});
 await expect(pin).not.toHaveAttribute('d',initialPin!);
 expect(await mapNode!.evaluate(n=>n.isConnected)).toBe(true);
 expect(reads).toBeGreaterThanOrEqual(readsAtFirst+2);
 expect(watchReads).toBe(0);

 // The same open panel shows a separately authorized saved point, never a live label.
 await expect(markers).toHaveCount(4);
 // A four-point normal upload: show actual chronological samples in the browser,
 // while latest receipt metadata remains immediate. No API from the playback tick.
 const prior=Date.parse(sample),batch=[15,30,45,60].map((n,i)=>sampleRow(iso(prior+n*1000),15.701+(i+1)*0.0001));
 await page.clock.pauseAt(new Date(Date.now()+1000));
 stored.push(sampleRow(sample,latitude),...batch.slice(0,3));
 sample=batch[3].occurredAt;latitude=batch[3].latitude;
 await page.clock.fastForward(60_000);
 await expect(panel.locator('time').first()).toHaveAttribute('datetime',sample);
 await expect(markers).toHaveCount(5);
 const readsWhilePlaying=savedReads;
 await expect(panel.getByText('แผนที่กำลังแสดงพิกัดเวลา',{exact:false}).locator('time')).toHaveAttribute('datetime',batch[0].occurredAt);
 await page.clock.fastForward(15_000);
 await expect(markers).toHaveCount(6);
 await expect(panel.getByText('แผนที่กำลังแสดงพิกัดเวลา',{exact:false}).locator('time')).toHaveAttribute('datetime',batch[1].occurredAt);
 await page.clock.fastForward(15_000);
 await expect(markers).toHaveCount(7);
 await page.clock.fastForward(15_000);
 await expect(markers).toHaveCount(8);
 await expect(panel.getByRole('button',{name:'ดูจุดล่าสุด',exact:true})).toHaveCount(0);
 expect(savedReads).toBe(readsWhilePlaying);
 // Next upload: skip directly to the actual latest point, without a late timer rewinding.
 const queueBatch=()=>{
  const start=Date.parse(sample),lat=latitude;
  const extra=[15,30,45,60].map((n,i)=>sampleRow(iso(start+n*1000),lat+(i+1)*0.0001));
  stored.push(sampleRow(sample,latitude),...extra.slice(0,3));
  sample=extra[3].occurredAt;latitude=extra[3].latitude;
 };
 queueBatch();
 await page.clock.fastForward(60_000);
 await expect(markers).toHaveCount(9);
 await panel.getByRole('button',{name:'ดูจุดล่าสุด',exact:true}).click();
 await expect(markers).toHaveCount(12);
 await page.clock.fastForward(15_000);
 await expect(markers).toHaveCount(12);
 // Closing the map mid-batch cancels playback; reopening shows all known points.
 queueBatch();
 await page.clock.fastForward(60_000);
 await expect(markers).toHaveCount(13);
 await owner.getByRole('button',{name:'ตำแหน่งรถ',exact:true}).click();
 await expect(panel).toHaveCount(0);
 await page.clock.fastForward(15_000);
 await owner.getByRole('button',{name:'ตำแหน่งรถ',exact:true}).click();
 await expect(markers).toHaveCount(16);
 await expect(panel.getByRole('button',{name:'ดูจุดล่าสุด',exact:true})).toHaveCount(0);
 await page.clock.resume();
 await expect.poll(async()=>((await line.getAttribute('d'))??'').match(/M/g)?.length).toBe(2);
 await panel.getByRole('button',{name:'ดูเส้นทางทั้งเที่ยว'}).click();
 await expect(panel.getByRole('button',{name:'กลับไปที่ตำแหน่งรถ'})).toBeVisible();
 const historyReads=savedReads;
 sharing=false;
 const saved=owner.getByRole('region',{name:'ตำแหน่งล่าสุดที่บันทึกไว้'});
 await expect(saved.getByText(/ไม่ได้แชร์สด/)).toBeVisible({timeout:10500});
 await expect(panel).toHaveCount(0);
 await expect(saved.locator('time').first()).toHaveAttribute('datetime',sample);
 await expect(saved.getByRole('img').locator('path[fill="#a16207"][fill-opacity="1"]')).toHaveCount(1);
 expect(savedReads).toBe(historyReads+1);

 // Loss of authorization while fallback is visible must clear that fallback too.
 accessDenied=true;
 await expect(saved).toHaveCount(0,{timeout:10500});
 await expect(owner.getByRole('status')).toContainText(/ยังตรวจสอบสถานะ.*ไม่ได้/);
 expect(savedReads).toBe(historyReads+1);
});
