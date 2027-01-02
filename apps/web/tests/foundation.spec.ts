import {test,expect} from '@playwright/test';
test('responsive Thai shell and actual API readiness, offline and reconnect',async({page,context})=>{
 await page.goto('/');await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();
 await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
 await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 // Measure page-loaded JS, not service-worker background precache traffic.
 const {statSync}=await import('node:fs');
 const sample=async(label:string)=>{
  const values=await page.evaluate(()=>{const resources=performance.getEntriesByType('resource') as PerformanceResourceTiming[];const nav=performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming;return {scripts:[...new Set(resources.map(r=>new URL(r.name).pathname).filter(p=>p.startsWith('/assets/')&&p.endsWith('.js')&&!p.slice('/assets/'.length).includes('/')))],api:resources.filter(r=>new URL(r.name).pathname.startsWith('/api/')).length,healthMs:resources.filter(r=>new URL(r.name).pathname==='/api/health/ready').map(r=>Math.round(r.duration)),domContentLoadedMs:Math.round(nav.domContentLoadedEventEnd),observedMs:Math.round(performance.now())};});
  const bytes=values.scripts.reduce((n,p)=>n+statSync('dist'+p).size,0);
  console.log('UX14 '+label+' '+JSON.stringify({...values,bytes}));
  expect(bytes).toBeGreaterThan(0);expect(bytes).toBeLessThanOrEqual(650000);
  expect(values.scripts.some(p=>/garage-|affiliate-admin-|curated-catalog-|seller-offers-|member-overview-/.test(p))).toBe(false);
 };
 await sample('cold guest');
 const manifest=await page.request.get('/manifest.webmanifest');expect(manifest.ok()).toBe(true);expect((await manifest.json()).display).toBe('standalone');
 expect((await page.request.get('/icons/icon-192.png')).ok()).toBe(true);
 const precache=await page.evaluate(async()=>{const keys=(await caches.keys()).filter(k=>k.startsWith('scc-shell-'));return (await Promise.all(keys.map(async k=>(await (await caches.open(k)).keys()).map(r=>new URL(r.url).pathname)))).flat();});
 expect(precache).toContain('/index.html');expect(precache.some(p=>p.endsWith('.js'))).toBe(true);
 await context.setOffline(true);const offline=await page.reload();expect(offline?.fromServiceWorker()).toBe(true);expect(offline?.ok()).toBe(true);await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText(/ออฟไลน์/);
 await context.setOffline(false);await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
 await page.reload();await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});await sample('warm guest');
});

test('new worker activation waits for explicit approval before reloading the document',async({page})=>{
 const {readFileSync,writeFileSync}=await import('node:fs');
 const file='dist/sw.js';const original=readFileSync(file,'utf8');
 try{
  await page.goto('/');await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
  await page.evaluate(()=>{sessionStorage.setItem('scc-update-proof','before');});
  const oldController=await page.evaluateHandle(()=>navigator.serviceWorker.controller);
  writeFileSync(file,original+'\n// isolated update fixture '+Date.now()+'\n');
  await page.evaluate(async()=>{const r=await navigator.serviceWorker.ready;await r.update();});
  await expect(page.getByRole('button',{name:'อัปเดตแอป'})).toBeVisible({timeout:15000});
  // Since the online-first release the worker activates immediately, but only
  // the user may reload the document. Prove the controller really changed.
  await expect.poll(()=>page.evaluate(old=>!!navigator.serviceWorker.controller&&navigator.serviceWorker.controller!==old,oldController)).toBe(true);
  await expect(page.getByText('พร้อมเปิดเวอร์ชันใหม่ในหน้านี้เมื่อคุณสะดวก')).toBeVisible();
  const navigation=page.waitForEvent('framenavigated',{predicate:f=>f===page.mainFrame()});
  await page.getByRole('button',{name:'อัปเดตแอป'}).click();await navigation;
  await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();
  await expect(page.getByRole('button',{name:'อัปเดตแอป'})).toHaveCount(0);
 }finally{writeFileSync(file,original);}
});

