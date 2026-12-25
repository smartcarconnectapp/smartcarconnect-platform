import {test,expect} from '@playwright/test';

test('quick guide opens the existing home-screen icon instructions',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 await page.goto('/');
 const launcher=page.getByRole('button',{name:'ⓘ วิธีใช้งาน'});
 await expect(launcher).toBeVisible();
 await expect(page.getByText('DEV',{exact:true})).toHaveCount(0);
 const guideResources=()=>page.evaluate(()=>performance.getEntriesByType('resource').filter(r=>/assets\/quick-guide-.*\.js$/.test(r.name)).length);
 expect(await guideResources()).toBe(0);
 await launcher.click();
 await expect(page.getByRole('dialog',{name:'วิธีใช้งาน SmartCarConnect'})).toBeVisible();
 expect(await guideResources()).toBeGreaterThan(0);
 await page.getByRole('dialog').getByRole('button',{name:/^สร้างไอคอนที่หน้าจอ/}).click();
 await expect(page.getByText(/iPhone ใช้เมนูแชร์/)).toBeVisible();
 await page.getByRole('button',{name:'เปิดคำแนะนำสร้างไอคอน'}).click();
 await expect(page.getByRole('dialog')).toHaveCount(0);
 await expect(page.getByRole('region',{name:'สร้างไอคอน SmartCarConnect'})).toContainText('เพิ่มเว็บแอป');
});

test('quick guide opens the selected vehicle form without changing vehicle or writing data',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({status:200,json:{status:'active',accountId:'fixture',providers:['facebook']}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const vehicleId='vehicle-1',periodId='period-1';
 const car={id:vehicleId,periodId,status:'ACTIVE',nickname:null,make:'Toyota',model:'Fortuner',variant:null,engine:'ดีเซล',transmission:'อัตโนมัติ',drivetrain:'2WD',makeId:'make-toyota',modelId:'model-fortuner',variantId:null,catalogMake:'Toyota',catalogModel:'Fortuner',catalogVariant:null,vehicleType:'SUV',modelYear:2008};
 const catalog={makes:[{id:'make-toyota',name:'Toyota'}],models:[{id:'model-fortuner',makeId:'make-toyota',name:'Fortuner'}],variants:[]};
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicleId,vehicles:[car],privateAvailable:false,catalog}}));
 let selectionWrites=0,usageWrites=0;
 await page.route('**/api/garage/vehicles/*',async r=>{if(r.request().url().endsWith('/select'))selectionWrites++;await r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicleId,vehicles:[car],privateAvailable:false,catalog}});});
 await page.route('**/api/usage/list',r=>r.fulfill({json:{status:'ready',vehicleId,periodId,latestActual:null,latestEstimate:null,odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100}}));
 await page.route('**/api/usage/record',async r=>{usageWrites++;await r.fulfill({status:400,json:{error:'unexpected_write'}});});
 await page.goto('/');
 await expect(page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/})).toBeVisible();
 await page.getByRole('button',{name:'ⓘ วิธีใช้งาน'}).click();
 const dialog=page.getByRole('dialog');
 await expect(dialog.getByRole('heading',{name:'สำหรับบริษัทและสถานบริการ'})).toBeVisible();
 await dialog.getByRole('button',{name:/^เริ่มใช้สำหรับสถานบริการ/}).click();
 await expect(dialog.getByText(/เลือก “เพิ่มหรือจัดการสถานบริการ”/)).toBeVisible();
 await dialog.getByRole('button',{name:'ไปเมนูจัดการสถานบริการ'}).click();
 await expect(page.getByRole('dialog')).toHaveCount(0);
 await expect(page.getByRole('button',{name:'เพิ่มหรือจัดการสถานบริการ',exact:true})).toBeVisible();
 await page.getByRole('button',{name:'ⓘ วิธีใช้งาน'}).click();
 await dialog.getByRole('button',{name:/^แจ้งเตือนและรับทราบ/}).click();
 await dialog.getByRole('button',{name:'เปิดแจ้งเตือน'}).click();
 await expect(page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'แจ้งเตือน',exact:true})).toHaveAttribute('aria-current','page');
 await page.getByRole('button',{name:'ⓘ วิธีใช้งาน'}).click();
 await page.getByRole('button',{name:/บันทึกเลขไมล์/}).click();
 await page.getByRole('button',{name:'เริ่มบันทึกเลขไมล์'}).click();
 await expect(page.getByRole('region',{name:'บันทึกการใช้งานรถ'})).toBeVisible();
 await expect(page.getByText('รถที่เลือก · Toyota Fortuner')).toBeVisible();
 await expect(page.getByRole('heading',{name:'เลขไมล์',exact:true})).toBeVisible();
 expect(selectionWrites).toBe(0);
 expect(usageWrites).toBe(0);
});


