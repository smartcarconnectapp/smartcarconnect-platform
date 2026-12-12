import {test,expect} from '@playwright/test';
import {readSevenSegment,readLcdRegion,readLcdWithEdgeRecovery} from '../src/seven-segment';
test('actual local OCR suggests odometer; explicit review and canonical save only',async({page})=>{
 test.setTimeout(160000);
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
 // A separate synthetic dashboard-style fixture (no owner image). Test crop from the actual rendered preview.
 const lcd=await page.evaluate(()=>{
  const text='907012',c=document.createElement('canvas');c.width=380;c.height=240;const ctx=c.getContext('2d')!;
  ctx.fillStyle='#060606';ctx.fillRect(0,0,c.width,c.height);ctx.fillStyle='#aaaaaa';ctx.fillRect(30,130,310,74);
  const segs=[[7,2,31,8],[32,5,38,29],[32,36,38,60],[7,57,31,63],[0,36,6,60],[0,5,6,29],[7,29,31,35]];
  const patterns=['1111110','0110000','1101101','1111001','0110011','1011011','1011111','1110000','1111111','1111011'];
  ctx.fillStyle='#232323';
  for(let i=0;i<text.length;i++)for(let s=0;s<7;s++)if(patterns[Number(text[i])][s]==='1'){const [l,t,r,b]=segs[s];ctx.fillRect(38+i*49+l,135+t,r-l+1,b-t+1);}
  return c.toDataURL('image/png').split(',')[1];
 });
 await file.setInputFiles({name:'synthetic-lcd.png',mimeType:'image/png',buffer:Buffer.from(lcd,'base64')});
 await expect(page.getByRole('button',{name:'เลือกกรอบตัวเลข'})).toBeEnabled({timeout:65000});
 await page.getByRole('button',{name:'เลือกกรอบตัวเลข'}).click();
 const region=page.getByLabel('พื้นที่เลือกกรอบเลขไมล์');await region.scrollIntoViewIfNeeded();const b=await region.boundingBox();if(!b)throw Error('missing crop region');
 await page.mouse.move(b.x+b.width*20/380,b.y+b.height*115/240);await page.mouse.down();
 await page.mouse.move(b.x+b.width*350/380,b.y+b.height*220/240,{steps:8});await page.mouse.up();
 await page.getByRole('button',{name:'อ่านเฉพาะกรอบที่เลือก'}).click();
 await expect(page.getByLabel('เลขไมล์ที่ตรวจสอบแล้ว')).toHaveValue('907012',{timeout:65000});
 await expect(page.getByText(/Local seven-segment v3/)).toBeVisible();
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

test('seven-segment patterns recognize all digits and reject blank or ambiguous marks',()=>{
 const patterns=['1111110','0110000','1101101','1111001','0110011','1011011','1011111','1110000','1111111','1111011'];
 const segs=[[7,2,31,8],[32,5,38,29],[32,36,38,60],[7,57,31,63],[0,36,6,60],[0,5,6,29],[7,29,31,35]];
 for(const text of ['123456789','907012','204689']){
  const w=text.length*49+12,h=74,gray=new Uint8Array(w*h).fill(170);
  for(let i=0;i<text.length;i++)for(let j=0;j<7;j++)if(patterns[Number(text[i])][j]==='1'){const [l,t,r,b]=segs[j];for(let y=t+5;y<=b+5;y++)for(let x=l+6+i*49;x<=r+6+i*49;x++)gray[y*w+x]=35;}
  expect(readSevenSegment(gray,w,h)).toBe(text);
  // A visible decimal mark is not silently removed.
  for(let y=63;y<68;y++)for(let x=48;x<52;x++)gray[y*w+x]=35;
  expect(readSevenSegment(gray,w,h)).toBeNull();
 }
 expect(readSevenSegment(new Uint8Array(200*50).fill(170),200,50)).toBeNull();
});

test('LCD border trimming tolerates a reasonable loose crop without guessing digits',()=>{
 const patterns=['1111110','0110000','1101101','1111001','0110011','1011011','1011111','1110000','1111111','1111011'];
 const segs=[[7,2,31,8],[32,5,38,29],[32,36,38,60],[7,57,31,63],[0,36,6,60],[0,5,6,29],[7,29,31,35]];
 for(const text of ['907012','204689','123456789']){
  const w=text.length*49+36,h=112,g=new Uint8Array(w*h).fill(24);
  for(let y=15;y<97;y++)g.fill(170,y*w+10,y*w+w-10);
  for(let i=0;i<text.length;i++)for(let j=0;j<7;j++)if(patterns[Number(text[i])][j]==='1'){const[l,t,r,b]=segs[j];for(let y=t+24;y<=b+24;y++)for(let x=l+18+i*49;x<=r+18+i*49;x++)g[y*w+x]=35;}
  expect(readSevenSegment(g,w,h)).toBeNull();
  expect(readLcdRegion(g,w,h)).toBe(text);
  for(let y=82;y<87;y++)for(let x=60;x<64;x++)g[y*w+x]=35;
  expect(readLcdRegion(g,w,h)).toBeNull();
 }
 expect(readLcdRegion(new Uint8Array(200*50).fill(170),200,50)).toBeNull();
});

test('one-sided LCD bezel recovery retains full digits and rejects detached decimal marks',()=>{
 const patterns=['1111110','0110000','1101101','1111001','0110011','1011011','1011111','1110000','1111111','1111011'];
 const segs=[[7,2,31,8],[32,5,38,29],[32,36,38,60],[7,57,31,63],[0,36,6,60],[0,5,6,29],[7,29,31,35]];
 for(const text of ['907012','204689','314159'])for(const side of ['top','bottom']){
  const w=text.length*49+12,h=96,g=new Uint8Array(w*h).fill(170),offset=side==='top'?22:5;
  for(let y=0;y<h;y++)if(side==='top'?y<17:y>=78)g.fill(24,y*w,(y+1)*w);
  for(let i=0;i<text.length;i++)for(let j=0;j<7;j++)if(patterns[Number(text[i])][j]==='1'){const[l,t,r,b]=segs[j];for(let y=t+offset;y<=b+offset;y++)for(let x=l+6+i*49;x<=r+6+i*49;x++)g[y*w+x]=35;}
  expect(readLcdRegion(g,w,h)).toBeNull();
  expect(readLcdWithEdgeRecovery(g,w,h)).toBe(text);
  for(let y=offset+58;y<offset+63;y++)for(let x=48;x<52;x++)g[y*w+x]=35;
  expect(readLcdWithEdgeRecovery(g,w,h)).toBeNull();
 }
 expect(readLcdWithEdgeRecovery(new Uint8Array(200*50).fill(170),200,50)).toBeNull();
});
