import {test,expect,type Page} from '@playwright/test';
test.use({serviceWorkers:'block'});
const authOrigin='https://dlgqnjsyseshrsetdvte.supabase.co';
const account='00000000-0000-4000-8000-000000000001',fleet='00000000-0000-4000-8000-000000000121',provider='00000000-0000-4000-8000-000000000122';
async function fixture(page:Page,chosen?:string){
 let garages=0,mutations=0;
 await page.route('**/api/**',r=>{if(r.request().method()==='POST'&&r.request().postDataJSON()?.action==='draft')mutations++;return r.fulfill({status:404,json:{status:'unavailable'}});});
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:authOrigin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route(authOrigin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:['google']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/garage',r=>{garages++;return r.fulfill({json:{status:'ready',garageId:null,vehicles:[],selectedVehicleId:null,privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}});});
 await page.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.addInitScript(({id,key})=>{if(sessionStorage.getItem('p4-fixture-initialized'))return;sessionStorage.setItem('p4-fixture-initialized','1');const exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));if(key)sessionStorage.setItem('scc-front-context-v1',JSON.stringify({account:id,key}));},{id:account,key:chosen??null});
 return {get garages(){return garages;},get mutations(){return mutations;}};
}
test('a failed previously selected company does not open personal garage; retry and explicit personal selection',async({page})=>{
 const f=await fixture(page,'fleet:'+fleet);let mode:'fail'|'missing'='fail',calls=0;
 await page.route('**/api/fleet/workspace',r=>{if(r.request().postDataJSON().action==='workspaces'){calls++;if(mode==='fail')return r.fulfill({status:503,json:{status:'unavailable'}});}return r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}});});
 await page.goto('/');const box=page.getByRole('region',{name:'สถานะพื้นที่ใช้งานเดิม'});await expect(box.getByText('ยังตรวจสอบพื้นที่เดิมไม่ได้')).toBeVisible();expect(f.garages).toBe(0);
 mode='missing';const before=calls;await box.getByRole('button',{name:'ตรวจสอบพื้นที่เดิมอีกครั้ง'}).click();await expect(box.getByText('ไม่พบสิทธิ์พื้นที่เดิม')).toBeVisible();expect(calls).toBeGreaterThan(before);expect(f.garages).toBe(0);
 await box.getByRole('button',{name:'กลับรถส่วนตัว'}).click();await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();expect(f.garages).toBeGreaterThan(0);expect(f.mutations).toBe(0);
});
test('customer workspace read failure stays in selected workspace; retry exact filter with no write',async({page})=>{
 const f=await fixture(page,'partner:'+provider);let failed=true;const calls:Record<string,unknown>[]=[];
 await page.route('**/api/partners/workspace',r=>{const p=r.request().postDataJSON();if(p.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:[{id:provider,name:'สถานบริการจำลอง'}]}});if(p.action==='customerRows'){calls.push(p);if(failed)return r.fulfill({status:503,json:{status:'unavailable'}});return r.fulfill({json:{status:'ready',rows:[{key:'I:fixture',id:'fixture',kind:'INTAKE',state:'DRAFT',vehicleName:'รถจำลอง',ownerName:'ลูกค้าจำลอง',tax:null,compulsory:null,insurance:null}],today:'2026-12-25',next:null}});}return r.fulfill({json:{status:'ready',grants:[]}});});
 await page.goto('/');const box=page.getByRole('region',{name:'รถลูกค้า',exact:true});await expect(box.getByText('ยังโหลดรายการรถลูกค้าไม่ได้ ไม่ได้หมายความว่าไม่มีรถ')).toBeVisible();expect(f.garages).toBe(0);
 failed=false;await box.getByRole('button',{name:'โหลดรายการรถลูกค้าอีกครั้ง'}).click();await expect(box.getByRole('button',{name:'รถจำลอง'})).toBeVisible();expect(calls.length).toBeGreaterThanOrEqual(2);expect(calls.at(-1)).toEqual(calls.at(-2));expect(f.mutations).toBe(0);
 expect(await box.getByLabel('ระยะวันครบกำหนด').evaluate(e=>Boolean(e.compareDocumentPosition(document.querySelector('[aria-label="ค้นหารถลูกค้า"]')!)&Node.DOCUMENT_POSITION_FOLLOWING))).toBe(true);
});
test('failed lazy chunk offers guarded explicit reload rather than a hidden loop or automatic write',async({page})=>{
 const f=await fixture(page);let fail=true,navs=0;page.on('framenavigated',frame=>{if(frame===page.mainFrame())navs++;});await page.route('**/assets/garage-*.js',r=>fail?r.abort():r.continue());await page.goto('/');
 const alert=page.getByRole('alert').filter({hasText:'ยังเปิดส่วนนี้ไม่ได้'});await expect(alert).toBeVisible();const count=navs;
 await page.evaluate(()=>Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>false}));await alert.getByRole('button',{name:'เปิดแอปใหม่'}).click();await expect(alert.getByText(/ยังเปิดใหม่ไม่ได้/)).toBeVisible();expect(navs).toBe(count);
 await page.evaluate(()=>Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>true}));fail=false;await alert.getByRole('button',{name:'เปิดแอปใหม่'}).click();await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible({timeout:15000});expect(navs).toBeGreaterThan(count);expect(f.mutations).toBe(0);
});
test('logged in health failure shows a read-only recovery action and restores without reloading',async({page})=>{
 const f=await fixture(page);let ready=false,calls=0;await page.route('**/api/health/ready',r=>{calls++;return r.fulfill({status:ready?200:503,json:{status:ready?'ready':'unavailable',revision:'fixture'}});});
 await page.goto('/');const box=page.getByRole('region',{name:'การเชื่อมต่อระบบ'});await expect(box).toBeVisible();await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();ready=true;const before=calls;await box.getByRole('button',{name:'ตรวจสอบการเชื่อมต่ออีกครั้ง'}).click();await expect(box).toHaveCount(0);expect(calls).toBeGreaterThan(before);expect(f.mutations).toBe(0);
});

