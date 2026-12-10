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

test('OAuth conflict feedback is visible from query and fragment redirects',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{}'}));
 for(const suffix of ['?error_code=identity_already_exists','#error=server_error&error_description=Identity+is+already+linked+to+another+user']){
  await page.goto('/'+suffix);
  await expect(page.getByText(/ไม่สามารถเชื่อมบัญชีได้ เนื่องจากช่องทางนี้เชื่อมกับบัญชี SmartCarConnect อยู่แล้ว/)).toBeVisible();
  await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 }
});
test('OAuth error descriptions are not reflected into the page',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{}'}));
 await page.goto('/?error=server_error&error_description=PRIVATE_PROVIDER_ERROR');
 await expect(page.getByText('การยืนยันตัวตนไม่สำเร็จ กรุณาลองใหม่')).toBeVisible();
 await expect(page.getByText('PRIVATE_PROVIDER_ERROR')).toHaveCount(0);
});
