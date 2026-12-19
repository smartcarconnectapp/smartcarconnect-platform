import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {chromium,devices,expect} from '@playwright/test';
import {build} from 'vite';

const browserPath=process.env.SCC_B09_BROWSER;
assert.ok(browserPath,'Set SCC_B09_BROWSER to an already installed Chromium binary');
const root=process.cwd();
const out=await mkdtemp(path.join(tmpdir(),'scc-location-web-'));
const entry='tests/b09-location-fixture/index.html';
const u=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const [vehicle,period,garage,org,use,trial]=[101,102,103,104,105,106].map(u);
const origin='https://smartcarconnect-platform.vercel.app';
const wrong='https://smartcarconnect.vercel.app';
const api='/api/b09/owner-trial/';
const installApi='/api/b09/owner-install/';
const launch='https://smartcarconnect-platform.onrender.com/b09/owner-open';
const state='A'.repeat(43),challenge='a'.repeat(64),idOrigin='https://dlgqnjsyseshrsetdvte.supabase.co';
let browser;
const mode=process.env.SCC_B09_LOCATION_MODE??'trial';
assert.ok(['trial','install','both','closed'].includes(mode));
process.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED=mode==='trial'||mode==='both'?'true':'false';
process.env.VITE_SCC_B09_OWNER_INSTALL_ENABLED=mode==='install'||mode==='both'?'true':'false';
try{
 await build({root,envFile:false,logLevel:'error',build:{outDir:out,emptyOutDir:true,rollupOptions:{input:path.resolve(root,entry)}}});
 browser=await chromium.launch({executablePath:browserPath,headless:true,args:['--disable-background-networking','--no-first-run']});
 async function flow({screen='personal',role='OWNER',site=origin,setup=false,invalid=false,installAuthorized=true,installAvailable=true},run) {
  const context=await browser.newContext({...devices['Pixel 7'],acceptDownloads:true,serviceWorkers:'block'});
  const page=await context.newPage();page.setDefaultTimeout(6000);
  const errors=[],calls=[],installCalls=[],externals=[];
  let sharingState='not_started',phoneLinked=false,denied=false,apkAvailable=false,selectedVehicleId=setup?vehicle:null;
  let latest=null,deliveryHealth=null;
  page.on('pageerror',e=>errors.push(e.message));
  const controls={
   set(value){if(Object.hasOwn(value,'deliveryHealth'))deliveryHealth=value.deliveryHealth;if(Object.hasOwn(value,'latest'))latest=value.latest;if(Object.hasOwn(value,'sharingState'))sharingState=value.sharingState;
    if(Object.hasOwn(value,'phoneLinked'))phoneLinked=value.phoneLinked;if(Object.hasOwn(value,'denied'))denied=value.denied;
    if(Object.hasOwn(value,'apkAvailable'))apkAvailable=value.apkAvailable;},
   calls,installCalls,externals
  };
  if(setup)await context.addInitScript(()=>{
   const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
   const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
   localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
  });
  await context.route('**/*',async route=>{
   const url=new URL(route.request().url());
   if(url.origin===idOrigin&&setup)return route.abort(); // never reach Supabase
   if(url.origin+url.pathname===launch&&url.search==='')return route.fulfill({contentType:'text/html',body:'<p>Android App Link fallback</p>'});
   if(url.origin!==site){externals.push(url.href);return route.abort();}
   if(!url.pathname.startsWith('/api/')){
    const name=url.pathname==='/'?entry:url.pathname.slice(1);
    if(name!=='favicon.ico'&&!name.startsWith('assets/')&&name!==entry)return route.fulfill({status:404});
    try{return route.fulfill({body:await readFile(path.join(out,name)),contentType:name.endsWith('html')?'text/html':name.endsWith('.js')?'text/javascript':name.endsWith('.css')?'text/css':'application/octet-stream'});}
    catch{return route.fulfill({status:404});}
   }
   const body=route.request().postDataJSON();
   let data={};
   if(url.pathname.startsWith(installApi)){
    assert.equal(route.request().headers().authorization,'Bearer fixture-only');
    assert.equal(route.request().method(),'POST');
    const expected=screen==='fleet'?{kind:'COMPANY',organizationId:org,vehicleId:vehicle,periodId:period,fleetUseId:use}:
      {kind:'PERSONAL',scopeId:garage,vehicleId:vehicle,periodId:period};
    assert.deepEqual(body,{scope:expected});
    const action=url.pathname.slice(installApi.length);
    installCalls.push({action,body});
    if(!installAuthorized)return route.fulfill({status:403,json:{status:'denied'}});
    if(action==='status')data={apkAvailable:installAvailable};
    else if(action==='apk'){
     assert.equal(installAvailable,true);
     return route.fulfill({contentType:'application/vnd.android.package-archive',body:'synthetic-closed-install-fixture',headers:{'cache-control':'private, no-store'}});
    }else assert.fail('Unknown install action '+action);
   }else if(url.pathname.startsWith(api)){
    assert.match(route.request().headers().authorization,setup?/^Bearer [A-Za-z0-9._-]+\.fixture$/:/^Bearer fixture-only$/);
    assert.equal(route.request().method(),'POST');
    const action=url.pathname.slice(api.length);
    calls.push({action,body});
    if(denied)return route.fulfill({status:403,json:{status:'denied'}});
    if(action==='vehicles'){
     assert.deepEqual(body,{});
     const base={trialId:trial,vehicleId:vehicle,periodId:period,vehicle:'Tritron ทดสอบ',scope:'พื้นที่ทดสอบ',endsAt:new Date(Date.now()+30*60_000).toISOString()};
     data={vehicles:[
      {...base,scopeKind:'PERSONAL',scopeId:garage,trialId:screen==='fleet'?u(119):trial},
      {...base,scopeKind:'COMPANY',scopeId:u(200),organizationId:org,fleetUseId:use,trialId:screen==='fleet'?trial:u(118)},
      {...base,scopeKind:'COMPANY',scopeId:u(202),organizationId:u(203),fleetUseId:u(204),trialId:u(115)}
     ]};
    }else if(action==='latest'){
     assert.deepEqual(body,{trialId:trial});data={latest,sharingState,phoneLinked,apkAvailable,deliveryHealth};
    }else if(action==='authorize'){
     assert.deepEqual(body,{trialId:trial,deviceChallenge:challenge,confirmPhone:true});
     data={grant:'b09g.'+u(111)+'.'+trial+'.'+'x'.repeat(43)};
    }else if(action==='apk'){
     assert.deepEqual(body,{trialId:trial});
     return route.fulfill({contentType:'application/vnd.android.package-archive',body:'synthetic-fixture-not-an-apk'});
    }else{assert.fail('Unknown B09 action '+action);}
   } else if(url.pathname==='/api/identity/config'){
    return route.fulfill({json:{url:idOrigin,publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}});
   } else if(url.pathname==='/api/identity/session'){
    return route.fulfill({json:{status:'active',accountId:u(120),providers:['facebook']}});
   } else if(url.pathname==='/api/admin/team'){return route.fulfill({status:403,json:{status:'denied'}});}
   else if(url.pathname==='/api/partners/workspace')data={workspaces:[]};
   else if(url.pathname==='/api/fleet/workspace'){
    if(body?.action==='workspaces')data={workspaces:[{id:org,name:'บริษัททดสอบ',role,state:'ACTIVE'}]};
    else if(body?.action==='vehicles')data={vehicles:[{id:vehicle,periodId:period,fleetUseId:use,vehicleOwner:true,nickname:'รถทดสอบ'}],role};
    else if(body?.action==='listVehicleUses')data={eligibleVehicles:[],linkedVehicles:[]};
    else data={items:[]};
   } else if(url.pathname==='/api/garage'||url.pathname==='/api/garage/vehicles/select'){
    if(body?.vehicleId)selectedVehicleId=body.vehicleId;
    data={garageId:garage,selectedVehicleId,vehicles:[{id:vehicle,periodId:period,status:'ACTIVE',make:'Mitsubishi',model:'Tritron ทดสอบ'}]};
   } else if(url.pathname==='/api/family')data={incoming:[],shared:[],outgoing:[]};
   else if(url.pathname==='/api/usage/list')data={vehicleId:vehicle,periodId:period,latestActual:null,latestEstimate:null,odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100};
   else data={vehicleId:vehicle,periodId:period,list:[],items:[],entries:[],documents:[]};
   return route.fulfill({json:{status:'ready',...data}});
  });
  try{
   const ownerHash='#b09-owner?challenge='+challenge+'&state='+state+'&trial='+(invalid?u(150):trial);
   await page.goto(site+'/?area='+(setup?'app':screen)+(setup?ownerHash:''));
   if(setup){await run(page,controls);assert.deepEqual(errors,[]);assert.deepEqual(externals,[]);return;}
   const car=page.getByRole('button',{name:screen==='fleet'?'เลือกรถบริษัท รถทดสอบ':'เลือกรถ Mitsubishi Tritron ทดสอบ'});
   await expect(car).toBeVisible();
   assert.equal(calls.length,0,'No GPS request before entering a vehicle');
   assert.equal(installCalls.length,0,'No install request before entering a vehicle');
   await car.click();
   await run(page,controls);
   assert.deepEqual(errors,[]);
   assert.deepEqual(externals,[],'No external requests without explicit navigation');
  }catch(error){console.error('Synthetic fixture state:',screen,setup,role,errors,await page.locator('body').innerText());throw error;}finally{await context.close();}
 }
 async function openGps(page,ctl){
  const icon=page.getByRole('button',{name:'เมนู GPS',exact:true});
  await expect(icon).toBeVisible();
  await expect(icon).toHaveAttribute('aria-expanded','false');
  await expect(page.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'})).toHaveCount(0);
  assert.equal(ctl.calls.length,0,'No tracking query until opening GPS');
  assert.equal(ctl.installCalls.length,0,'No install query until opening GPS');
  const target=await icon.boundingBox();
  assert.ok(target&&target.width>=42&&target.height>=42&&target.width<=48,'Small icon with a usable mobile target');
  await icon.click();
  await expect(icon).toHaveAttribute('aria-expanded','true');
  return icon;
 }
 if(mode==='install'||mode==='both'){
  for(const screen of ['personal','fleet']){
   await flow({screen},async(page,ctl)=>{
    const gpsIcon=await openGps(page,ctl);
    const install=page.getByRole('region',{name:'ติดตั้ง SmartCarConnect บน Android'});
    const gps=page.getByRole('region',{name:'ตำแหน่งจากมือถือ'});
    await expect(install).toBeVisible();
    // Native installer is only available as an authenticated explicit action on the vehicle page.
    await expect(install.getByRole('link')).toHaveCount(0);
    expect(ctl.installCalls.map(c=>c.action)).toEqual(['status']);
    if(mode==='install'){
     await expect(gps).toHaveCount(0);
     await expect(page.getByRole('link',{name:/เริ่มงาน|หยุดงาน|เชื่อมโทรศัพท์/})).toHaveCount(0);
     expect(ctl.calls).toEqual([]);
    }else{
     await expect(gps.getByRole('link',{name:'เชื่อมโทรศัพท์'})).toBeVisible();
     await expect(gps.getByText('ติดตั้งแอปครั้งแรก')).toHaveCount(0);
    }
    if(screen==='personal')await page.getByRole('button',{name:'เลขไมล์ล่าสุดและประวัติเลขไมล์'}).click();
    else await page.getByRole('button',{name:'บันทึกการใช้งานรถ',exact:true}).click();
    await expect(install).toBeVisible();
    await expect(gpsIcon).toHaveAttribute('aria-expanded','true');
    const receipt=page.waitForEvent('download');
    await install.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'}).click();
    assert.equal((await receipt).suggestedFilename(),'SmartCarConnect-Android.apk');
    expect(ctl.installCalls.map(c=>c.action)).toEqual(['status','apk']);
    if(mode==='install')expect(ctl.calls).toEqual([]);
    await gpsIcon.click();
    await expect(gpsIcon).toHaveAttribute('aria-expanded','false');
    await expect(install).toHaveCount(0);
   });
  }
  await flow({installAuthorized:false},async(page,ctl)=>{
   await openGps(page,ctl);
   await expect(page.getByText('ยังไม่มีตัวเลือกติดตั้ง GPS สำหรับรถคันนี้')).toBeVisible();
   await expect.poll(()=>ctl.installCalls.length).toBe(1);
   await expect(page.getByRole('region',{name:'ติดตั้ง SmartCarConnect บน Android'})).toHaveCount(0);
   await expect(page.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'})).toHaveCount(0);
  });
  await flow({installAvailable:false},async(page,ctl)=>{
   await openGps(page,ctl);
   await expect(page.getByText('ยังไม่มีไฟล์ติดตั้งพร้อมดาวน์โหลดจากหน้ารถนี้')).toBeVisible();
   await expect(page.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'})).toHaveCount(0);
   expect(ctl.installCalls.map(c=>c.action)).toEqual(['status']);
  });
  for(const input of [{screen:'fleet',role:'DRIVER'},{site:wrong}]){
   await flow(input,async(page,ctl)=>{
    await expect(page.getByRole('button',{name:'เมนู GPS',exact:true})).toHaveCount(0);
    await expect(page.getByRole('region',{name:'ติดตั้ง SmartCarConnect บน Android'})).toHaveCount(0);
    assert.equal(ctl.installCalls.length,0);
    assert.equal(ctl.calls.length,0);
   });
  }
  console.log('B09_OWNER_APK_AUTHORIZED_SMOKE_OK '+mode);
 }else if(mode==='closed'){
  await flow({},async(page,ctl)=>{
   await expect(page.getByRole('button',{name:'เมนู GPS',exact:true})).toHaveCount(0);
   await expect(page.getByRole('region',{name:'ติดตั้ง SmartCarConnect บน Android'})).toHaveCount(0);
   await expect(page.getByRole('region',{name:'ตำแหน่งจากมือถือ'})).toHaveCount(0);
   assert.equal(ctl.installCalls.length,0);
   assert.equal(ctl.calls.length,0);
  });
  console.log('B09_ALL_GATES_CLOSED_SMOKE_OK');
 }else{
 for(const screen of ['personal','fleet']){
  await flow({screen},async(page,ctl)=>{
   await openGps(page,ctl);
   const card=page.getByRole('region',{name:'ตำแหน่งจากมือถือ'});
   await expect(card.getByText('ยังไม่ได้รับตำแหน่งจากมือถือ')).toBeVisible();
   await expect(card.getByRole('link',{name:'เชื่อมโทรศัพท์'})).toHaveAttribute('href',launch+'#action=setup&trial='+trial);
   // Start/Stop stay reachable in actual data-entry views, including a dirty unsaved record.
   if(screen==='personal'){
    await page.getByRole('button',{name:'เลขไมล์ล่าสุดและประวัติเลขไมล์'}).click();
   }else{await page.getByRole('button',{name:'บันทึกการใช้งานรถ',exact:true}).click();await page.getByRole('region',{name:'บันทึกข้อมูลรถบริษัท'}).locator('select').first().selectOption('odometer');}
   const field=page.getByLabel(screen==='personal'?'เลขไมล์ (กม.)':'เลขไมล์',{exact:true});
   await field.fill('92345');
   const connect=card.getByRole('link',{name:'เชื่อมโทรศัพท์'});
   const popupWait=page.waitForEvent('popup');
   await connect.click();
   const popup=await popupWait;
   await expect(popup.getByText('Android App Link fallback')).toBeVisible();
   assert.equal(popup.url(),launch+'#action=setup&trial='+trial);
   assert.equal(await popup.evaluate(()=>window.opener===null),true);
   await popup.close();
   await expect(field).toHaveValue('92345');
   await card.getByText('ติดตั้งแอปครั้งแรก').click();
   await expect(card.getByText('ยังไม่มีไฟล์ติดตั้งพร้อมดาวน์โหลดจากหน้ารถนี้')).toBeVisible();
   ctl.set({sharingState:'sharing',phoneLinked:true,apkAvailable:true,deliveryHealth:{state:'stale',lastFreshAt:null},latest:{occurredAt:new Date(Date.now()-480_000).toISOString(),latitude:13.12345,longitude:100.12345,accuracyMeters:19}});
   await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
   await expect(card.getByRole('alert')).toContainText('ยังไม่ได้รับตำแหน่งจากโทรศัพท์');
   await expect(card.getByText('ความแม่นยำประมาณ 19 ม.')).toBeVisible();
   await expect(card.getByRole('switch',{name:'แชร์ตำแหน่ง'})).toHaveAttribute('aria-checked','true');
   assert.ok((await card.getByRole('switch').getAttribute('href')).startsWith(launch+'#action=stop&trial='+trial+'&request='));
   await expect(card.getByText('เป็นพิกัดที่มือถือส่งล่าสุด ไม่ยืนยันตำแหน่งปัจจุบันของรถ')).toBeVisible();
   page.once('dialog',d=>d.dismiss());
   await card.getByRole('button',{name:'เปิดใน Google Maps'}).click();
   // The confirmed path uses the authenticated same-origin POST and never installs.
   await card.getByText('ติดตั้งแอปครั้งแรก').click();
   const download=page.waitForEvent('download');
   await card.getByRole('button',{name:'ดาวน์โหลดแอป SmartCarConnect สำหรับ Android'}).click();
   assert.equal((await download).suggestedFilename(),'SmartCarConnect-Android.apk');
   ctl.set({sharingState:'stopped',deliveryHealth:{state:'off',lastFreshAt:null}});
   await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
   await expect(card.getByText('หยุดแชร์ตำแหน่งแล้ว')).toBeVisible();
   await expect(card.getByRole('switch',{name:'แชร์ตำแหน่ง'})).toHaveAttribute('aria-checked','false');
   assert.ok((await card.getByRole('switch').getAttribute('href')).startsWith(launch+'#action=start&trial='+trial+'&request='));
   ctl.set({denied:true});
   await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
   await expect(card.getByText(/ดูตำแหน่งไม่ได้/)).toBeVisible();
   await expect(card.getByText('13.12345, 100.12345')).toHaveCount(0);
  });
 }
 await flow({screen:'fleet',role:'DRIVER'},async(page,ctl)=>{
  await expect(page.getByRole('region',{name:'ตำแหน่งจากมือถือ'})).toHaveCount(0);
  assert.equal(ctl.calls.length,0);
 });
 await flow({site:wrong},async(page,ctl)=>{
  await expect(page.getByRole('region',{name:'ตำแหน่งจากมือถือ'})).toHaveCount(0);
  assert.equal(ctl.calls.length,0);
 });
 for(const screen of ['personal','fleet']){
  await flow({screen,setup:true},async(page,ctl)=>{
   const card=page.getByRole('region',{name:'ตำแหน่งจากมือถือ'});
   const approve=card.getByRole('button',{name:'ยืนยันเชื่อมโทรศัพท์เครื่องนี้',exact:true});
   await expect(approve).toBeVisible();
   assert.equal(await page.evaluate(()=>location.hash),'');
   await expect(page.getByRole('combobox',{name:'เลือกรถ',exact:true})).toHaveCount(0);
   assert.ok(!ctl.calls.some(c=>c.action==='authorize'),'Opening challenge never grants permission');
   await approve.click();
   const callback=card.getByRole('link',{name:'เชื่อมต่อบนโทรศัพท์เครื่องนี้'});
   await expect(callback).toBeVisible();
   const url=new URL((await callback.getAttribute('href')));
   assert.equal(url.origin+url.pathname,'https://smartcarconnect-platform.onrender.com/b09/owner-return');
   assert.equal(url.search,'');
   assert.deepEqual([...new URLSearchParams(url.hash.slice(1)).keys()],['grant','state']);
   assert.deepEqual(ctl.calls.filter(c=>c.action==='authorize').map(c=>c.body),[{trialId:trial,deviceChallenge:challenge,confirmPhone:true}]);
  });
 }
 await flow({setup:true,invalid:true},async(page,ctl)=>{
  await expect(page.getByText(/ไม่พบสิทธิ์เชื่อมโทรศัพท์กับรถคันนี้/)).toBeVisible();
  await expect(page.getByRole('button',{name:'ยืนยันเชื่อมโทรศัพท์เครื่องนี้'})).toHaveCount(0);
  assert.ok(!ctl.calls.some(c=>c.action==='authorize'));
 });
 console.log('B09_LOCATION_OWNER_SAME_FORMS_CONFIRMED_SETUP_PRIVACY_SMOKE_OK');
 }
} finally {await browser?.close();await rm(out,{recursive:true,force:true});}
