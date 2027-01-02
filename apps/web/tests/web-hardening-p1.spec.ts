import {test,expect,type Page} from '@playwright/test';
test.use({serviceWorkers:'block'});
const user='00000000-0000-4000-8000-000000000001',garageId='50000000-0000-4000-8000-000000000056',deviceId='00000000-0000-4000-8000-000000000011';
const first={id:'30000000-0000-4000-8000-000000000056',periodId:'40000000-0000-4000-8000-000000000056',nickname:'รถทดสอบ',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
const second={id:'30000000-0000-4000-8000-000000000057',periodId:'40000000-0000-4000-8000-000000000057',nickname:'รถอีกคัน',make:'Mitsubishi',model:'Triton',status:'ACTIVE'};
async function fixture(page:Page){
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:user,providers:['facebook']}}));
 await page.addInitScript(({owner})=>{
  const exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:owner,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:owner,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{owner:user});
}
test('home: failed or offline status is not a confirmed Stop; only earlier confirmed same car gets local Stop',async({page,isMobile,baseURL})=>{
 test.skip(!isMobile||process.env.VITE_SCC_HOME_SHARE_ENABLED!=='true','Android Home share build');
 await page.route('https://smartcarconnect.vercel.app/**',async r=>{const u=new URL(r.request().url());if(u.pathname.startsWith('/api/'))return r.fallback();return r.fulfill({response:await r.fetch({url:new URL(u.pathname+u.search,baseURL).href})});});
 await fixture(page);
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId,vehicles:[first,second],selectedVehicleId:first.id,privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 let mode:'ready'|'fail'|'timeout'|'denied'|'stopped'='ready',issues=0,settled=false;
 let releaseIssue:()=>void=()=>{};
 await page.route('**/api/b09/home-share/context',async r=>{
  const scope=r.request().postDataJSON();
  expect(scope).toEqual({kind:'PERSONAL',vehicleId:scope.vehicleId,periodId:scope.vehicleId===first.id?first.periodId:second.periodId,scopeId:garageId});
  if(scope.vehicleId===second.id)return r.fulfill({status:503,json:{status:'unavailable'}});
  if(mode==='timeout'){await new Promise(resolve=>setTimeout(resolve,9000));return r.abort().catch(()=>{});}
  if(mode==='fail'||mode==='denied')return r.fulfill({status:mode==='denied'?403:503,json:{status:'unavailable'}});
  return r.fulfill({json:{status:'ready',recipient:'owner fixture',deviceId,audienceOwnerId:null,sharingState:mode==='stopped'?'stopped':'sharing'}});
 });
 await page.route('**/api/b09/home-share/issue',async r=>{issues++;expect(r.request().postDataJSON()).toEqual({kind:'PERSONAL',vehicleId:first.id,periodId:first.periodId,scopeId:garageId,action:'stop',deviceId,audienceOwnerId:null,consent:false});await new Promise<void>(resolve=>{releaseIssue=resolve;});await r.fulfill({json:{status:'ready',requestId:'60000000-0000-4000-8000-000000000056'}}).catch(()=>{});settled=true;});
 await page.goto('https://smartcarconnect.vercel.app/');
 const sw=page.getByRole('switch',{name:'แชร์ตำแหน่ง Toyota Fortuner'}),other=page.getByRole('switch',{name:'แชร์ตำแหน่ง Mitsubishi Triton'});
 const card=page.getByRole('group',{name:'จัดการแชร์ Toyota Fortuner'}),otherCard=other.locator('..');
 await expect(sw).toHaveAttribute('aria-checked','true');await expect(other).toBeDisabled();
 await expect(otherCard.getByText('ตรวจสถานะล่าสุดไม่ได้',{exact:true})).toBeVisible();
 await expect(otherCard.getByRole('link',{name:'หยุดแชร์บนเครื่อง'})).toHaveCount(0);
 const refresh=()=>page.evaluate(()=>window.dispatchEvent(new Event('pageshow')));
 mode='timeout';await refresh();
 await expect(card.getByText(/ครั้งล่าสุดกำลังแชร์/)).toBeVisible({timeout:12000});
 await expect(sw).toHaveCount(0);
 await expect(card.getByRole('button')).toHaveCount(0);
 const stop=card.getByRole('link',{name:'หยุดแชร์บนเครื่อง'});
 await expect(stop).toHaveAttribute('href','https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+first.id+'&periodId='+first.periodId+'&scopeId='+garageId+'&action=stop');
 await expect(card.getByText('ยังยืนยันผลหยุดกับระบบไม่ได้')).toBeVisible();
 mode='ready';await refresh();await expect(sw).toBeEnabled();expect(issues).toBe(0);
 await page.evaluate(()=>Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>false}));await refresh();await expect(stop).toBeVisible();await expect(sw).toHaveCount(0);await expect(card.getByRole('link')).toHaveCount(1);
 await page.evaluate(()=>Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>true}));await refresh();await expect(sw).toBeEnabled();
 mode='fail';await refresh();await expect(stop).toBeVisible();
 mode='denied';await refresh();await expect(stop).toHaveCount(0);
 await expect(sw).toBeDisabled();await expect(card.getByText('ตรวจสถานะล่าสุดไม่ได้',{exact:true})).toBeVisible();
 mode='stopped';await refresh();await expect(sw).toBeEnabled();await expect(sw).toHaveAttribute('aria-checked','false');await expect(stop).toHaveCount(0);
 expect(issues).toBe(0);
 // A delayed command already initiated by the user cannot hand off after fresh rights denial.
 mode='ready';await refresh();await expect(sw).toHaveAttribute('aria-checked','true');await sw.click();await expect.poll(()=>issues).toBe(1);
 mode='denied';await refresh();await expect(sw).toBeDisabled();await expect(card.getByText('ตรวจสถานะล่าสุดไม่ได้',{exact:true})).toBeVisible();
 releaseIssue();await expect.poll(()=>settled).toBe(true);await expect(card.getByRole('link',{name:'เปิด SmartCarConnect บน Android'})).toHaveCount(0);await expect(stop).toHaveCount(0);await expect(page).toHaveURL('https://smartcarconnect.vercel.app/');
 await expect(card.getByRole('link')).toHaveCount(0);
});
test('home stop: one control, one command across manual handoff, pending and confirmation',async({page,isMobile,baseURL})=>{
 test.skip(!isMobile||process.env.VITE_SCC_HOME_SHARE_ENABLED!=='true','Android Home share build');
 await page.route('https://smartcarconnect.vercel.app/**',async r=>{const u=new URL(r.request().url());if(u.pathname.startsWith('/api/'))return r.fallback();return r.fulfill({response:await r.fetch({url:new URL(u.pathname+u.search,baseURL).href})});});
 await fixture(page);
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId,vehicles:[first],selectedVehicleId:first.id,privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 let state='sharing',issues=0;
 await page.route('**/api/b09/home-share/context',r=>r.fulfill({json:{status:'ready',recipient:'owner fixture',deviceId,audienceOwnerId:null,sharingState:state}}));
 const id='60000000-0000-4000-8000-000000000056';
 await page.route('**/api/b09/home-share/issue',r=>{
  issues++;expect(r.request().postDataJSON()).toMatchObject({action:'stop',consent:false,vehicleId:first.id,deviceId});
  return r.fulfill({json:{status:'ready',requestId:id}});
 });
 await page.goto('https://smartcarconnect.vercel.app/');
 const card=page.getByRole('group',{name:'จัดการแชร์ Toyota Fortuner'}),toggle=card.getByRole('switch');
 await expect(toggle).toBeChecked();await expect(toggle).toHaveText('หยุดแชร์');
 await toggle.click();await expect(toggle).toBeDisabled();
 await expect(card.getByText('ยืนยันและแชร์')).toHaveCount(0);
 await expect(card.getByRole('link',{name:'เปิด SmartCarConnect บน Android'})).toHaveCount(0);
 const fallback=card.getByRole('link',{name:'เปิดแอปเพื่อหยุดแชร์'});
 await expect(fallback).toBeVisible();await expect(toggle).toHaveCount(0);
 expect(await fallback.getAttribute('href')).toContain('#home='+id);
 await fallback.evaluate(el=>el.addEventListener('click',e=>e.preventDefault()));
 await fallback.click();await fallback.click();expect(issues).toBe(1);
 state='stopped';await page.evaluate(()=>window.dispatchEvent(new Event('pageshow')));
 await expect(toggle).toBeEnabled();await expect(toggle).not.toBeChecked();await expect(fallback).toHaveCount(0);expect(issues).toBe(1);
});
test('garage offline submission race preserves mounted drafts and retries exactly once after connection returns',async({page})=>{
 await fixture(page);
 const cars=[{...first}];let selected:string|null=null,carWrites=0,privateReads=0,privateWrites=0;
 const snapshot=()=>({status:'ready',garageId,vehicles:cars,selectedVehicleId:selected,privateAvailable:true,catalog:{makes:[],models:[],variants:[]}});
 await page.route('**/api/garage',r=>r.fulfill({json:snapshot()}));
 await page.route('**/api/garage/vehicles/*',r=>{
  const {vehicleId,details}=r.request().postDataJSON();const action=r.request().url().split('/').at(-1);
  if(action==='edit'){carWrites++;Object.assign(cars[0],details);}selected=vehicleId;return r.fulfill({json:snapshot()});
 });
 await page.route('**/api/garage/identifiers/*',r=>{
  const action=r.request().url().split('/').at(-1);
  if(action==='read')privateReads++;else privateWrites++;
  return r.fulfill({json:{status:'ready',registration:null,vin:null}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'เลือกรถ Toyota Fortuner'}).click();
 await page.getByText('ข้อมูลและการจัดการรถ',{exact:true}).click();await page.getByRole('button',{name:'ข้อมูลรถ',exact:true}).click();
 await page.getByRole('button',{name:'แก้ไข',exact:true}).click();
 await page.getByLabel('ชื่อรถ').fill('fixture edited');
 // Connectivity changed before the browser offline event/admission teardown.
 const online=(value:boolean)=>page.evaluate(v=>Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>v}),value);
 await online(false);await page.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();
 await expect(page.getByText(/ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ตแล้วกดบันทึกอีกครั้ง/)).toBeVisible();
 await expect(page.getByLabel('ชื่อรถ')).toHaveValue('fixture edited');expect(carWrites).toBe(0);
 await online(true);await page.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();await expect(page.getByRole('region',{name:'ข้อมูลรถ'})).toBeVisible();expect(carWrites).toBe(1);
 await online(false);await page.getByRole('button',{name:'ข้อมูลส่วนตัว'}).click();await expect(page.getByText(/เปิดข้อมูลส่วนตัวอีกครั้ง/)).toBeVisible();expect(privateReads).toBe(0);
 await online(true);await page.getByRole('button',{name:'ข้อมูลส่วนตัว'}).click();await page.getByLabel('ทะเบียนรถ').fill('TEST-123');expect(privateReads).toBe(1);
 await online(false);await page.getByRole('button',{name:'บันทึกข้อมูลส่วนตัว'}).click();await expect(page.getByText(/ออฟไลน์ กรุณาเชื่อมต่ออินเทอร์เน็ตแล้วกดบันทึกอีกครั้ง/)).toBeVisible();await expect(page.getByLabel('ทะเบียนรถ')).toHaveValue('TEST-123');expect(privateWrites).toBe(0);
 await online(true);await page.getByRole('button',{name:'บันทึกข้อมูลส่วนตัว'}).click();await expect(page.getByText('บันทึกข้อมูลส่วนตัวแล้ว')).toBeVisible();expect(privateWrites).toBe(1);
});