test('quick guide launcher stays compact on narrow phones and keeps an accessible name',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 for(const width of [390,360]){
  await page.setViewportSize({width,height:812});
  await page.goto('/');
  const header=page.locator('.scc-home-header');
  const launcher=header.getByRole('button',{name:'ⓘ วิธีใช้งาน'});
  const label=launcher.locator('.quick-guide-trigger-label');
  await expect(launcher).toBeVisible();
  await expect(label).toBeHidden();
  const [brandBox,actionsBox,buttonBox,headerBox]=await Promise.all([
   header.locator(':scope > div').first().boundingBox(),
   header.locator(':scope > div').last().boundingBox(),
   launcher.boundingBox(),
   header.boundingBox()
  ]);
  expect(brandBox).not.toBeNull();expect(actionsBox).not.toBeNull();expect(buttonBox).not.toBeNull();expect(headerBox).not.toBeNull();
  expect(Math.abs(brandBox!.y-actionsBox!.y)).toBeLessThanOrEqual(2);
  expect(buttonBox!.width).toBeGreaterThanOrEqual(44);
  expect(actionsBox!.x+actionsBox!.width).toBeLessThanOrEqual(headerBox!.x+headerBox!.width);
 }
 await page.setViewportSize({width:768,height:900});
 await page.goto('/');
 await expect(page.locator('.quick-guide-trigger-label')).toBeVisible();
});

test('guide explains current roles and offers safe anonymous navigation',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 await page.goto('/');
 await page.getByRole('button',{name:'ⓘ วิธีใช้งาน'}).click();
 const d=page.getByRole('dialog');
 for(const [title,step] of [
  ['เมนูหลัก 4 ส่วน','จัดการ: เพิ่มบริษัทหรือสถานบริการ'],
  ['แชร์ตำแหน่งขณะขับรถ','กดสวิตช์ “แชร์” ให้ปิด'],
  ['ดูตำแหน่งและประวัติการเดินทาง','ตำแหน่งล่าสุดอาจไม่ใช่ตำแหน่งสด'],
  ['เชิญคนขับและกำหนดสิทธิ์','ยืนยันรับคำเชิญ'],
  ['เพิ่มและจัดการบริษัท','เพิ่มหรือจัดการบริษัท / หน่วยงาน'],
  ['จัดการรถลูกค้าและกำหนดต่ออายุ','พิมพ์รายการตามตัวกรอง'],
  ['เชื่อมรถกับสถานบริการ','ส่วนที่จัดการสิทธิ์']
 ]){
  await d.getByRole('button',{name:new RegExp('^'+title)}).click();
  await expect(d.getByRole('list').getByText(step,{exact:false})).toBeVisible();
  await d.getByRole('button',{name:'ทุกหัวข้อ'}).click();
 }
 await d.getByRole('button',{name:/^แจ้งเตือนและรับทราบ/}).click();
 await d.getByRole('button',{name:'เข้าสู่ระบบเพื่อใช้งาน'}).click();
 await expect(d).toHaveCount(0);
 await expect(page.getByRole('navigation',{name:'การนำทางหลัก'}).getByRole('button',{name:'แจ้งเตือน',exact:true})).toHaveCount(0);
});

test('guide describes mission stops only when available',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 await page.goto('/');await page.getByRole('button',{name:'ⓘ วิธีใช้งาน'}).click();
 const b=page.getByRole('dialog').getByRole('button',{name:/^แจ้งเตือนรถจอดนานและจุดจอดภารกิจ/});
 if(process.env.VITE_SCC_OWNER_MISSION_STOPS_ENABLED!=='true'){await expect(b).toHaveCount(0);return;}
 await b.click();await expect(page.getByText(/รถจอดในจุดที่อนุญาตไม่เตือน/)).toBeVisible();
});
test('cold guest stays within shell budget and can open lazy guide offline from precache',async({page,context})=>{
 await page.route('**/api/**',r=>r.fulfill({status:503,json:{status:'unavailable'}}));
 await page.goto('/');
 const launcher=page.getByRole('button',{name:'ⓘ วิธีใช้งาน'});
 await expect(launcher).toBeVisible();
 await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 const resources=await page.evaluate(()=>[...new Set(performance.getEntriesByType('resource').map(r=>new URL(r.name).pathname).filter(p=>p.startsWith('/assets/')&&p.endsWith('.js')))]);
 const {statSync}=await import('node:fs');
 const bytes=resources.reduce((sum,p)=>sum+statSync('dist'+p).size,0);
 console.log('COLD_GUEST_JS_BYTES='+bytes);
 expect(bytes).toBeGreaterThan(0);
 expect(bytes).toBeLessThanOrEqual(650000);
 expect(resources.some(p=>p.includes('/quick-guide-')||p.includes('/saved-products-')||p.includes('/admin-workspace-'))).toBe(false);
 const precached=await page.evaluate(async()=>{for(const key of await caches.keys()){if(key.startsWith('scc-shell-')&&(await (await caches.open(key)).keys()).some(r=>/assets\/quick-guide-.*\.js$/.test(r.url)))return true;}return false;});
 expect(precached).toBe(true);
 await context.setOffline(true);
 try{await launcher.click();await expect(page.getByRole('dialog',{name:'วิธีใช้งาน SmartCarConnect'})).toBeVisible();}
 finally{await context.setOffline(false);}
});
