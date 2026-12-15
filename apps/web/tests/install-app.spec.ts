import {test,expect} from '@playwright/test';
const installName='สร้างไอคอนที่หน้าจอ';
test.beforeEach(async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
});
test('iPhone and LINE guide uses clean home URL and never fabricates installation',async({page})=>{
 await page.addInitScript(()=>Object.defineProperty(navigator,'userAgent',{get:()=>sessionStorage.getItem('external-browser')?'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) Safari/605.1':'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) Mobile Line/16.0'}));
 await page.goto('/?example=not-for-install');
 const button=page.getByRole('button',{name:installName,exact:true});
 await expect(page.getByText('ขั้นแรก: เปิดหน้าสร้างไอคอน')).toBeVisible();
 await page.evaluate(()=>sessionStorage.setItem('external-browser','yes'));
 await button.click();
 await expect(page).toHaveURL(/openExternalBrowser=1/);
 await expect(page.getByText('ขั้นถัดไป: สร้างไอคอนบนหน้าจอ')).toBeVisible();
 await button.click();
 await expect(page.getByText('วิธีเพิ่มไอคอนบน iPhone / iPad')).toBeVisible();
 await expect(page.getByText(/Add to Home Screen/)).toBeVisible();
 await expect(page.getByText(/แตะปุ่มแชร์ หรือเปิดเมนูเบราว์เซอร์/)).toBeVisible();
 await expect(page.getByRole('region',{name:'สร้างไอคอน SmartCarConnect'})).not.toContainText('ติดตั้ง');
 await expect(page.getByRole('textbox',{name:'ลิงก์หน้าหลักสำหรับสร้างไอคอน'})).toHaveValue(new URL('/',page.url()).href);
 await page.getByRole('button',{name:'ปิดคำแนะนำ'}).click();
 await expect(page.getByText(/Add to Home Screen/)).toHaveCount(0);
 await expect(button).toBeVisible();
});
test('supported prompt runs only after a click and standalone hides install UI',async({page})=>{
 await page.addInitScript(()=>{
  Object.defineProperty(navigator,'userAgent',{get:()=> 'Chrome Android'});
 });
 await page.goto('/');
 const button=page.getByRole('button',{name:installName,exact:true});
 await expect(button).toBeVisible();
 await page.evaluate(()=>{
  const event=new Event('beforeinstallprompt',{cancelable:true});
  Object.assign(event,{prompt:async()=>{document.documentElement.dataset.prompted='yes';},userChoice:Promise.resolve({outcome:'dismissed'})});
  window.dispatchEvent(event);
 });
 await expect(page.locator('html')).not.toHaveAttribute('data-prompted','yes');
 await button.click();
 await expect(page.locator('html')).toHaveAttribute('data-prompted','yes');
 await expect(page.getByText(/ยังไม่ได้สร้างไอคอน คุณสามารถลองใหม่/)).toBeVisible();
 await page.evaluate(()=>window.dispatchEvent(new Event('appinstalled')));
 await expect(button).toHaveCount(0);
});
test('already standalone does not show install action',async({page})=>{
 await page.addInitScript(()=>Object.defineProperty(navigator,'standalone',{get:()=>true}));
 await page.goto('/');
 await expect(page.getByRole('heading',{name:'บัญชี SmartCarConnect'})).toBeVisible();
 await expect(page.getByRole('button',{name:installName,exact:true})).toHaveCount(0);
});
