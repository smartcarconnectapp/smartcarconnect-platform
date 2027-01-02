import {test,expect} from '@playwright/test';
import {readFile} from 'node:fs/promises';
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

test('verified session keeps account controls out of home and accessible in profile',async({page,context})=>{
 test.setTimeout(120000); // Combined journey includes worker activation, recovery and all predecessor flows.
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 // Isolated UI fixture: no real OAuth credentials or live account writes.
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true})}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 let admissions=0;let admissionStatus=200;
 await page.route('**/api/identity/session',async r=>{admissions++;await r.fulfill({status:admissionStatus,contentType:'application/json',body:JSON.stringify({status:'active',accountId:'fixture',providers:['facebook']})});});
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const cars:any[]=[];let selected:string|null=null;let privateData={registration:null as string|null,vin:null as string|null};
 const catalog={makes:[{id:'make-toyota',name:'Toyota'},{id:'make-nissan',name:'Nissan'}],models:[{id:'model-fortuner',makeId:'make-toyota',name:'Fortuner'},{id:'model-almera',makeId:'make-nissan',name:'Almera'}],variants:[{id:'almera-2026-e',modelId:'model-almera',code:'2026 E CVT',market:'TH',yearFrom:2026,yearTo:2026,engine:'HRA0',transmission:'CVT',drivetrain:'FWD'}]};
 const snapshot=()=>({status:'ready',garageId:cars.length?'garage-fixture':null,selectedVehicleId:selected,vehicles:cars,privateAvailable:true,catalog});
 await page.route('**/api/garage',r=>r.fulfill({json:snapshot()}));
 await page.route('**/api/garage/vehicles/*',async r=>{
  const {vehicleId,details}=r.request().postDataJSON(),action=r.request().url().split('/').at(-1);
  if(action==='create'){if(!cars.some(v=>v.id===vehicleId))cars.push({...details,catalogMake:catalog.makes.find(m=>m.id===details.makeId)?.name??null,catalogModel:catalog.models.find(m=>m.id===details.modelId)?.name??null,id:vehicleId,periodId:'period-'+vehicleId,status:'ACTIVE'});selected=vehicleId;}
  else if(action==='edit')Object.assign(cars.find(v=>v.id===vehicleId),details);
  else if(action==='select')selected=vehicleId;
  else if(action==='archive'){cars.find(v=>v.id===vehicleId).status='ARCHIVED';if(selected===vehicleId)selected=cars.find(v=>v.status==='ACTIVE')?.id??null;}
  else if(action==='restore')cars.find(v=>v.id===vehicleId).status='ACTIVE';
  await r.fulfill({json:snapshot()});
 });
 let summaryFixture=false,dashboardFixture=false,dashboardWrongPeriod=false;
 const usageRows:Record<string,any[]>={};let firstUsageResponseLost=true;let requestId:string|undefined;let usagePayload:unknown;let usageWrites=0;
 await page.route('**/api/usage/*',async route=>{
  const {vehicleId,details}=route.request().postDataJSON();const entries=usageRows[vehicleId]??(usageRows[vehicleId]=[]);
  if(details.action==='fuel'){
   usageWrites++;if(firstUsageResponseLost){usagePayload=details;requestId=details.requestId;entries.push({id:requestId,kind:'FUEL',occurredAt:details.occurredAt,amount:Number(details.amount),quantity:null,fuelType:details.fuelType,station:details.station});expect(details.odometerKm).toBeNull();firstUsageResponseLost=false;await route.fulfill({status:503,json:{error:'usage_unavailable'}});return;}
   expect(details.requestId).toBe(requestId);expect(details).toEqual(usagePayload);
  }
  await route.fulfill({json:{status:'ready',vehicleId,periodId:'period-'+vehicleId,latestActual:summaryFixture&&vehicleId===cars[0]?.id?{valueKm:420000}:null,latestEstimate:null,odometer:[],estimates:[],energy:entries,metrics:null,historyLimit:100}});
 });
 let timelineWrongPeriod=false;
 const expenseRows:Record<string,any[]>={};let firstExpenseResponseLost=true;let firstExpenseListUnavailable=true;let expenseRequestId:string|undefined;
 await page.route('**/api/expenses/*',async route=>{
  const {vehicleId,details}=route.request().postDataJSON();const rows=expenseRows[vehicleId]??(expenseRows[vehicleId]=[]);
  if(details.action==='list'&&firstExpenseListUnavailable){firstExpenseListUnavailable=false;await route.fulfill({status:503,json:{error:'expenses_unavailable'}});return;}
  if(details.action==='record'){
   if(firstExpenseResponseLost){expenseRequestId=details.requestId;rows.push({id:expenseRequestId,vehicleId,vehicleName:'รถหลัก',occurredAt:details.occurredAt,amount:details.amount,currency:'THB',kind:'GENERAL',category:details.category,categoryName:'ล้างรถ',note:null});firstExpenseResponseLost=false;await route.fulfill({status:503,json:{error:'expenses_unavailable'}});return;}
   expect(details.requestId).toBe(expenseRequestId);
  }
  const keys=details.scope==='all'?cars.map(v=>v.id):[vehicleId];
  const entries=keys.flatMap(k=>[...(expenseRows[k]??[]),...(usageRows[k]??[]).map(e=>({id:e.id,vehicleId:k,vehicleName:'รถหลัก',occurredAt:e.occurredAt,amount:Number(e.amount).toFixed(2),currency:'THB',kind:e.kind,category:'FUEL',categoryName:'เชื้อเพลิง',note:null}))]);
  const sum=entries.reduce((n,e)=>n+Math.round(Number(e.amount)*100),0);
  await route.fulfill({json:{status:'ready',vehicleId,periodId:(timelineWrongPeriod||dashboardWrongPeriod)?'foreign-period':'period-'+vehicleId,period:details.period,scope:details.scope,entries,totals:entries.length?[{currency:'THB',amount:(sum/100).toFixed(2),count:entries.length}]:[],byCategory:[],byVehicle:[],categories:[{code:'CAR_WASH',name:'ล้างรถ'},{code:'OTHER',name:'อื่น ๆ'}],count:entries.length,truncated:false,cashPerKm:null,economicTco:null}});
 });
 const serviceRows:Record<string,any[]>={};let firstServiceResponseLost=true;let serviceRequestId:string|undefined;
 await page.route('**/api/services/*',async route=>{
  const {vehicleId,details}=route.request().postDataJSON();const rows=serviceRows[vehicleId]??(serviceRows[vehicleId]=[]);
  if(details.action==='record'){
   if(firstServiceResponseLost){
    serviceRequestId=details.requestId;const payments=details.payments.map(p=>({id:p.id,amount:p.amount,currency:'THB',category:'บำรุงรักษา',paidAt:p.paidAt}));
    rows.push({id:serviceRequestId,performedAt:details.performedAt,workType:details.workType,provider:details.provider,summary:details.summary,odometerKm:details.odometerKm?Number(details.odometerKm):null,paymentState:'RECORDED',lines:details.lines,payments,warranties:[],tasks:[]});
    (expenseRows[vehicleId]??(expenseRows[vehicleId]=[])).push(...payments.map(p=>({id:p.id,vehicleId,vehicleName:'รถหลัก',occurredAt:p.paidAt,amount:p.amount,currency:'THB',kind:'SERVICE',category:'MAINTENANCE',categoryName:'บำรุงรักษา',note:null})));
    firstServiceResponseLost=false;await route.fulfill({status:503,json:{error:'services_unavailable'}});return;
   }
   expect(details.requestId).toBe(serviceRequestId);
  }
  await route.fulfill({json:{status:'ready',vehicleId,periodId:'period-'+vehicleId,entries:rows,eligible:[],tasks:[{code:'ENGINE_OIL',name:'เปลี่ยนน้ำมันเครื่อง'}],historyLimit:100}});
 });
 const docs:Record<string,any[]>={};
 const personalPlans:Record<string,{planMode:string;planRevision:number;personalKmInterval:number;dueKm:null}>={};
 await page.route('**/api/maintenance/*',async route=>{
  const {vehicleId,details}=route.request().postDataJSON();const rows=docs[vehicleId]??(docs[vehicleId]=[]);
  if(details.action==='record'&&!rows.some(d=>d.id===details.requestId))rows.push({id:details.requestId,type:details.type,expiresOn:details.expiresOn??null,effectiveFrom:null,state:'UNKNOWN',supersedesId:null,superseded:false,provider:details.provider??null,eventDate:null,taxYear:null,plan:details.plan??null,outcome:null,note:null,payments:[]});
  if(details.action==='setPlan'){expect(details.taskCode).toBe('ENGINE_OIL');expect(details.expectedRevision).toBe('0');personalPlans[vehicleId]={planMode:'INTERVAL',planRevision:1,personalKmInterval:Number(details.kmInterval),dueKm:null};}
  await route.fulfill({json:{status:'ready',vehicleId,periodId:'period-'+vehicleId,asOf:'2026-12-11',variantKnown:false,items:summaryFixture&&vehicleId===cars[0]?.id?[{code:'ENGINE_OIL',state:dashboardFixture?'DUE_SOON':'NOT_DUE',dueKm:425000,actualKm:420000,dueDate:null}]:[{code:'ENGINE_OIL',name:'เปลี่ยนน้ำมันเครื่อง',state:'UNKNOWN',reason:'VARIANT_UNKNOWN',dueDate:null,dueKm:null,lastServiceAt:null,actualKm:null,actualAt:null,evidence:null,...personalPlans[vehicleId]}],documents:summaryFixture&&vehicleId===cars[0]?.id?[{id:'tax-current-fixture',type:'ROAD_TAX',expiresOn:'2026-12-28',effectiveFrom:null,supersedesId:'tax-prior-fixture',superseded:false,state:'EXPIRING',provider:null,eventDate:null,taxYear:2026,plan:null,outcome:null,note:null,payments:[]},{id:'tax-prior-fixture',type:'ROAD_TAX',expiresOn:'2025-12-28',effectiveFrom:null,supersedesId:null,superseded:true,state:'EXPIRED',provider:null,eventDate:null,taxYear:2025,plan:null,outcome:null,note:null,payments:[]}]:rows,warranties:[],eligible:[]}});
 });
 await page.route('**/api/garage/identifiers/*',async r=>{if(r.request().url().endsWith('/write'))privateData=r.request().postDataJSON().details;await r.fulfill({json:{status:'ready',...privateData}});});
 await page.setViewportSize({width:390,height:844});
 const verified=page.waitForResponse(r=>r.url().endsWith('/api/identity/session')&&r.status()===200);
 await page.goto('/');await verified;console.log('UX_DIRECT_ENTRY_PROGRESS: authenticated home');
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();
 await expect(page.getByRole('button',{name:'เพิ่มรถ',exact:true})).toHaveCount(1);await expect(page.getByText(/ไม่ต้องกรอกทะเบียนหรือเลขตัวถัง/)).toBeVisible();await expect(page.getByRole('region',{name:'เริ่มใช้งานรถคันแรก'})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'})).toHaveCount(0);
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 await expect(page.getByRole('heading',{name:'โปรไฟล์ของฉัน'})).toBeVisible();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ: Facebook')).toBeVisible();
 await expect(page.getByRole('button',{name:'เชื่อมบัญชี LINE'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ขอรับข้อมูลบัญชี'})).toBeVisible();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toHaveCount(0);
 await page.getByRole('button',{name:'กลับหน้าหลัก'}).click();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();
 await expect(page.getByRole('button',{name:'เชื่อมบัญชี LINE'})).toHaveCount(0);
 await page.reload();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ: Facebook')).toBeVisible();
 await page.getByRole('button',{name:'กลับหน้าหลัก'}).click();
 await page.getByRole('button',{name:'เพิ่มรถ'}).click();
 await expect(page.getByLabel('เครื่องยนต์',{exact:true})).not.toBeVisible();
 await page.getByLabel('ยี่ห้อ',{exact:true}).fill('Nis');await page.getByRole('button',{name:'Nissan',exact:true}).click();
 await page.getByLabel('รุ่น',{exact:true}).fill('Alm');await page.getByRole('button',{name:'Almera',exact:true}).click();
 await page.getByLabel('ปีรถ (พ.ศ. หรือ ค.ศ.)').fill('2569');
 await page.getByLabel('รุ่นย่อย (ถ้าทราบ)').selectOption('almera-2026-e');
 await expect(page.getByRole('region',{name:'ข้อมูลจากรุ่นย่อยที่เลือก'})).toContainText('HRA0');
 await expect(page.getByRole('region',{name:'ข้อมูลจากรุ่นย่อยที่เลือก'})).toContainText('FWD');
 await page.getByLabel('ยี่ห้อ',{exact:true}).fill('Toy');await page.getByRole('button',{name:'Toyota',exact:true}).click();
 await page.getByLabel('รุ่น',{exact:true}).fill('Fort');await page.getByRole('button',{name:'Fortuner',exact:true}).click();
 await expect(page.getByRole('region',{name:'ข้อมูลจากรุ่นย่อยที่เลือก'})).toHaveCount(0);
 await page.getByLabel('ปีรถ (พ.ศ. หรือ ค.ศ.)').fill('2551');
 const firstUse=page.getByRole('region',{name:'เริ่มใช้งานรถคันแรก'});
 // UX12: actual SW activation cannot discard this unsaved form, including
 // controllerchange caused by a separate client rather than this tab's consent.
 const {readFileSync,writeFileSync}=await import('node:fs');const swFile='dist/sw.js',originalSw=readFileSync(swFile,'utf8');
 try{
  await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
  expect(await page.getByLabel('ยี่ห้อ',{exact:true}).evaluate(el=>parseFloat(getComputedStyle(el).fontSize))).toBeGreaterThanOrEqual(16);
  await page.evaluate(()=>{document.documentElement.dataset.ux12CurrentPage='dirty';});
  const oldController=await page.evaluateHandle(()=>navigator.serviceWorker.controller);
  writeFileSync(swFile,originalSw+'\n// UX12 isolated dirty form update '+Date.now()+'\n');
  await page.evaluate(async()=>{const reg=await navigator.serviceWorker.ready;await reg.update();});
  const update=page.getByRole('button',{name:'อัปเดตแอป',exact:true});await expect(update).toBeVisible({timeout:15000});
  await update.click();await expect(page.getByText('กรุณาบันทึกหรือยกเลิกรายการเดิมก่อนอัปเดต')).toBeVisible();
  // Since the online-first release the worker activates immediately, but only
  // the user may reload the document. Prove the controller really changed.
  await expect.poll(()=>page.evaluate(old=>!!navigator.serviceWorker.controller&&navigator.serviceWorker.controller!==old,oldController)).toBe(true);
  await expect(page.getByText('พร้อมเปิดเวอร์ชันใหม่ในหน้านี้เมื่อคุณสะดวก')).toBeVisible();

  await expect(page.locator('html')).toHaveAttribute('data-ux12-current-page','dirty');
  await expect(page.getByLabel('ยี่ห้อ',{exact:true})).toHaveValue('Toyota');await expect(page.getByLabel('รุ่น',{exact:true})).toHaveValue('Fortuner');
  await update.click();await expect(page.getByText('กรุณาบันทึกหรือยกเลิกรายการเดิมก่อนอัปเดต')).toBeVisible();
  await page.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();
  await expect(page.getByRole('heading',{name:'Toyota Fortuner'})).toBeVisible();
 await expect(firstUse).toBeVisible();await expect(firstUse.getByRole('button',{name:'ไว้ภายหลัง'})).toBeVisible();
 await firstUse.getByRole('button',{name:'เริ่มบันทึกเลขไมล์'}).click();const firstOdo=page.getByRole('region',{name:'บันทึกการใช้งานรถ'});await expect(firstOdo.getByLabel('เลขไมล์ (กม.)',{exact:true})).toBeVisible();await expect(firstOdo.getByLabel('เลขไมล์ (กม.)')).toHaveValue('');await firstOdo.getByRole('button',{name:'ยกเลิก'}).click();console.log('UX_DIRECT_ENTRY_PROGRESS: first-use odometer canceled');await page.getByRole('button',{name:'หน้าหลัก',exact:true}).click();await expect(page.getByRole('button',{name:'เลือกรถ Toyota Fortuner'})).toBeVisible();await expect(firstUse).toHaveCount(0);
  const reloaded=page.waitForEvent('framenavigated',{predicate:f=>f===page.mainFrame()});await update.click();await reloaded;
  await expect(page.getByRole('heading',{name:'Toyota Fortuner'})).toBeVisible();
  await expect(page.locator('html')).not.toHaveAttribute('data-ux12-current-page','dirty');
 // Keep the updated worker stable across both reloads; restoring early can trigger a second install.
 expect(cars[0]).toMatchObject({makeId:'make-toyota',modelId:'model-fortuner',variantId:null,modelYear:2008,engine:''});
 await page.getByRole('button',{name:'เพิ่มรถ'}).click();await page.getByText('ตั้งชื่อรถ / ข้อมูลเพิ่มเติม (ไม่บังคับ)',{exact:true}).click();await page.getByLabel('ชื่อรถ').fill('รถคันที่สอง');await page.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();
 await expect(page.getByRole('heading',{name:'รถคันที่สอง'})).toBeVisible();await expect(firstUse).toHaveCount(0);
 const first=page.getByRole('button',{name:'เลือกรถ Toyota Fortuner',exact:true});
 const second=page.getByRole('button',{name:'เลือกรถ รถคันที่สอง',exact:true});
 const menu=page.getByRole('navigation',{name:'เมนูงานรถ'});
 const go=async(label:string)=>{if(['ข้อมูลรถ','ประวัติที่ได้รับ','ผู้ที่เชื่อมโยงกับรถ'].includes(label)&&!await menu.locator('details').evaluate(el=>(el as HTMLDetailsElement).open))await menu.getByText('ข้อมูลและการจัดการรถ',{exact:true}).click();await menu.getByRole('button',{name:label==='เลขไมล์'?'เลขไมล์ล่าสุดและประวัติเลขไมล์':label,exact:true}).click();};
 const back=async()=>{await page.getByRole('button',{name:'กลับเมนูรถ'}).click();await expect(menu).toBeVisible();};
 const home=async()=>{await page.getByRole('button',{name:'หน้าหลัก',exact:true}).click();await expect(first).toBeVisible();};
 summaryFixture=true;await home();
 await expect(page.getByRole('article').filter({has:first}).getByTestId('vehicle-summary-เลขไมล์')).toContainText('420,000 กม.');await expect(page.getByRole('article').filter({has:first}).getByTestId('vehicle-summary-น้ำมันเครื่อง')).toContainText('อีก 5,000 กม.');await expect(page.getByRole('article').filter({has:first}).getByTestId('vehicle-summary-ภาษีรถ')).toContainText('17 วัน');await expect(page.getByRole('article').filter({has:first}).getByTestId('vehicle-summary-ประกันภัย')).toContainText('ยังไม่ระบุ');await expect(page.getByRole('article').filter({has:second}).getByTestId('vehicle-summary-เลขไมล์')).toContainText('ยังไม่ระบุ');
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 summaryFixture=false;
 await expect(menu).toHaveCount(0);
 await expect(page.getByRole('region',{name:'บันทึกการใช้งานรถ'})).toHaveCount(0);
 await page.route('**/api/evidence/capture',r=>r.fulfill({json:{status:'ready',items:[]}}));
 summaryFixture=true;dashboardFixture=true;
 await first.click();await expect(page.getByRole('button',{name:'เลือกภาพ',exact:true})).toHaveCount(0);await expect(menu).toBeVisible();await expect(menu.getByRole('region',{name:'บันทึกประจำวัน'}).getByRole('button')).toHaveCount(2);await expect(menu.getByRole('region',{name:'ดูแลและบำรุงรักษา'}).getByRole('button')).toHaveCount(3);await expect(menu.getByRole('region',{name:'เอกสารและความคุ้มครอง'}).getByRole('button')).toHaveCount(2);await expect(menu.locator('details')).not.toHaveAttribute('open','');await expect(menu.getByRole('button',{name:'เลขไมล์ล่าสุดและประวัติเลขไมล์'})).toBeVisible();await expect(menu.getByRole('button',{name:'ประวัติรถทั้งหมด',exact:true})).toBeVisible();
 const dashboard=page.getByRole('region',{name:'สรุปสถานะรถ'});
 const monthCost=dashboard.getByRole('button',{name:'ดูค่าใช้จ่ายเดือนนี้'});
 await expect(dashboard.getByRole('button',{name:'ดูเลขไมล์จริงล่าสุด'})).toContainText('420,000 กม.');
 await expect(dashboard.getByRole('button',{name:/เปลี่ยนน้ำมันเครื่อง/})).toContainText('ใกล้ถึงกำหนด');
 await expect(dashboard.getByRole('button',{name:/ภาษีรถ/})).toContainText('เหลือ 17 วัน');
 await expect(monthCost).toContainText('อ่านข้อมูลไม่ได้');
 await dashboard.getByRole('button',{name:'อัปเดตสรุปสถานะรถ'}).click();await expect(monthCost).toContainText('ยังไม่มีค่าใช้จ่าย');
 dashboardWrongPeriod=true;await dashboard.getByRole('button',{name:'อัปเดตสรุปสถานะรถ'}).click();await expect(monthCost).toContainText('อ่านข้อมูลไม่ได้');
 dashboardWrongPeriod=false;await dashboard.getByRole('button',{name:'อัปเดตสรุปสถานะรถ'}).click();await expect(monthCost).toContainText('ยังไม่มีค่าใช้จ่าย');
 await dashboard.getByRole('button',{name:/ภาษีรถ/}).click();await expect(page.getByRole('region',{name:'ภาษีและ พ.ร.บ.'})).toBeVisible();await expect(page.getByRole('article').filter({hasText:'มีรายการต่ออายุเชื่อมโยงแล้ว'})).toBeVisible();await expect(dashboard).toHaveCount(0);await back();
 summaryFixture=false;dashboardFixture=false;await expect(menu.getByRole('button',{name:'เลขไมล์ล่าสุดและประวัติเลขไมล์'})).toBeVisible();

 // A12 final presentation: actual native XLSX, empty vs recorded zero, scoped energy caveat.
 let emptyAnalytics=false;
 await page.route('**/api/analytics/list',async r=>{
  const p=r.request().postDataJSON();expect(p.vehicleId).toBe(cars[0].id);expect(p.details.action).toBe('list');
  const all=p.details.scope==='all', amount=all?'650.25':'500.00', vehicle={vid:cars[0].id,label:'Toyota Fortuner'};
  const totals=emptyAnalytics?[]:[{currency:'THB',amount,n:all?2:1}];
  await r.fulfill({json:{status:'ready',vehicleId:p.vehicleId,period:p.details.period,scope:p.details.scope,from:'2025-01-01T00:00:00Z',toExclusive:'2026-01-01T00:00:00Z',totals,categories:emptyAnalytics?[]:[{currency:'THB',code:'FUEL',name:'เชื้อเพลิง',amount:'500.00',n:1}],months:[],cars:totals.map(t=>({...t,...vehicle})),vehicles:[vehicle],distance:[{...vehicle,pid:'test-interval',lo:'2025-12-11T12:07:00Z',hi:'2025-12-13T08:08:00Z',km:47,cost_per_km:emptyAnalytics||all?'0.00':'10.64'}],fuel:[],energy:all?[{...vehicle,unit:'kWh',energy_type:'EV',n:1,known:1,quantity:'5.25',derived_count:0}]:[],services:[],serviceCash:[],economicTco:null,evEfficiency:null}});
 });
 await go('วิเคราะห์ค่าใช้จ่าย');const analytics=page.getByRole('region',{name:'วิเคราะห์ค่าใช้จ่าย'});
 await expect(analytics.getByText('500.00 บาท',{exact:true})).toBeVisible();
 await expect(analytics.getByText('10.64 บาท/กม. (ที่บันทึก)',{exact:true})).toBeVisible();
 await expect(analytics.getByText('ข้อมูลประสิทธิภาพเต็มถังถึงเต็มถังไม่เพียงพอ')).toBeVisible();
 await expect(analytics.getByText(/ปริมาณซื้อไฟไม่เท่ากับพลังงาน/)).toHaveCount(0);
 async function downloadAnalytics(){
  const pending=page.waitForEvent('download');await analytics.getByRole('button',{name:'ดาวน์โหลด Excel (.xlsx)'}).click();const workbook=await pending;
  const bytes=await readFile((await workbook.path())!);expect(bytes.readUInt32LE(0)).toBe(0x04034b50);expect(bytes.readUInt32LE(bytes.length-22)).toBe(0x06054b50);
  const parts:Record<string,string>={};let offset=0;
  while(offset+30<=bytes.length&&bytes.readUInt32LE(offset)===0x04034b50){
   const size=bytes.readUInt32LE(offset+18),nameLen=bytes.readUInt16LE(offset+26),extraLen=bytes.readUInt16LE(offset+28),start=offset+30+nameLen+extraLen;
   expect(start+size).toBeLessThanOrEqual(bytes.length);expect(bytes.readUInt16LE(offset+8)).toBe(0);
   parts[bytes.subarray(offset+30,offset+30+nameLen).toString('utf8')]=bytes.subarray(start,start+size).toString('utf8');offset=start+size;
  }
  const sheet=parts['xl/worksheets/sheet1.xml'];expect(sheet).toContain('SmartCarConnect | รายงานวิเคราะห์ค่าใช้จ่าย');expect(sheet).toContain('เวลาไทย');expect(sheet).toContain('mergeCell ref="A1:G1"');expect(sheet).toContain('state="frozen"');expect(sheet).not.toContain('<f>');expect(parts['xl/styles.xml']).toContain('FF087F6B');expect(parts['xl/_rels/workbook.xml.rels']).toContain('Target="styles.xml"');
  return {sheet,filename:workbook.suggestedFilename()};
 }
 emptyAnalytics=true;await analytics.getByRole('button',{name:'อัปเดตรายงาน'}).click();
 await expect(analytics.getByText('ไม่มีรายการค่าใช้จ่ายในช่วงนี้')).toBeVisible();
 await expect(analytics.getByText('ยังไม่มีรายการค่าใช้จ่ายที่บันทึก')).toBeVisible();
 await expect(analytics.getByText(/0.00 บาท\/กม\./)).toHaveCount(0);
 const emptyBook=await downloadAnalytics();expect(emptyBook.sheet).toContain('>รถคันนี้</t>');expect(emptyBook.sheet).toContain('ยังไม่มีรายการค่าใช้จ่ายที่บันทึก');expect(emptyBook.sheet).toContain('<v>47</v>');expect(emptyBook.sheet).not.toContain('กม./kWh');
 emptyAnalytics=false;await analytics.getByLabel('ขอบเขต').selectOption('all');
 await expect(analytics.getByText('650.25 บาท',{exact:true})).toBeVisible();
 await expect(analytics.getByText('0.00 บาท/กม. (ที่บันทึก)',{exact:true})).toBeVisible();
 await expect(analytics.getByText(/ยอดจ่ายสุทธิที่บันทึกเป็นศูนย์/)).toBeVisible();
 await expect(analytics.getByText(/ปริมาณซื้อไฟไม่เท่ากับพลังงาน/)).toBeVisible();
 await analytics.getByLabel('รูปแบบ').selectOption('year');
 await expect(analytics.getByRole('button',{name:'ดาวน์โหลด Excel (.xlsx)'})).toBeVisible();
 const allBook=await downloadAnalytics();expect(allBook.filename).toMatch(/^smartcarconnect-analytics-\d{4}\.xlsx$/);expect(allBook.sheet).toContain('<v>650.25</v>');expect(allBook.sheet).toContain('>รถทุกคัน</t>');expect(allBook.sheet).toContain('กม./kWh');expect(allBook.sheet).toContain('ยอดจ่ายสุทธิที่บันทึกเป็นศูนย์');
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await back();await page.unroute('**/api/analytics/list');


 const received=page.getByRole('region',{name:'ประวัติที่ได้รับจากเจ้าของเดิม'});
 await page.route('**/api/lifecycle/transfer',async r=>{const p=r.request().postDataJSON();expect(p.action).toBe('received');expect(p.vehicleId).toBe(cars[0].id);await r.fulfill({json:{status:'ready',vehicleId:p.vehicleId,received:[{id:'received-fixture',acceptedAt:'2026-01-01T00:00:00Z',snapshot:{vehicle:{make:'Toyota',model:'Fortuner'},facts:[{id:'odo-fixture',kind:'odometer',when:'2025-12-01T00:00:00Z',km:419000}]}}]}});});
 await go('ประวัติที่ได้รับ');await expect(received).toBeVisible();await expect(received.getByText(/419000 กม\./)).toBeVisible();await expect(received.getByRole('button',{name:/CSV|ดาวน์โหลด|ส่งออก/})).toHaveCount(0);await back();
 await page.unroute('**/api/lifecycle/transfer');
 let offerPulls=0;
 await page.route('**/api/catalog/offers',async r=>{const p=r.request().postDataJSON();expect(p.action).toBe('pull');expect(p.category).toBe('ENGINE_OIL');expect(typeof p.vehicleId).toBe('string');offerPulls++;await r.fulfill({json:{status:'ready',items:[],releaseReady:false,variantKnown:false}});});
 await go('สินค้าและอะไหล่');expect(offerPulls).toBe(0);
 await page.getByRole('button',{name:'ค้นหาสินค้าสำหรับรถคันนี้'}).click();
 await expect(page.getByText('ยังไม่เปิดรายการแนะนำจนกว่าการตรวจหลักฐานรถและสินค้าจริงจะครบ')).toBeVisible();
 expect(offerPulls).toBe(1);await back();
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await go('ข้อมูลรถ');await page.getByRole('button',{name:'แก้ไข'}).click();await page.getByLabel('ชื่อรถ').fill('รถหลัก');await page.getByRole('button',{name:'บันทึกข้อมูลรถ'}).click();await expect(page.getByRole('region',{name:'ข้อมูลรถ'})).toBeVisible();await back();
 await go('เลขไมล์');console.log('UX_DIRECT_ENTRY_PROGRESS: odometer menu entered');const usage=page.getByRole('region',{name:'บันทึกการใช้งานรถ'});await expect(usage.getByLabel('เลขไมล์ (กม.)',{exact:true})).toBeVisible();await expect(usage.getByRole('button',{name:'เติมน้ำมัน',exact:true})).toHaveCount(0);await usage.getByRole('button',{name:'ยกเลิก',exact:true}).click();await expect(usage.getByRole('button',{name:'บันทึกเลขไมล์'})).toBeVisible();await back();
 await go('เติมน้ำมัน / ชาร์จไฟ');
 const capturePanel=page.getByRole('region',{name:'ถ่ายภาพไว้ก่อน',exact:true});
 await expect(capturePanel.getByRole('button',{name:'ถ่ายภาพ · เติมน้ำมัน / ชาร์จไฟ',exact:true})).toBeEnabled();
 const cameraBox=await capturePanel.getByRole('button',{name:'ถ่ายภาพ · เติมน้ำมัน / ชาร์จไฟ',exact:true}).boundingBox();
 const galleryBox=await capturePanel.getByRole('button',{name:'เลือกภาพ',exact:true}).boundingBox();
 const pendingBox=await capturePanel.getByRole('button',{name:'รายการรอบันทึก (0)',exact:true}).boundingBox();
 expect(cameraBox).not.toBeNull();expect(galleryBox).not.toBeNull();expect(pendingBox).not.toBeNull();
 expect(Math.abs(cameraBox!.y-galleryBox!.y)).toBeLessThanOrEqual(1);
 expect(Math.abs(cameraBox!.y-pendingBox!.y)).toBeLessThanOrEqual(1);
 await expect(capturePanel.getByText(/จอดรถอย่างปลอดภัย/)).toHaveCount(0);
 // Repeated same-token SIGNED_IN on mobile foreground must not unmount the current view.
 const repeatAdmission=async()=>{const count=admissions;await page.evaluate(()=>{const session=JSON.parse(localStorage.getItem('sb-dlgqnjsyseshrsetdvte-auth-token')!);const channel=new BroadcastChannel('sb-dlgqnjsyseshrsetdvte-auth-token');channel.postMessage({event:'SIGNED_IN',session});channel.close();});await expect.poll(()=>admissions).toBeGreaterThan(count);};
 await repeatAdmission();await expect(usage).toBeVisible();await expect(menu).toHaveCount(0);
 await expect(usage.getByText('รถที่เลือก · รถหลัก')).toBeVisible();await expect(usage.getByRole('button',{name:'บันทึกเลขไมล์'})).toHaveCount(0);
 await expect(usage.getByRole('button',{name:'เติมน้ำมัน',exact:true})).toHaveCount(0);
 await expect(usage.getByRole('button',{name:'ชาร์จไฟ',exact:true})).toHaveCount(0);
 await expect(usage.getByRole('button',{name:'บันทึกค่าไฟแทน',exact:true})).toBeVisible();
 await expect(usage.getByLabel('ยอดเงิน (บาท)')).toBeVisible();
 await usage.getByLabel('ยอดเงิน (บาท)').fill('500');
 const primaryKm=usage.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ',{exact:true});await expect(primaryKm).toBeVisible();await expect(primaryKm).toHaveValue('');await expect(primaryKm).toHaveJSProperty('required',false);await expect(usage.getByLabel('สถานี',{exact:true})).toHaveCount(0);await primaryKm.fill('435132');await usage.getByRole('button',{name:'เพิ่มรายละเอียด (ไม่บังคับ)'}).click();await expect(primaryKm).toHaveCount(1);await expect(primaryKm).toHaveValue('435132');await usage.getByRole('button',{name:'ซ่อนรายละเอียด'}).click();await expect(primaryKm).toBeVisible();await expect(primaryKm).toHaveValue('435132');await primaryKm.fill('');
 await usage.getByRole('button',{name:'เพิ่มรายละเอียด (ไม่บังคับ)'}).click();await usage.getByRole('combobox',{name:/^ชนิดเชื้อเพลิง/}).selectOption('DIESEL');await usage.getByLabel('สถานี',{exact:true}).fill('สถานีทดสอบ');await expect(usage.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ',{exact:true})).toHaveValue('');
 await usage.getByRole('button',{name:'บันทึก',exact:true}).click();await expect(usage.getByRole('alert')).toBeVisible();
 await page.getByRole('button',{name:'หน้าหลัก',exact:true}).click();await expect(usage.getByRole('button',{name:'ตรวจสอบ / บันทึกรายการเดิม'})).toBeVisible();await expect(menu).toHaveCount(0);
 await repeatAdmission();await expect(usage.getByRole('button',{name:'ตรวจสอบ / บันทึกรายการเดิม'})).toBeVisible();
 await expect(usage.getByLabel('ยอดเงิน (บาท)')).toHaveValue('500');await context.setOffline(true);await expect(usage).toHaveCount(0);await context.setOffline(false);
 await expect(usage.getByRole('status')).toContainText('ตรวจสอบแล้ว รายการก่อนหน้าบันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ');expect(usageWrites).toBe(1);await expect(usage.getByRole('button',{name:'ตรวจสอบ / บันทึกรายการเดิม'})).toHaveCount(0);await expect(usage.getByText('500.00 บาท')).toHaveCount(1);
 await usage.getByRole('button',{name:'เติมน้ำมันรายการใหม่',exact:true}).click();await expect(usage.getByLabel('ยอดเงิน (บาท)')).toHaveValue('');
 await usage.getByRole('group',{name:'ชนิดเชื้อเพลิงที่เคยใช้'}).getByRole('button',{name:'ดีเซล',exact:true}).click();
 await expect(usage.getByRole('combobox',{name:/^ชนิดเชื้อเพลิง/})).toHaveValue('DIESEL');await expect(usage.getByLabel('สถานี',{exact:true})).toHaveValue('');
 await usage.getByRole('group',{name:'สถานีที่เคยใช้'}).getByRole('button',{name:'สถานีทดสอบ'}).click();
 await expect(usage.getByLabel('สถานี',{exact:true})).toHaveValue('สถานีทดสอบ');await expect(usage.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ',{exact:true})).toHaveValue('');await usage.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 await usage.getByRole('button',{name:'เติมน้ำมันรายการใหม่',exact:true}).click();
 await usage.getByRole('button',{name:'บันทึกค่าไฟแทน',exact:true}).click();
 await expect(usage.getByRole('heading',{name:'ชาร์จไฟ',exact:true})).toBeVisible();
 await expect(usage.getByRole('button',{name:'กลับไปบันทึกน้ำมัน',exact:true})).toBeVisible();
 await expect(usage.getByRole('group',{name:'สถานีที่เคยใช้'})).toHaveCount(0);
 await expect(primaryKm).toBeVisible();await expect(primaryKm).toHaveValue('');await expect(primaryKm).toHaveJSProperty('required',false);
 await usage.getByRole('button',{name:'กลับไปบันทึกน้ำมัน',exact:true}).click();
 await expect(usage.getByRole('heading',{name:'เติมเชื้อเพลิง',exact:true})).toBeVisible();
 await usage.getByRole('button',{name:'ยกเลิก',exact:true}).click();await back();console.log('UX_DIRECT_ENTRY_PROGRESS: odometer form canceled');
 await expect(monthCost).toContainText('500.00 บาท');firstExpenseListUnavailable=true;await monthCost.click();const expenses=page.getByRole('region',{name:'บัญชีค่าใช้จ่ายรถ'});await expect(dashboard).toHaveCount(0);
 await expect(expenses.getByText('500.00 บาท',{exact:true})).toHaveCount(2);
 await expect(expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)')).toBeVisible();await expenses.getByRole('combobox',{name:/^หมวดค่าใช้จ่าย/}).selectOption('CAR_WASH');await expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)').fill('150.25');await expenses.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ').fill('420100');await context.setOffline(true);await expect(expenses).toHaveCount(0);await context.setOffline(false);await expect(expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)')).toHaveValue('150.25');expect(expenseRequestId).toBeUndefined();await expect(expenses.getByLabel('เลขไมล์จริง (กม.) — ไม่บังคับ')).toHaveValue('420100');await expenses.getByRole('button',{name:'บันทึกค่าใช้จ่าย',exact:true}).click();await expect(expenses.getByRole('alert')).toBeVisible();await expenses.getByRole('button',{name:'ตรวจสอบ / บันทึกค่าใช้จ่ายเดิม'}).click();await expect(expenses.getByText('650.25 บาท',{exact:true})).toBeVisible();await expect(expenses.getByText('150.25 บาท',{exact:true})).toHaveCount(1);
 await expenses.getByRole('button',{name:'บันทึกค่าใช้จ่าย'}).click();await expect(expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)')).toHaveValue('');
 await expenses.getByRole('group',{name:'หมวดที่ใช้บ่อยในช่วงที่เลือก'}).getByRole('button',{name:'ล้างรถ'}).click();await expect(expenses.getByRole('combobox',{name:/^หมวดค่าใช้จ่าย/})).toHaveValue('CAR_WASH');await expenses.getByRole('button',{name:'ยกเลิก',exact:true}).click();await back();console.log('UX_DIRECT_ENTRY_PROGRESS: expense recovery and cancel complete');
 await go('ซ่อมบำรุง');const services=page.getByRole('region',{name:'ประวัติซ่อมบำรุง'});
 await expect(services.getByLabel('งานที่ทำ',{exact:true})).toBeVisible();await services.getByLabel('งานที่ทำ',{exact:true}).fill('เปลี่ยนถ่ายน้ำมันเครื่อง');await services.getByLabel('ยอดจ่ายใหม่ (บาท)').fill('250.00');await services.getByText('รายละเอียดเพิ่มเติม / เชื่อมค่าใช้จ่ายเดิม',{exact:true}).click();await services.getByLabel('อู่ / ศูนย์บริการ',{exact:true}).fill('อู่ทดสอบ');await services.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน').fill('420001');await services.getByLabel(/ระยะถึงรอบถัดไป/).fill('7500');await services.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();await expect(services.getByRole('alert')).toBeVisible();await services.getByRole('button',{name:'ตรวจสอบ / บันทึกรายการเดิม'}).click();await expect(services.getByText('บันทึกงานซ่อมบำรุงสำเร็จ')).toBeVisible();await expect(services.getByRole('heading',{name:'เปลี่ยนถ่ายน้ำมันเครื่อง'})).toBeVisible();
 await services.getByRole('button',{name:'บันทึกงานซ่อมบำรุง'}).click();await expect(services.getByLabel('งานที่ทำ',{exact:true})).toHaveValue('');
 await services.getByRole('group',{name:'งานที่เคยบันทึก'}).getByRole('button',{name:'เปลี่ยนถ่ายน้ำมันเครื่อง'}).click();await expect(services.getByLabel('งานที่ทำ',{exact:true})).toHaveValue('เปลี่ยนถ่ายน้ำมันเครื่อง');
 await services.getByText('รายละเอียดเพิ่มเติม / เชื่อมค่าใช้จ่ายเดิม',{exact:true}).click();await services.getByRole('group',{name:'อู่ / ศูนย์บริการที่เคยใช้'}).getByRole('button',{name:'อู่ทดสอบ'}).click();await expect(services.getByLabel('อู่ / ศูนย์บริการ',{exact:true})).toHaveValue('อู่ทดสอบ');await expect(services.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน')).toHaveValue('');await expect(services.getByLabel('ยอดจ่ายใหม่ (บาท)')).toHaveValue('');await services.getByRole('button',{name:'ยกเลิก',exact:true}).click();await back();console.log('UX_DIRECT_ENTRY_PROGRESS: service recovery and cancel complete');
 await go('แผนดูแลรถ');const plan=page.getByRole('region',{name:'แผนดูแลรถ'});await expect(plan.getByText('ยังไม่ยืนยันรุ่นย่อยของรถ',{exact:true})).toBeVisible();await expect(plan.getByRole('button',{name:'บันทึกข้อมูลกำหนดหมดอายุ'})).toHaveCount(0);await expect(plan.getByLabel('เปลี่ยนทุก (กม.)')).toHaveCount(0);await plan.getByRole('button',{name:'ตั้งแผนส่วนตัว'}).first().click();const oilChoice=plan.getByLabel('เปลี่ยนทุก (กม.)');await expect(oilChoice).toBeVisible();const quick=plan.getByRole('group',{name:'ตัวเลือกระยะทางด่วน'});await expect(quick.getByRole('button')).toHaveCount(3);await expect(oilChoice).toHaveValue('');for(const [label,value] of [['5,000','5000'],['10,000','10000'],['12,000','12000']]){await quick.getByRole('button',{name:label,exact:true}).click();await expect(oilChoice).toHaveValue(value);}await oilChoice.fill('7500');await plan.getByRole('button',{name:'บันทึกแผนส่วนตัว'}).click();await expect(plan.getByText('บันทึกแผนส่วนตัวสำเร็จ')).toBeVisible();await expect(plan.getByText('รอบส่วนตัว · 7,500 กม.')).toBeVisible();await expect(plan.getByLabel('เปลี่ยนทุก (กม.)')).toHaveCount(0);await back();console.log('UX_DIRECT_ENTRY_PROGRESS: maintenance plan saved and canceled');
 const careCalls:any[]=[];let careAdmitted=true;
 const careItems=[
  {id:'care-oil',title:'น้ำมันเครื่อง A',vehiclePeriodId:'period-'+cars[0].id,url:'https://shopee.co.th/product/123/501'},
  {id:'care-filter',title:'กรองน้ำมันเครื่อง A',vehiclePeriodId:'period-'+cars[0].id,url:'https://shopee.co.th/product/123/502'},
  {id:'care-other',title:'น้ำมันเครื่อง B',vehiclePeriodId:'period-'+cars[1].id,url:'https://shopee.co.th/product/123/503'},
  {id:'care-unrelated',title:'ไฟฉาย A',vehiclePeriodId:'period-'+cars[0].id,url:'https://shopee.co.th/product/123/504'},
  {id:'care-unassociated',title:'น้ำมันเครื่อง ไม่ผูกกับรถ',vehiclePeriodId:null,url:'https://shopee.co.th/product/123/505'}
 ].map(i=>({...i,category:null,scope:'VEHICLE',revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null}));
 await context.route('https://shopee.co.th/**',r=>r.fulfill({body:'original care fixture'}));
 await page.route('**/api/saved-products',async r=>{const p=r.request().postDataJSON();careCalls.push(p);const item=careItems.find(i=>i.id===p.id);await r.fulfill({json:{status:'ready',items:careAdmitted?careItems:careItems.map(i=>({...i,vehiclePeriodId:i.vehiclePeriodId==='period-'+cars[0].id?null:i.vehiclePeriodId})),ownedVehicles:careAdmitted?[{periodId:'period-'+cars[0].id,title:'รถหลัก'},{periodId:'period-'+cars[1].id,title:'รถคันที่สอง'}]:[{periodId:'period-'+cars[1].id,title:'รถคันที่สอง'}],categories:[],...(p.action==='click'&&item?{reorder:{originalUrl:item.url,effectiveUrl:item.url,source:'ORIGINAL',disclosure:null}}:{})}});});
 await go('แผนดูแลรถ');await expect(plan.getByText('รอบส่วนตัว · 7,500 กม.')).toBeVisible();expect(careCalls).toHaveLength(0);expect(offerPulls).toBe(1);
 // Enter the current editor explicitly before checking cancellation and view-only management.
 const openPlanEditor=async()=>{
  await plan.getByRole('button',{name:'ตั้งแผนส่วนตัว',exact:true}).first().click();
  await expect(oilChoice).toHaveValue('7500');
 };
 await openPlanEditor();
 await plan.getByRole('button',{name:'ยกเลิก',exact:true}).click();console.log('UX_DIRECT_ENTRY_PROGRESS: plan editor canceled before viewing saved products');
 await plan.getByRole('button',{name:'ดูสินค้าที่บันทึกสำหรับงานนี้'}).click();console.log('UX_CARE_PROGRESS: opened saved products');
 const care=page.getByRole('region',{name:'สินค้าที่บันทึกสำหรับงานดูแลรถ'});
 await expect(care.getByRole('button',{name:/^ซื้อซ้ำ /})).toHaveCount(2);
 await expect(care.getByRole('button',{name:'ซื้อซ้ำ น้ำมันเครื่อง A'})).toBeVisible();console.log('UX_CARE_PROGRESS: authorized list rendered');
 await expect(care.getByRole('button',{name:'ซื้อซ้ำ น้ำมันเครื่อง B'})).toHaveCount(0);
 await expect(care.getByText('ยังไม่ยืนยันความเข้ากันได้',{exact:true})).toHaveCount(2);
 expect(careCalls.map(p=>p.action)).toEqual(['list']);expect(offerPulls).toBe(1);
 console.log('UX_CARE_PROGRESS: before reorder popup');const popupEvent=context.waitForEvent('page');await care.getByRole('button',{name:'ซื้อซ้ำ น้ำมันเครื่อง A'}).click();const popup=await popupEvent;await popup.waitForURL(careItems[0].url);await popup.close();expect(careCalls.at(-1).id).toBe('care-oil');expect(careCalls.at(-1).preferOriginal).toBe(false);
 await care.getByRole('button',{name:'ตรวจสินค้าที่มีหลักฐานตรงรุ่น'}).click();expect(offerPulls).toBe(1);
 await care.getByRole('button',{name:'ค้นหาสินค้าสำหรับรถคันนี้'}).click();await expect(care.getByText('ยังไม่เปิดรายการแนะนำจนกว่าการตรวจหลักฐานรถและสินค้าจริงจะครบ')).toBeVisible();console.log('UX_CARE_PROGRESS: saved item checks complete');expect(offerPulls).toBe(2);
 await care.getByRole('button',{name:'กลับแผนดูแลรถ'}).click();await expect(plan.getByText('รอบส่วนตัว · 7,500 กม.')).toBeVisible();
 careAdmitted=false;await openPlanEditor();await plan.getByRole('button',{name:'ยกเลิก',exact:true}).click();console.log('UX_CARE_PROGRESS: canceled reopened plan editor before denied view');await plan.getByRole('button',{name:'ดูสินค้าที่บันทึกสำหรับงานนี้'}).click();await expect(care.getByText('ไม่สามารถยืนยันสิทธิ์รถคันนี้ในปัจจุบัน')).toBeVisible();await expect(care.getByRole('button',{name:/^ซื้อซ้ำ /})).toHaveCount(0);await expect(care.getByRole('button',{name:'ตรวจสินค้าที่มีหลักฐานตรงรุ่น'})).toHaveCount(0);console.log('UX_CARE_PROGRESS: denied read verified');
 await care.getByRole('button',{name:'กลับแผนดูแลรถ'}).click();await expect(plan.getByText('รอบส่วนตัว · 7,500 กม.')).toBeVisible();await back();await page.unroute('**/api/saved-products');console.log('UX_DIRECT_ENTRY_PROGRESS: plan product checks complete');
 await go('ภาษีและ พ.ร.บ.');const tax=page.getByRole('region',{name:'ภาษีและ พ.ร.บ.'});await expect(plan).toHaveCount(0);
 await expect(tax.getByRole('combobox',{name:'ประเภท',exact:true})).toBeVisible();await tax.getByRole('combobox',{name:'ประเภท',exact:true}).selectOption('COMPULSORY_INSURANCE');await tax.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();await expect(tax.getByRole('article').filter({hasText:'พ.ร.บ.'})).toBeVisible();await expect(tax.getByText('หมดอายุ ไม่ทราบ',{exact:true})).toBeVisible();await back();
 await go('ประกันภัย');const insurance=page.getByRole('region',{name:'ประกันภัย'});await expect(insurance.getByRole('combobox',{name:'ประเภท',exact:true})).toHaveValue('VOLUNTARY_INSURANCE');await insurance.getByLabel('หน่วยงาน / บริษัท / สถานที่',{exact:true}).fill('บริษัททดสอบ');await insurance.getByLabel('ประเภท / แผนประกัน',{exact:true}).fill('แผนทดสอบ');await insurance.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();await expect(insurance.getByRole('article').filter({hasText:'ประกันภัยสมัครใจ'})).toBeVisible();await expect(insurance.getByRole('article').filter({hasText:'พ.ร.บ.'})).toHaveCount(0);
 await insurance.getByRole('button',{name:'บันทึกข้อมูลกำหนดหมดอายุ'}).click();await expect(insurance.getByLabel('วันหมดอายุ',{exact:true})).toHaveValue('');await insurance.getByRole('group',{name:'หน่วยงาน / บริษัทที่เคยใช้'}).getByRole('button',{name:'บริษัททดสอบ'}).click();await insurance.getByRole('group',{name:'แผนประกันที่เคยใช้'}).getByRole('button',{name:'แผนทดสอบ'}).click();await expect(insurance.getByLabel('หน่วยงาน / บริษัท / สถานที่',{exact:true})).toHaveValue('บริษัททดสอบ');await expect(insurance.getByLabel('ประเภท / แผนประกัน',{exact:true})).toHaveValue('แผนทดสอบ');await expect(insurance.getByLabel('วันหมดอายุ',{exact:true})).toHaveValue('');await expect(insurance.getByLabel('ยอดจ่ายใหม่ (บาท)')).toHaveValue('');await insurance.getByRole('button',{name:'ยกเลิก',exact:true}).click();await back();console.log('UX_DIRECT_ENTRY_PROGRESS: tax and insurance direct-entry checks complete');
 await expect(monthCost).toContainText('900.25 บาท');await go('ค่าใช้จ่าย');await expect(expenses.getByText('900.25 บาท',{exact:true})).toBeVisible();const csv=page.waitForEvent('download');await expenses.getByRole('button',{name:'CSV'}).click();expect((await csv).suggestedFilename()).toMatch(/smartcarconnect-expenses-/);await back();
 await go('ประวัติรถทั้งหมด');const timeline=page.getByRole('region',{name:'ประวัติรถทั้งหมด'});
 await expect(timeline.getByText('900.25 บาท',{exact:true})).toBeVisible();await expect(timeline.getByText('500.00 บาท',{exact:true})).toHaveCount(1);
 await expect(timeline.getByRole('button',{name:/เปลี่ยนถ่ายน้ำมันเครื่อง/})).toContainText('ยอดจ่ายอยู่ในบัญชีค่าใช้จ่าย');await expect(timeline.getByRole('button',{name:/เปลี่ยนถ่ายน้ำมันเครื่อง/})).not.toContainText('250.00');
 await expect(timeline.getByRole('heading',{name:'ไม่ทราบวันที่ดำเนินการ',exact:true})).toBeVisible();await expect(timeline.getByRole('button',{name:/ประกันภัยสมัครใจ/})).toBeVisible();
 await timeline.getByLabel('ประเภทประวัติรถ').selectOption('energy');await expect(timeline.getByRole('button',{name:/เติมน้ำมัน.*500/})).toBeVisible();await expect(timeline.getByRole('button',{name:/เปลี่ยนถ่ายน้ำมันเครื่อง/})).toHaveCount(0);
 await timeline.getByLabel('ประเภทประวัติรถ').selectOption('all');timelineWrongPeriod=true;await timeline.getByRole('button',{name:'อัปเดตประวัติ'}).click();await expect(timeline.getByRole('alert')).toContainText('ค่าใช้จ่าย');await expect(timeline.getByText('900.25 บาท',{exact:true})).toHaveCount(0);
 timelineWrongPeriod=false;await timeline.getByRole('button',{name:'อัปเดตประวัติ'}).click();await expect(timeline.getByText('900.25 บาท',{exact:true})).toBeVisible();
 await timeline.getByRole('button',{name:/เปลี่ยนถ่ายน้ำมันเครื่อง/}).click();await expect(services).toBeVisible();await back();await home();
 await second.click();await expect(monthCost).toContainText('ยังไม่มีค่าใช้จ่าย');await expect(dashboard.getByRole('button',{name:'ดูเลขไมล์จริงล่าสุด'})).toContainText('ยังไม่ระบุ');await expect(dashboard).not.toContainText('900.25 บาท');await go('ประวัติรถทั้งหมด');await expect(timeline.getByText('ยังไม่มีค่าใช้จ่าย',{exact:true})).toBeVisible();await expect(timeline.getByText('900.25 บาท',{exact:true})).toHaveCount(0);await expect(timeline.getByRole('button',{name:/เปลี่ยนถ่ายน้ำมันเครื่อง/})).toHaveCount(0);await back();await go('เติมน้ำมัน / ชาร์จไฟ');await expect(usage.getByText('รถที่เลือก · รถคันที่สอง')).toBeVisible();await expect(usage.getByText('500.00 บาท')).toHaveCount(0);await expect(usage.getByLabel('ยอดเงิน (บาท)')).toBeVisible();await expect(usage.getByRole('group',{name:'ชนิดเชื้อเพลิงที่เคยใช้'})).toHaveCount(0);await expect(usage.getByRole('group',{name:'สถานีที่เคยใช้'})).toHaveCount(0);await usage.getByRole('button',{name:'ยกเลิก',exact:true}).click();await expect(usage.getByRole('button',{name:'เติมน้ำมันรายการใหม่',exact:true})).toBeVisible();await back();
 await go('ค่าใช้จ่าย');await expect(expenses.getByText('ยังไม่มีค่าใช้จ่าย')).toBeVisible();await expect(expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)')).toBeVisible();await expenses.getByRole('button',{name:'ยกเลิก',exact:true}).click();await expenses.getByLabel('ขอบเขต').selectOption('all');await expect(expenses.getByText('900.25 บาท',{exact:true})).toBeVisible();await expenses.getByRole('button',{name:'บันทึกค่าใช้จ่าย'}).click();await expect(expenses.getByRole('group',{name:'หมวดที่ใช้บ่อยในช่วงที่เลือก'})).toHaveCount(0);await expenses.getByRole('button',{name:'ยกเลิก',exact:true}).click();await back();
 await go('ซ่อมบำรุง');await expect(services.getByText('ยังไม่มีประวัติซ่อมบำรุง')).toBeVisible();await back();await go('ภาษีและ พ.ร.บ.');await expect(tax.getByText('ยังไม่มีข้อมูลวันหมดอายุ')).toBeVisible();await home();
 await first.click();await go('เติมน้ำมัน / ชาร์จไฟ');await expect(usage.getByText('500.00 บาท')).toHaveCount(1);await back();
 await go('ข้อมูลรถ');await page.getByRole('button',{name:'ข้อมูลส่วนตัว'}).click();await page.getByLabel('ทะเบียนรถ').fill('TEST-123');await page.getByLabel('เลขตัวถัง / VIN').fill('TESTVIN123');await page.getByRole('button',{name:'บันทึกข้อมูลส่วนตัว'}).click();await expect(page.getByRole('region',{name:'ข้อมูลรถ'})).toBeVisible();await expect(page.getByText('TEST-123')).toHaveCount(0);
 await page.reload({waitUntil:'domcontentloaded',timeout:15000});await expect(page.getByRole('region',{name:'ข้อมูลรถ'})).toBeVisible();await expect(menu).toHaveCount(0);await expect(first).toHaveCount(0);await expect(page.getByLabel('ทะเบียนรถ')).toHaveCount(0);await page.getByRole('button',{name:'ข้อมูลส่วนตัว'}).click();await expect(page.getByLabel('ทะเบียนรถ')).toHaveValue('TEST-123');
 await context.setOffline(true);await expect(page.getByText(/ออฟไลน์ — สำรวจหน้าแอปได้/)).toBeVisible();await expect(page.getByLabel('ทะเบียนรถ')).toHaveCount(0);await expect(first).toHaveCount(0);await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 await context.setOffline(false);await expect(page.getByRole('region',{name:'ข้อมูลรถ'})).toBeVisible();await expect(page.getByLabel('ทะเบียนรถ')).toHaveCount(0);
 await home();await page.reload({waitUntil:'domcontentloaded',timeout:15000});await expect(first).toBeVisible();await expect(menu).toHaveCount(0);
 await first.click();await go('ค่าใช้จ่าย');await expect(expenses.getByText('900.25 บาท',{exact:true})).toBeVisible();await expenses.getByRole('button',{name:'บันทึกค่าใช้จ่าย'}).click();await expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)').fill('987.65');admissionStatus=401;await repeatAdmission();await expect(expenses).toHaveCount(0);await expect(page.getByText(/เซสชันไม่ผ่านการตรวจสอบ/)).toBeVisible();expect(await page.evaluate(()=>sessionStorage.getItem('scc-work-location-v1'))).toBeNull();
 // A later successful admission of the same account must not resurrect a revoked draft.
 admissionStatus=200;await context.setOffline(true);await context.setOffline(false);await expect(first).toBeVisible();await first.click();await go('ค่าใช้จ่าย');await expect(expenses.getByText('900.25 บาท',{exact:true})).toBeVisible();await expect(expenses.getByLabel('ยอดค่าใช้จ่าย (บาท)')).toHaveValue('');
 }finally{writeFileSync(swFile,originalSw);}
});

test('curated owner draft retry preserves exact request across page reload; ordinary owner hidden',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'curation-fixture',providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 let admitted=false;let first:Record<string,unknown>|null=null;const items:any[]=[];
 const result=()=>({status:'ready',items,categories:[{code:'WIPER',name:'ใบปัดน้ำฝน'}],truncated:false});
 await page.route('**/api/catalog/curated',async r=>{
  if(!admitted){await r.fulfill({status:403,json:{error:'catalog_denied'}});return;}
  const p=r.request().postDataJSON();
  if(p.action==='list'){await r.fulfill({json:result()});return;}
  expect(p.action).toBe('create');
  if(!first){first=p;items.push({...p,id:p.requestId,status:'DRAFT',revision:1,evidenceStatus:'UNVERIFIED'});await r.fulfill({status:503,json:{error:'catalog_unavailable'}});return;}
  expect(p).toEqual(first);await r.fulfill({json:result()});
 });
 await page.route('**/api/admin/member-overview',r=>r.fulfill(admitted?{json:{status:'ready',counts:{registered:8,enabled:8,newToday:2,new7d:8,new30d:8,activeVehicles:4,withPersonalVehicle:null,withCareRecord:null,withSavedProduct:null},asOf:'2026-12-13T12:00:00Z',minimumCohort:5}}:{status:403,json:{error:'overview_denied'}}));
 let teamCalls=0;let team:any[]=[];
 await page.route('**/api/admin/team',async r=>{
  teamCalls++;const p=r.request().postDataJSON();
  if(!admitted){await r.fulfill({status:403,json:{error:'team_denied'}});return;}
  if(p.action==='grant'){expect(p.role).toBe('STAFF');team=[{accountId:p.accountId,role:p.role,assignmentId:p.requestId,active:true}];}
  if(p.action==='revoke'){expect(p.assignmentId).toBe(team[0].assignmentId);team[0].active=false;}
  await r.fulfill({json:{status:'ready',role:'OWNER',members:team}});
 });
 await page.goto('/');
 // Wait for the unified ordinary-user admission and real rendered garage before opening profile.
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await expect.poll(()=>teamCalls).toBeGreaterThan(0);
 await expect(page.getByRole('region',{name:'เลือกพื้นที่ใช้งาน'})).toHaveCount(0);
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 await expect(page.getByRole('heading',{name:'โปรไฟล์ของฉัน',exact:true})).toBeVisible();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ:',{exact:false})).toBeVisible();await expect(page.getByRole('button',{name:'คลังสินค้าคัดสรร',exact:true})).toHaveCount(0);await expect(page.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน',exact:true})).toHaveCount(0);
 await page.goto('/admin');await expect(page.getByText('ยังไม่ได้รับสิทธิ์หลังบ้าน')).toBeVisible();
 admitted=true;await page.getByRole('button',{name:'ตรวจสอบสิทธิ์อีกครั้ง'}).click();
 const nav=page.locator('#platform-navigation'),menu=page.getByRole('button',{name:'เมนู',exact:true});
 const openNav=async()=>{await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();if(await menu.isVisible()&&await menu.getAttribute('aria-expanded')==='false')await menu.click();await expect(nav).toBeVisible();};
 await openNav();await page.getByRole('button',{name:'จัดการทีมงาน'}).click();
 await page.getByLabel('Account ID พนักงาน').fill('00000000-0000-4000-8000-000000000099');
 page.once('dialog',d=>d.accept());await page.getByRole('button',{name:'เพิ่มทีมงาน'}).click();
 await expect(page.getByText('พนักงานจัดทำฉบับร่าง · ใช้งาน')).toBeVisible();
 page.once('dialog',d=>d.accept());await page.getByRole('button',{name:'ยกเลิกสิทธิ์',exact:true}).click();
 await expect(page.getByText('พนักงานจัดทำฉบับร่าง · ยกเลิกสิทธิ์แล้ว')).toBeVisible();
 await openNav();await page.getByRole('button',{name:'คลังสินค้าคัดสรร',exact:true}).click();await page.getByRole('button',{name:'เพิ่มสินค้า'}).click();
 for(const [label,value] of [['ชื่อสินค้า','Synthetic wiper'],['URL รายการจำหน่ายจริง','https://example.test/item'],['ตัวเลือกสินค้า (หรือไม่มีตัวเลือก)','Synthetic variant'],['รถ/รุ่นปี/สเปกที่ต้องตรวจสอบ','Synthetic fitment'],['URL หลักฐานอ้างอิง','https://example.test/evidence'],['ที่มาและสิทธิ์การใช้ข้อมูล/รูปภาพ','Synthetic only']])await page.getByLabel(label,{exact:true}).fill(value);
 await page.getByRole('button',{name:'บันทึกฉบับร่าง'}).click();await expect(page.getByRole('button',{name:'ลองอีกครั้งด้วยรายการเดิม'})).toBeVisible();
 await page.reload();
 await page.getByRole('button',{name:'ลองอีกครั้งด้วยรายการเดิม'}).click();await expect(page.getByText('บันทึกเรียบร้อย')).toBeVisible();
 await expect(page.getByText('Synthetic wiper',{exact:true})).toHaveCount(1);expect(items.length).toBe(1);
 await expect(page.getByText('ฉบับร่าง — รอตรวจหลักฐาน')).toBeVisible();
 await page.goto('/');await expect(page.getByRole('region',{name:'เลือกพื้นที่ใช้งาน'})).toBeVisible();await page.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน · เจ้าของแพลตฟอร์ม',exact:true}).click();await expect(page).toHaveURL(/\/admin$/);await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 await openNav();await expect(nav.getByRole('button',{name:'ภาพรวมแพลตฟอร์ม'})).toHaveAttribute('aria-current','page');
 const overview=page.getByRole('region',{name:'ภาพรวมแพลตฟอร์ม'});
 await expect(overview.getByText('บัญชีที่ลงทะเบียน',{exact:true})).toBeVisible();
 await expect(overview.getByText('สมาชิกใหม่วันนี้',{exact:true}).locator('..')).toContainText('2');
 await expect(overview.getByText('บัญชีที่ลงทะเบียน',{exact:true}).locator('..')).toContainText('8');
 await expect(overview.getByText('ไม่แสดง',{exact:true})).toHaveCount(3);
 await expect(overview.getByText('ข้อมูลรายบุคคล',{exact:true})).toHaveCount(0);
 await page.setViewportSize({width:360,height:780});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await page.setViewportSize({width:1280,height:800});
 await nav.getByRole('button',{name:'คลังสินค้าคัดสรร'}).click();
 const catalog=page.getByRole('region',{name:'คลังสินค้าคัดสรร'});
 await expect(nav.getByRole('button',{name:'คลังสินค้าคัดสรร'})).toHaveAttribute('aria-current','page');
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).not.toBeVisible();
 await page.getByText('บัญชีของฉัน',{exact:true}).click();await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toBeVisible();
 await page.getByText('บัญชีของฉัน',{exact:true}).click();
 await expect(catalog.getByText('Synthetic wiper',{exact:true})).toBeVisible();
 await catalog.getByRole('textbox',{name:'ค้นหาสินค้า'}).fill('unmatched');await expect(catalog.getByText('ไม่พบสินค้าตามตัวกรอง')).toBeVisible();
 await catalog.getByRole('textbox',{name:'ค้นหาสินค้า'}).fill('Synthetic');await expect(catalog.getByText('Synthetic wiper',{exact:true})).toBeVisible();
 await catalog.getByLabel('กรองสถานะ').selectOption('RETIRED');await expect(catalog.getByText('ไม่พบสินค้าตามตัวกรอง')).toBeVisible();
 await catalog.getByLabel('กรองสถานะ').selectOption('ALL');
 await page.setViewportSize({width:360,height:780});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await openNav();await nav.getByRole('button',{name:'จัดการทีมงาน'}).click();await openNav();await expect(nav.getByRole('button',{name:'จัดการทีมงาน'})).toHaveAttribute('aria-current','page');
 await expect(page.getByRole('region',{name:'จัดการทีมงาน'})).toBeVisible();
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await page.setViewportSize({width:1280,height:800});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
});