test('customer read times out, unlocks retry and never automatically repeats a request',async({page})=>{
 const f=await fixture(page,'partner:'+provider);await page.clock.install();let calls=0,release:()=>void=()=>{};
 await page.route('**/api/partners/workspace',async r=>{const p=r.request().postDataJSON();if(p.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:[{id:provider,name:'สถานบริการจำลอง'}]}});if(p.action==='customerRows'){calls++;if(calls===1){await new Promise<void>(resolve=>release=resolve);return r.abort().catch(()=>{});}return r.fulfill({json:{status:'ready',rows:[],today:'2026-12-25',next:null}});}return r.fulfill({json:{status:'ready',grants:[]}});});
 try{await page.goto('/');const box=page.getByRole('region',{name:'รถลูกค้า',exact:true});await expect.poll(()=>calls).toBe(1);await page.clock.fastForward(16_000);await expect(box.getByText('ระบบยังไม่ตอบกลับ กรุณาตรวจผลรายการเดิมก่อนลองใหม่')).toBeVisible();expect(calls).toBe(1);release();const retry=box.getByRole('button',{name:'โหลดรายการรถลูกค้าอีกครั้ง'});await expect(retry).toBeEnabled();await retry.click();await expect.poll(()=>calls).toBe(2);await expect(retry).toHaveCount(0);expect(f.mutations).toBe(0);}finally{release();}
});

test('busy probe respects Retry-After, recovers automatically and does not replay a mutation',async({page})=>{
 const f=await fixture(page);const times:number[]=[];
 let navigations=0;
 page.on('framenavigated',frame=>{if(frame===page.mainFrame())navigations++;});
 await page.route('**/api/health/ready',async r=>{
  expect(r.request().method()).toBe('GET');times.push(Date.now());
  if(times.length===1)return r.fulfill({status:503,headers:{'Retry-After':'2'},json:{error:'temporarily_busy'}});
  return r.fulfill({json:{status:'ready',revision:'recovered'}});
 });
 await page.goto('/');
 const banner=page.getByRole('region',{name:'การเชื่อมต่อระบบ'});
 await expect(banner.getByRole('status')).toContainText('กำลังตรวจการเชื่อมต่ออีกครั้ง');
 const initial=navigations;
 await expect.poll(()=>times.length,{timeout:8000}).toBe(2);
 await expect(banner).toHaveCount(0);
 expect(times[1]-times[0]).toBeGreaterThanOrEqual(1950);
 expect(navigations).toBe(initial);expect(f.mutations).toBe(0);
});
