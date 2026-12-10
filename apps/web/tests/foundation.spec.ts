import {test,expect} from '@playwright/test';
test('responsive Thai shell and actual API readiness, offline and reconnect',async({page,context})=>{
 await page.goto('/');await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();
 await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
 await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 const manifest=await page.request.get('/manifest.webmanifest');expect(manifest.ok()).toBe(true);expect((await manifest.json()).display).toBe('standalone');
 expect((await page.request.get('/icons/icon-192.png')).ok()).toBe(true);
 const precache=await page.evaluate(async()=>{const keys=(await caches.keys()).filter(k=>k.startsWith('scc-shell-'));return (await Promise.all(keys.map(async k=>(await (await caches.open(k)).keys()).map(r=>new URL(r.url).pathname)))).flat();});
 expect(precache).toContain('/index.html');expect(precache.some(p=>p.endsWith('.js'))).toBe(true);
 await context.setOffline(true);const offline=await page.reload();expect(offline?.fromServiceWorker()).toBe(true);expect(offline?.ok()).toBe(true);await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText(/ออฟไลน์/);
 await context.setOffline(false);await expect(page.getByRole('region',{name:'สถานะการเชื่อมต่อ'}).getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
});

test('new service worker waits for explicit update and reloads the controlled app',async({page})=>{
 const {readFileSync,writeFileSync}=await import('node:fs');
 const file='dist/sw.js';const original=readFileSync(file,'utf8');
 try{
  await page.goto('/');await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
  await page.evaluate(()=>{sessionStorage.setItem('scc-update-proof','before');});
  writeFileSync(file,original+'\n// isolated update fixture '+Date.now()+'\n');
  await page.evaluate(async()=>{const r=await navigator.serviceWorker.ready;await r.update();});
  await expect(page.getByRole('button',{name:'อัปเดตแอป'})).toBeVisible({timeout:15000});
  expect(await page.evaluate(async()=>Boolean((await navigator.serviceWorker.ready).waiting))).toBe(true);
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