test('unified login discovers roles, offers choice, preserves personal session and denies unknown privileges',async({page})=>{
 test.setTimeout(90000); // Real worker activation and multiple fresh sessions, not a single navigation.
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 let role:string|null='OWNER',unavailable=false;
 await page.route('**/api/admin/team',r=>r.fulfill(unavailable?{status:503,json:{error:'team_unavailable'}}:role?{json:{status:'ready',role,members:[]}}:{status:403,json:{error:'team_denied'}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const session_id=localStorage.getItem('fixture-session')??'10000000-0000-4000-8000-000000000001';
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/');
 const selector=page.getByRole('region',{name:'เลือกพื้นที่ใช้งาน'});
 await expect(selector.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน · เจ้าของแพลตฟอร์ม'})).toBeVisible();
 await expect(page.getByRole('button',{name:'เพิ่มสินค้า',exact:true})).toHaveCount(0);
 await selector.getByRole('button',{name:'ดูแลรถส่วนตัว'}).click();await expect(selector).toHaveCount(0);
 await page.reload();await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();await expect(selector).toHaveCount(0);
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();await expect(page.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน',exact:true})).toBeVisible();
 await page.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน',exact:true}).click();await expect(page).toHaveURL(/\/admin$/);await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 // The personal workspace selector is not active on /admin. A clean admin
 // page must still be able to accept a real waiting worker without leaving its role.
 const {readFileSync,writeFileSync}=await import('node:fs');const swFile='dist/sw.js',originalSw=readFileSync(swFile,'utf8');
 try{
  await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
  writeFileSync(swFile,originalSw+'\n// UX12 admin update fixture '+Date.now()+'\n');
  await page.evaluate(async()=>{const reg=await navigator.serviceWorker.ready;await reg.update();});
  const update=page.getByRole('button',{name:'อัปเดตแอป',exact:true});await expect(update).toBeVisible({timeout:15000});
  const navigation=page.waitForEvent('framenavigated',{predicate:f=>f===page.mainFrame()});await update.click();await navigation;
  await expect(page).toHaveURL(/\/admin$/);await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();await expect(update).toHaveCount(0);
  // Keep the updated script stable while switching sessions. Restoring it early
  // installs a second worker while the next role is still navigating.
  await page.getByRole('button',{name:'กลับ User App'}).click();await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();await expect(selector).toHaveCount(0);
  await page.evaluate(()=>localStorage.setItem('fixture-session','10000000-0000-4000-8000-000000000002'));await page.reload({waitUntil:'domcontentloaded',timeout:15000});await expect(selector.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน · เจ้าของแพลตฟอร์ม'})).toBeVisible();
  for(const [r,label] of [['ADMIN','ผู้ดูแลสินค้า'],['STAFF','พนักงานจัดทำฉบับร่าง']]){
   role=r;await page.evaluate(v=>localStorage.setItem('fixture-session',v),r);await page.goto('/',{waitUntil:'domcontentloaded',timeout:15000});
   await expect(selector.getByRole('button',{name:'เข้าสู่ระบบหลังบ้าน · '+label})).toBeVisible();
  }
  role=null;await page.reload({waitUntil:'domcontentloaded',timeout:15000});await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();await expect(selector).toHaveCount(0);
  unavailable=true;await page.reload({waitUntil:'domcontentloaded',timeout:15000});await expect(selector.getByText('ยังตรวจสอบสิทธิ์เพิ่มเติมไม่ได้')).toBeVisible();await expect(selector.getByRole('button',{name:/เข้าสู่ระบบหลังบ้าน/})).toHaveCount(0);
  await selector.getByRole('button',{name:'ดูแลรถส่วนตัว'}).click();await expect(selector).toHaveCount(0);
 }finally{writeFileSync(swFile,originalSw);}
});

test('profile displays admitted account and switch signs out locally then requests Google account chooser',async({page})=>{
 const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'00000000-0000-4000-8000-00000007810f',providers:['google']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('https://lh3.googleusercontent.com/**',r=>r.fulfill({status:404,body:''}));
 const logoutScopes:string[]=[];
 await page.route(origin+'/auth/v1/logout**',async r=>{
  logoutScopes.push(new URL(r.request().url()).searchParams.get('scope')??'');
  await r.fulfill({status:204,body:'',headers:{'Access-Control-Allow-Origin':'*'}});
 });
 let authorization:URL|null=null;
 await page.route(origin+'/auth/v1/authorize**',async r=>{
  authorization=new URL(r.request().url());await r.fulfill({status:200,contentType:'text/html',body:'<h1>OAuth chooser fixture</h1>'});
 });
 await page.addInitScript(()=>{
  if(sessionStorage.getItem('fixture-initialized'))return;
  sessionStorage.setItem('fixture-initialized','1');
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,email:'recipient@example.test',aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{full_name:'Family Recipient',avatar_url:'https://lh3.googleusercontent.com/avatar-fixture'},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/');
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await expect(page.getByText('recipient@example.test')).toHaveCount(0);
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 await expect(page.getByText('Family Recipient',{exact:true})).toBeVisible();
 await expect(page.getByText('recipient@example.test',{exact:true})).toBeVisible();
 await expect(page.getByText('รหัสสมาชิกลงท้าย 7810f')).toBeVisible();
 await page.setViewportSize({width:360,height:780});
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await expect(page.getByRole('button',{name:'ออกจากระบบเฉพาะอุปกรณ์นี้'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toBeVisible();
 page.once('dialog',d=>d.dismiss());await page.getByRole('button',{name:'สลับบัญชี'}).click();
 expect(logoutScopes).toEqual([]);await expect(page.getByText('recipient@example.test')).toBeVisible();
 page.once('dialog',d=>d.accept());await page.getByRole('button',{name:'สลับบัญชี'}).click();
 await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'})).toBeEnabled();
 expect(logoutScopes).toEqual(['local']);
 await expect(page.getByText('recipient@example.test')).toHaveCount(0);
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 await page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'}).click();
 await expect.poll(()=>authorization?.searchParams.get('prompt')).toBe('select_account');
 expect(authorization?.searchParams.get('provider')).toBe('google');
});

test('A16 owner reviews proposed service history and explicitly chooses existing vehicle and sharing',async({page})=>{
 const origin='https://dlgqnjsyseshrsetdvte.supabase.co',car='20000000-0000-4000-8000-000000000161',intake='30000000-0000-4000-8000-000000000161';
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'owner-fixture',providers:['google']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[{id:car,periodId:'period-fixture',nickname:'Existing car',make:'Fixture',model:'Existing car',status:'ACTIVE'}],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 let claimed=false;
 const claims:Record<string,unknown>[]=[];
 await page.route('**/api/partners/intake',async r=>{
  const p=r.request().postDataJSON();
  if(p.action==='claim'){claims.push(p);claimed=true;await r.fulfill({json:{status:'ready',state:'CLAIMED',vehicleId:car}});return;}
  await r.fulfill({json:{status:'ready',accountCode:'owner-fixture',intakes:claimed?[]:[{id:intake,providerName:'Fixture workshop',make:'Fixture',model:'Existing car',serviceProposals:[{id:'proposal-fixture',performedAt:'2025-03-01T00:00:00Z',workType:'Brake service fixture',part:'Brake pads'}]}]}});
 });
 await page.goto('/');
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'รับข้อมูลรถจากสถานบริการ',exact:true})).toHaveCount(0);
 const moreTab=page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true});
 await expect(page.locator('footer').getByRole('button')).toHaveCount(4);
 await expect(page.locator('footer').getByRole('button',{name:/เพิ่มสินค้า|บันทึกสินค้า/})).toHaveCount(0);
 await expect(page.locator('footer').getByRole('button',{name:'สินค้าที่บันทึก',exact:true})).toBeVisible();
 await expect(moreTab).toBeVisible();
 await expect(page.getByRole('region',{name:'โรงรถส่วนตัว'}).getByRole('button',{name:'เพิ่มเติม',exact:true})).toHaveCount(0);
 await moreTab.click();
 await expect(moreTab).toHaveAttribute('aria-pressed','true');
 await expect(page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'หน้าหลัก',exact:true})).not.toHaveAttribute('aria-current','page');
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toHaveCount(0);
 await expect(page.getByRole('region',{name:'โรงรถครอบครัว',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'รับข้อมูลรถจากสถานบริการ',exact:true}).click();
 const box=page.getByRole('region',{name:'รับข้อมูลรถจากสถานบริการ'});
 await expect(box.getByText('Brake pads',{exact:false})).toBeVisible();
 const confirm=box.getByRole('button',{name:'ยืนยันรับข้อมูลและเชื่อมโยง'});
 await expect(confirm).toBeDisabled();
 await box.getByLabel('เลือกรถของคุณ').selectOption(car);
 await box.getByLabel('ยืนยันรับประวัติซ่อมที่แสดงทั้งหมด (1 รายการ)').check();
 await box.getByText('กำหนดหมวดข้อมูลที่แบ่งปัน (ไม่บังคับ)',{exact:true}).click();
 await expect(box.getByLabel('เติมน้ำมัน / ชาร์จไฟ',{exact:true})).not.toBeChecked();
 await box.getByLabel('ซ่อมบำรุง',{exact:true}).check();
 page.once('dialog',d=>d.accept());
 await confirm.click();
 await expect.poll(()=>claims.length).toBe(1);
 expect(claims[0]).toMatchObject({action:'claim',intakeId:intake,vehicleId:car,newVehicle:false,importDates:false,importServices:true,categories:['BASIC','COMPLIANCE','SERVICE'],ownerNameConsent:true});
 await expect(box.getByText('ไม่มีคำเชิญรอยืนยัน')).toBeVisible();
 await page.getByRole('button',{name:'กลับเมนูเพิ่มเติม',exact:true}).click();
 await expect(box).toHaveCount(0);
 await page.getByRole('button',{name:'กลับรายการรถ',exact:true}).click();
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'หน้าหลัก',exact:true})).toHaveAttribute('aria-current','page');
 for(const name of ['ประวัติการครอบครอง','ส่งต่อรถ / รับรถ','เพิ่มหรือจัดการบริษัท / หน่วยงาน','เพิ่มหรือจัดการสถานบริการ','รับข้อมูลรถจากสถานบริการ'])await expect(page.getByRole('button',{name,exact:true})).toHaveCount(0);
 await page.setViewportSize({width:360,height:780});
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
});

test('A17 company workspace invitation and assignment UI separates driver and manager controls',async({page,isMobile})=>{
 const origin='https://dlgqnjsyseshrsetdvte.supabase.co',org='20000000-0000-4000-8000-000000000171',car='30000000-0000-4000-8000-000000000171',mid='40000000-0000-4000-8000-000000000171',account='50000000-0000-4000-8000-000000000171';
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'fleet-fixture',providers:['google']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 const provider='80000000-0000-4000-8000-000000000171',providerLink='81000000-0000-4000-8000-000000000171';
 let providerActive=false;
 await page.route('**/api/partners/workspace',r=>{const p=r.request().postDataJSON();return r.fulfill({json:p.action==='workspaces'?{status:'ready',workspaces:providerActive?[{id:provider,name:'Fixture Workshop',verification:'UNVERIFIED'}]:[]}:p.action==='customerRows'&&p.providerId===provider&&providerActive?{status:'ready',today:'2026-12-23',rows:[{key:'L:'+providerLink,id:providerLink,kind:'LINK',state:'ACTIVE',vehicleName:'Fixture Partner car 2010',ownerName:'Fixture Owner',tax:'2026-12-25',compulsory:null,insurance:null}],next:null}:p.action==='portfolio'&&p.providerId===provider&&providerActive?{status:'ready',links:[{id:providerLink,state:'ACTIVE',categories:['BASIC','SERVICE'],writeCategories:['SERVICE'],basic:{make:'Fixture',model:'Partner car',year:2010},serviceHistory:[]}]}:{status:'denied'}});});
 await page.route('**/api/partners/intake',r=>r.fulfill({json:{status:'ready',intakes:[]}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 let created=false,added=false,invited=false,assigned=false,driverView=false,pending=false,linked=false;
 const personalCar={id:'31000000-0000-4000-8000-000000000171',periodId:'32000000-0000-4000-8000-000000000171',nickname:'Existing personal car'};
 const useMutations:Record<string,unknown>[]=[];
 const mutations:Record<string,unknown>[]=[];
 await page.route('**/api/fleet/workspace',async r=>{
  const p=r.request().postDataJSON();
  let result:Record<string,unknown>={status:'ready'};
  switch(p.action){
   case 'workspaces':result={...result,accountCode:account,eligibleGarages:[],workspaces:created?[{id:org,name:'Fixture Company',role:driverView?'DRIVER':'OWNER',state:pending?'PENDING':'ACTIVE',invitationId:mid}]:[]};break;
   case 'vehicles':result={...result,role:driverView?'DRIVER':'OWNER',vehicles:[...(added&&(!driverView||assigned)?[{id:car,periodId:'period-fixture',make:'Toyota',model:'Fortuner',nickname:'Fleet car'}]:[]),...(linked&&!driverView?[{...personalCar,fleetUseId:'fixture-use'}]:[])]};break;
   case 'members':result={...result,items:invited?[{id:mid,accountCode:account,name:'Fixture Driver',role:'DRIVER',state:'ACTIVE'}]:[]};break;
   case 'assignments':result={...result,items:assigned?[{id:'assignment-fixture',membershipId:mid,vehicleId:car,startsAt:'2026-01-01T00:00:00Z'}]:[]};break;
   case 'listVehicleUses':result={...result,eligibleVehicles:linked?[]:[personalCar],linkedVehicles:linked?[{...personalCar,linkId:'fixture-use',state:'ACTIVE'}]:[]};break;
   case 'linkVehicle':linked=true;useMutations.push(p);break;
   case 'unlinkVehicle':linked=false;useMutations.push(p);break;
   case 'register':created=true;mutations.push(p);break;
   case 'addVehicle':added=true;mutations.push(p);break;
   case 'invite':if(p.role==='DRIVER')invited=true;mutations.push(p);break;
   case 'assign':assigned=true;mutations.push(p);break;
   case 'accept':pending=false;mutations.push(p);break;
  }
  await r.fulfill({json:result});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'เพิ่มเติม',exact:true}).click();
 await page.getByRole('button',{name:'เพิ่มหรือจัดการบริษัท / หน่วยงาน',exact:true}).click();
 const box=page.getByRole('region',{name:'รถบริษัท',exact:true});
 await box.locator('summary').filter({hasText:'เพิ่มบริษัท / หน่วยงาน'}).click();
 await box.getByLabel('ชื่อบริษัท',{exact:true}).fill('Fixture Company');
 await box.getByRole('button',{name:'เพิ่มบริษัท / หน่วยงาน',exact:true}).click();
 await box.getByText('เลือกรถที่มีอยู่',{exact:true}).click();
 await box.getByLabel('เลือกรถส่วนตัว',{exact:true}).selectOption(personalCar.id);
 page.once('dialog',d=>void d.accept());
 await box.getByRole('button',{name:'ผูกรถกับบริษัท',exact:true}).click();
 await expect(box.getByText('Existing personal car',{exact:true})).toBeVisible();
 expect(useMutations[0]).toMatchObject({action:'linkVehicle',organizationId:org,vehicleId:personalCar.id,periodId:personalCar.periodId,confirmed:true});
 const mixedCaptureRequests:Record<string,unknown>[]=[];
 await page.route('**/api/evidence/capture',async r=>{mixedCaptureRequests.push(r.request().postDataJSON());await r.fulfill({json:{status:'ready',items:[]}});});
 await box.getByRole('button',{name:'ตรวจสอบภาพหลักฐาน',exact:true}).click();
 const mixedCapture=box.getByRole('region',{name:'ถ่ายภาพไว้ก่อน',exact:true});
 await expect(mixedCapture).toBeVisible();
 await expect(mixedCapture.getByRole('button',{name:'รายการรอบันทึก (0)',exact:true})).toBeVisible();
 await expect.poll(()=>mixedCaptureRequests.length).toBeGreaterThan(0);
 expect(mixedCaptureRequests[0]).toMatchObject({vehicleId:personalCar.id,details:{action:'list',fleetUseId:'fixture-use'}});
 await expect(mixedCapture.getByRole('button',{name:'ถ่ายภาพไว้ก่อน',exact:true})).toHaveCount(0);
 await box.getByRole('button',{name:'ปิดภาพหลักฐาน',exact:true}).click();

 page.once('dialog',d=>void d.accept());
 await box.getByRole('button',{name:'ยกเลิกการผูก',exact:true}).click();
 await expect(box.getByRole('button',{name:'ยกเลิกการผูก',exact:true})).toHaveCount(0);
 expect(useMutations[1]).toMatchObject({action:'unlinkVehicle',organizationId:org,linkId:'fixture-use'});
 await box.getByText('เพิ่มรถบริษัท',{exact:true}).click();
 await box.getByLabel('ยี่ห้อรถบริษัท').fill('Toyota');
 await box.getByLabel('รุ่นรถบริษัท').fill('Fortuner');
 await box.getByLabel('ชื่อเรียกรถบริษัท').fill('Fleet car');
 await box.getByRole('button',{name:'บันทึกรถบริษัท',exact:true}).click();
 await expect(box.getByText('Fleet car',{exact:true})).toBeVisible();
 await box.getByRole('button',{name:'สมาชิก',exact:true}).click();
 await expect(box.getByRole('region',{name:'เชิญพนักงานเข้าบริษัท'})).toBeVisible();
 const staff=box.getByRole('region',{name:'เชิญพนักงานเข้าบริษัท'});
 await expect(staff.getByLabel('บทบาทพนักงาน')).toHaveValue('FINANCE');
 await staff.getByLabel('รหัสบัญชีพนักงาน').fill(account);
 await staff.getByRole('button',{name:'ส่งคำเชิญเข้าบริษัท'}).click();
 await expect.poll(()=>mutations.at(-1)?.action).toEqual('invite');
 const staffInvite=mutations.pop();
 expect(staffInvite).toMatchObject({action:'invite',organizationId:org,recipientCode:account,role:'FINANCE'});
 expect(staffInvite).not.toHaveProperty('vehicleId');
 expect(staffInvite).not.toHaveProperty('periodId');

 await box.getByText('เพิ่มสมาชิกคนขับสำหรับการมอบหมายรถ',{exact:true}).click();
 await box.getByLabel('รหัสบัญชีสมาชิก').fill(account);
 await box.getByRole('button',{name:'ส่งคำเชิญสมาชิก'}).click();
 await expect(box.getByText('Fixture Driver',{exact:true})).toBeVisible();
 await box.getByRole('button',{name:'มอบหมายรถ',exact:true}).click();
 await box.getByLabel('เลือกพนักงานขับรถ').selectOption(mid);
 await box.getByLabel('เลือกรถบริษัท').selectOption(car);
 await box.getByRole('button',{name:'ยืนยันมอบหมายรถ'}).click();
 await expect(box.getByText('Fixture Driver · ได้รับมอบหมาย',{exact:true})).toBeVisible();
 expect(mutations.map(p=>p.action)).toEqual(['register','addVehicle','invite','assign']);
 expect(mutations[3]).toMatchObject({organizationId:org,vehicleId:car,membershipId:mid});
 driverView=true;pending=true;
 await box.getByRole('button',{name:'ตรวจสอบบริษัทและคำเชิญ'}).click();
 await expect(box.getByText('คำเชิญจาก Fixture Company')).toBeVisible();
 await expect(box.getByText('Fleet car',{exact:true})).toHaveCount(0);
 await box.getByRole('button',{name:'ตอบรับคำเชิญบริษัท'}).click();
 await expect(box.getByText('รถที่ได้รับมอบหมาย')).toBeVisible();
 await expect(box.getByText('Fleet car',{exact:true})).toBeVisible();
 await expect(box.getByRole('button',{name:'สมาชิก',exact:true})).toHaveCount(0);
 await expect(box.getByText('เพิ่มรถบริษัท',{exact:true})).toHaveCount(0);
 expect(mutations[4]).toMatchObject({action:'accept',organizationId:org,invitationId:mid});
 const records:Record<string,unknown>[]=[];
 await page.route('**/api/usage/record',async r=>{const p=r.request().postDataJSON();records.push(p);await r.fulfill({json:{status:'ready',vehicleId:car,periodId:'period-fixture'}});});
 await box.getByRole('button',{name:'บันทึกการใช้งานรถ'}).click();
 const entry=box.getByRole('region',{name:'บันทึกข้อมูลรถบริษัท'});
 await entry.getByLabel('ประเภทข้อมูล').selectOption('odometer');await entry.getByLabel('เลขไมล์',{exact:true}).fill('1234');
 await entry.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();
 await expect(entry.getByText('บันทึกข้อมูลรถบริษัทสำเร็จ')).toBeVisible();
 expect(records[0]).toMatchObject({vehicleId:car,details:{action:'odometer',odometerKm:'1234'}});
 await page.route('**/api/services/record',async r=>{const p=r.request().postDataJSON();records.push(p);await r.fulfill({json:{status:'ready',vehicleId:car,periodId:'period-fixture',entries:[],eligible:[],tasks:[]}});});
 await entry.getByLabel('ประเภทข้อมูล').selectOption('service');
 await entry.getByLabel('งานซ่อมบำรุง',{exact:true}).fill('เปลี่ยนกรอง');
 await entry.getByLabel(/จำนวนเงิน \(บาท\)/).fill('25.50');
 await entry.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();
 await expect(entry.getByText('บันทึกข้อมูลรถบริษัทสำเร็จ')).toBeVisible();
 expect(records[1]).toMatchObject({vehicleId:car,details:{action:'record',workType:'เปลี่ยนกรอง',payments:[{mode:'new',amount:'25.50',category:'MAINTENANCE'}]}});
 const paymentId='61000000-0000-4000-8000-000000000371';
 await page.route('**/api/services/eligible-payments',async r=>{expect(r.request().postDataJSON()).toEqual({vehicleId:car,details:{action:'eligiblePayments'}});await r.fulfill({json:{status:'ready',vehicleId:car,periodId:'period-fixture',entries:[],tasks:[],eligible:[{id:paymentId,amount:'40',category:'ค่าซ่อม',paidAt:'2026-12-13T10:00:00Z'}]}});});
 await entry.getByLabel('งานซ่อมบำรุง',{exact:true}).fill('เชื่อมรายการเดิม');
 await entry.getByLabel('วิธีบันทึกค่าใช้จ่าย').selectOption('existing');
 await entry.getByLabel('ค่าใช้จ่ายเดิม',{exact:true}).selectOption(paymentId);
 let attempts=0;
 await page.route('**/api/services/record',async r=>{const p=r.request().postDataJSON();records.push(p);attempts++;if(attempts===1){await r.abort();return;}await r.fulfill({json:{status:'ready',vehicleId:car,periodId:'period-fixture',entries:[],eligible:[],tasks:[]}});});
 await entry.getByRole('button',{name:'บันทึกข้อมูล',exact:true}).click();
 await expect(entry.getByRole('button',{name:'ตรวจสอบและส่งรายการเดิม'})).toBeVisible();
 expect(records[2]).toMatchObject({vehicleId:car,details:{action:'record',workType:'เชื่อมรายการเดิม',payments:[{mode:'existing',id:paymentId}]}});
 await page.reload();
 const driverTab=page.getByRole('button',{name:'รถที่ได้รับมอบหมาย',exact:true});
 await driverTab.click();
 await expect(box.getByRole('button',{name:'เลือกรถบริษัท Fleet car',exact:true})).toBeVisible();
 await expect(box.getByRole('button',{name:'บันทึกการใช้งานรถ',exact:true})).toHaveCount(0);
 await box.getByRole('button',{name:'เลือกรถบริษัท Fleet car',exact:true}).click();
 await expect(box.getByRole('button',{name:'สมาชิก',exact:true})).toHaveCount(0);
 await box.getByRole('button',{name:'บันทึกการใช้งานรถ'}).click();
 await expect(entry.getByRole('button',{name:'ตรวจสอบและส่งรายการเดิม'})).toBeVisible();
 await entry.getByRole('button',{name:'ตรวจสอบและส่งรายการเดิม'}).click();
 await expect(entry.getByText('บันทึกข้อมูลรถบริษัทสำเร็จ')).toBeVisible();
 expect(records[3]).toEqual(records[2]);
 expect(await page.evaluate(()=>Object.keys(localStorage).filter(k=>k.startsWith('scc-fleet-pending-v1:')))).toEqual([]);
 await entry.getByRole('button',{name:'กลับรายการรถบริษัท',exact:true}).click();
 // The first back closes the task form; the second returns from the selected car.
 await box.getByRole('button',{name:'กลับรายการรถบริษัท',exact:true}).click();
 const personalTab=page.getByRole('button',{name:'รถส่วนตัว',exact:true});
 await personalTab.click();
 await expect(page.getByRole('heading',{name:'รถส่วนตัว',exact:true})).toBeVisible();
 await driverTab.click();
 await expect(box.getByRole('button',{name:'เลือกรถบริษัท Fleet car',exact:true})).toBeVisible();
 await expect(box.getByRole('button',{name:'จัดการบริษัท',exact:true})).toHaveCount(0);
 // Verified additional provider workspace is front-office only, and a chosen scope survives reload.
 providerActive=true;
 await page.reload();
 await expect(driverTab).toHaveAttribute('aria-current','page');
 const providerTab=page.getByRole('button',{name:'รถลูกค้า',exact:true});
 await providerTab.click();
 const partnerBox=page.getByRole('region',{name:'รถลูกค้า',exact:true});
 await expect(partnerBox.getByRole('button',{name:/Fixture Partner car 2010/})).toBeVisible();
 await expect(partnerBox.getByLabel('ระยะวันครบกำหนด')).toHaveValue('DUE90');
 if(isMobile){
  const card=partnerBox.getByRole('list',{name:'รายการรถลูกค้า'}).getByRole('button',{name:/Fixture Partner car 2010/});
  await expect(card).toBeVisible();
  await expect(card.getByText('Fixture Owner',{exact:true})).toBeVisible();
 }else{
  await expect(partnerBox.getByRole('columnheader',{name:'เจ้าของรถ'})).toBeVisible();
  await expect(partnerBox.getByRole('cell',{name:'Fixture Owner',exact:true})).toBeVisible();
 }
 await expect(partnerBox.getByRole('button',{name:'บันทึกประวัติซ่อมบำรุง'})).toHaveCount(0);
 await expect(partnerBox.getByLabel('รหัสรถที่เจ้าของส่งให้')).not.toBeVisible();
 await partnerBox.getByRole('button',{name:/Fixture Partner car 2010/}).click();
 await expect(partnerBox.getByRole('button',{name:'บันทึกประวัติซ่อมบำรุง'})).toBeVisible();
 await expect(partnerBox.getByRole('button',{name:'บันทึกวันหมดอายุ'})).toHaveCount(0);
 await partnerBox.getByRole('button',{name:'กลับรายการรถลูกค้า'}).click();
 await page.reload();
 await expect(providerTab).toHaveAttribute('aria-current','page');
 await expect(partnerBox.getByRole('button',{name:/Fixture Partner car 2010/})).toBeVisible();
 providerActive=false;
 await page.reload();
 await expect(page.getByRole('heading',{name:'ไม่พบสิทธิ์พื้นที่เดิม'})).toBeVisible();
 await expect(partnerBox).toHaveCount(0);
 await page.getByRole('button',{name:'กลับรถส่วนตัว',exact:true}).click();
 await expect(personalTab).toHaveAttribute('aria-current','page');
 await expect(partnerBox).toHaveCount(0);
 await expect(providerTab).toHaveCount(0);

 await page.setViewportSize({width:360,height:780});
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
});