test('approved mint theme and accessible primary text',async({page})=>{
 await page.goto('/');
 const tokens=await page.evaluate(()=>{const s=getComputedStyle(document.documentElement);return ['--color-primary','--color-background','--color-primary-foreground'].map(k=>s.getPropertyValue(k).trim().toUpperCase());});
 expect(tokens).toEqual(['#19C39A','#F6FFFC','#0F172A']);
 const meta=await page.locator('meta[name="theme-color"]').getAttribute('content');expect(meta).toBe('#19C39A');
 const m=await (await page.request.get('/manifest.webmanifest')).json();expect(m.theme_color).toBe('#19C39A');expect(m.background_color).toBe('#F6FFFC');
});

test('UX10 keyboard skip and shell navigation use measurable focus, contrast and mobile targets',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 await page.goto('/');await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();
 const nav=page.getByRole('navigation',{name:'การนำทางหลัก'});await expect(nav).toHaveCount(1);
 const main=page.locator('#main-content');await expect(main).toHaveCount(1);
 const skip=page.getByRole('link',{name:'ข้ามไปยังเนื้อหาหลัก'});
 await expect(skip).toHaveCSS('opacity','0');
 await page.keyboard.press('Tab');await expect(skip).toBeFocused();await expect(skip).toHaveCSS('opacity','1');
 await page.keyboard.press('Enter');await expect(main).toBeFocused();await expect(skip).toHaveCSS('opacity','0');expect(new URL(page.url()).hash).toBe('');
 const more=page.getByRole('button',{name:'เพิ่มเติม',exact:true});await more.focus();await page.keyboard.press('Enter');await expect(page.getByRole('heading',{name:'โปรไฟล์ของฉัน'})).toBeVisible();await expect(main).toBeFocused();
 const back=page.getByRole('button',{name:'กลับหน้าหลัก'});await back.focus();await expect(back).toBeFocused();
 const metrics=await back.evaluate(e=>{const s=getComputedStyle(e);return {height:e.getBoundingClientRect().height,width:e.getBoundingClientRect().width,outline:s.outlineWidth,color:s.outlineColor};});
 expect(metrics.height).toBeGreaterThanOrEqual(44);expect(metrics.width).toBeGreaterThanOrEqual(44);expect(parseFloat(metrics.outline)).toBeGreaterThanOrEqual(2);
 await page.keyboard.press('Enter');await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();await expect(main).toBeFocused();
 const ratios=await page.evaluate(()=>{const s=getComputedStyle(document.documentElement);const canvas=document.createElement('canvas');canvas.width=1;canvas.height=1;const ctx=canvas.getContext('2d',{willReadFrequently:true});if(!ctx)throw Error('color measurement unavailable');const lum=(key:string)=>{const raw=s.getPropertyValue('--color-'+key).trim();if(!raw||!CSS.supports('color',raw))throw Error('missing/invalid theme token: '+key);ctx.clearRect(0,0,1,1);ctx.fillStyle=raw;ctx.fillRect(0,0,1,1);const rgba=ctx.getImageData(0,0,1,1).data;if(rgba[3]!==255)throw Error('nonopaque theme token: '+key);const v=Array.from(rgba.slice(0,3),x=>x/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);return .2126*v[0]+.7152*v[1]+.0722*v[2];};return [['primary-foreground','primary'],['muted-foreground','accent'],['action-ink','surface'],['danger-ink','danger-surface'],['control-border','surface']].map(([a,b])=>{const x=lum(a),y=lum(b);return (Math.max(x,y)+.05)/(Math.min(x,y)+.05);});});
 for(const [i,ratio] of ratios.entries())expect(ratio,'contrast pair '+i+': '+ratio).toBeGreaterThanOrEqual(i===4?3:4.5);
 await page.setViewportSize({width:320,height:640});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 const home=nav.getByRole('button',{name:'หน้าหลัก'});await expect(home).toHaveAttribute('aria-current','page');const box=await home.boundingBox();expect(box?.height).toBeGreaterThanOrEqual(44);
 const check=page.getByRole('button',{name:'ตรวจสอบอีกครั้ง'});await check.scrollIntoViewIfNeeded();await check.focus();const overlap=await check.evaluate(e=>{const r=e.getBoundingClientRect(),n=document.querySelector('.scc-bottom-nav')!.getBoundingClientRect();return r.bottom>n.top&&r.top<n.bottom;});expect(overlap).toBe(false);
});
