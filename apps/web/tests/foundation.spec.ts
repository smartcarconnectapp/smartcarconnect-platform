import {test,expect} from '@playwright/test';
test('responsive Thai shell and actual API readiness, offline and reconnect',async({page,context})=>{
 await page.goto('/');await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();
 await expect(page.getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
 await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 const manifest=await page.request.get('/manifest.webmanifest');expect(manifest.ok()).toBe(true);expect((await manifest.json()).display).toBe('standalone');
 expect((await page.request.get('/icons/icon-192.png')).ok()).toBe(true);
 await context.setOffline(true);await page.reload();await expect(page.getByRole('heading',{name:'ดูแลรถในที่เดียว'})).toBeVisible();await expect(page.getByRole('status')).toHaveText(/ออฟไลน์/);
 await context.setOffline(false);await expect(page.getByRole('status')).toHaveText('เชื่อมต่อฐานข้อมูลแล้ว',{timeout:20000});
});
