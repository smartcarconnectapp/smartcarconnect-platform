import {test,expect} from '@playwright/test';
test('identity panel never claims provider login when configuration is missing',async({page,context})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{"error":"identity_unconfigured"}'}));
 await page.goto('/');
 await expect(page.getByRole('heading',{name:'บัญชี SmartCarConnect'})).toBeVisible();
 await expect(page.getByText('ระบบสมาชิกยังไม่พร้อม กรุณาลองใหม่')).toBeVisible();
 for(const name of ['Google','LINE','Facebook'])await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย '+name})).toBeDisabled();
 await expect(page.getByText(/สำรวจแอปแบบผู้เยี่ยมชม/)).toBeVisible();
 await context.setOffline(true);
 await expect(page.getByText(/ออฟไลน์ — สำรวจหน้าแอปได้/)).toBeVisible();
});
