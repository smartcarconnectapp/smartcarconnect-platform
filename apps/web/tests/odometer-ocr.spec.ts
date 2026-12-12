import {test,expect} from '@playwright/test';
test('actual local OCR suggests odometer; explicit review and canonical save only',async({page})=>{
 test.setTimeout(100000);
  await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 // Isolated UI fixture: no real OAuth credentials or live account writes.
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true})}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 let admissions=0;let admissionStatus=200;
 await page.route('**/api/identity/session',async r=>{admissions++;await r.fulfill({status:admissionStatus,contentType:'application/json',body:JSON.stringify({status:'active',accountId:'00000000-0000-4000-8000-000000000003',providers:['facebook']})});});
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });


 const vehicleId='20000000-0000-4000-8000-000000000134',periodId='period-fixture';
 const car={id:vehicleId,periodId,status:'ACTIVE',nickname:null,make:'Toyota',model:'Fortuner',variant:null,engine:null,vehicleType:'CAR',modelYear:null};
 const garage={status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicleId,vehicles:[car],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],shared:[],outgoing:[]}}));
 const snapshot={status:'ready',vehicleId,periodId,latestActual:null,latestEstimate:null,odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100};
 const writes:unknown[]=[];
 await page.route('**/api/usage/list',r=>r.fulfill({json:snapshot}));
 await page.route('**/api/usage/record',r=>{writes.push(r.request().postDataJSON());return r.fulfill({json:snapshot});});
 const external:string[]=[];
 page.on('request',r=>{if(!r.url().startsWith('http://127.0.0.1:4173/')&&!r.url().startsWith('https://dlgqnjsyseshrsetdvte.supabase.co/'))external.push(r.url());});
 await page.goto('/');
 await page.getByRole('button',{name:'เลือกรถ Toyota Fortuner'}).click();
 await page.getByRole('button',{name:'เลขไมล์',exact:true}).click();
 await page.getByRole('button',{name:'บันทึกเลขไมล์',exact:true}).click();
 const camera=page.getByLabel('ไฟล์ภาพจากกล้อง',{exact:true}),file=page.getByLabel('ไฟล์ภาพจากคลัง',{exact:true});
 await expect(camera).toHaveAttribute('capture','environment');
 expect(await file.getAttribute('capture')).toBeNull();
 const cameraChooserPromise=page.waitForEvent('filechooser');
 await page.getByRole('button',{name:'ถ่ายภาพ',exact:true}).click();
 const cameraChooser=await cameraChooserPromise;
 expect(await cameraChooser.element().getAttribute('aria-label')).toBe('ไฟล์ภาพจากกล้อง');
 await cameraChooser.setFiles({name:'invalid.png',mimeType:'image/png',buffer:Buffer.from('not a png')});
 await expect(page.getByText('รองรับภาพ JPEG หรือ PNG เท่านั้น')).toBeVisible();
 const image=await page.evaluate(()=>{const c=document.createElement('canvas');c.width=800;c.height=220;const x=c.getContext('2d')!;x.fillStyle='white';x.fillRect(0,0,c.width,c.height);x.font='bold 130px Arial';x.fillStyle='black';x.fillText('435085',100,155);return c.toDataURL('image/png').split(',')[1];});
 const galleryChooserPromise=page.waitForEvent('filechooser');
 await page.getByRole('button',{name:'เลือกจากคลัง',exact:true}).click();
 const galleryChooser=await galleryChooserPromise;
 expect(await galleryChooser.element().getAttribute('aria-label')).toBe('ไฟล์ภาพจากคลัง');
 await galleryChooser.setFiles({name:'synthetic-odometer.png',mimeType:'image/png',buffer:Buffer.from(image,'base64')});
 await expect(page.getByLabel('เลขไมล์ที่ตรวจสอบแล้ว')).toHaveValue('435085',{timeout:65000});
 expect(writes).toEqual([]);await expect(page.getByLabel('เลขไมล์ (กม.)')).toHaveValue('');
 await page.getByLabel('เลขไมล์ที่ตรวจสอบแล้ว').fill('435086');
 await page.getByRole('button',{name:'ใช้เลขไมล์นี้ในแบบฟอร์ม'}).click();
 await expect(page.getByLabel('เลขไมล์ (กม.)')).toHaveValue('435086');expect(writes).toEqual([]);
 await expect(page.getByAltText('ภาพสำหรับตรวจเลขไมล์')).toHaveCount(0);
 await page.getByRole('button',{name:'บันทึก',exact:true}).click();
 await expect.poll(()=>writes.length).toBe(1);
 expect(writes[0]).toMatchObject({vehicleId,details:{action:'odometer',odometerKm:'435086',requestId:expect.any(String)}});
 expect(JSON.stringify(writes[0])).not.toContain('data:image');expect(external).toEqual([]);
});
