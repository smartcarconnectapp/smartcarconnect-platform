import {test,expect} from '@playwright/test';
test('DEV privacy and terms information is available before login without consent or provider call',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,json:{error:'identity_unconfigured'}}));
 await page.goto('/');
 const notice=page.getByText('ความเป็นส่วนตัวและเงื่อนไขการใช้งาน',{exact:true});
 await expect(notice).toBeVisible();await notice.click();
 const panel=page.getByLabel('ข้อมูลความเป็นส่วนตัว DEV',{exact:true});
 await expect(panel).toBeVisible();
 await expect(panel.getByText(/ยังไม่ใช่ประกาศฉบับเปิดบริการสาธารณะ/)).toBeVisible();
 await expect(panel.getByText(/ข้อมูลหน้านี้ไม่ได้ขอความยินยอมเพิ่มเติม/)).toBeVisible();
 await expect(panel.getByRole('checkbox')).toHaveCount(0);
 await expect(panel.getByText(/ผู้ควบคุมข้อมูล ที่อยู่และช่องทางติดต่อ/)).toBeVisible();
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
});
