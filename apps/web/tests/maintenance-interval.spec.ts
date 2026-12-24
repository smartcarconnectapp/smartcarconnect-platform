import {test,expect} from '@playwright/test';
test('M56 confirms each service interval without silently reusing the previous one',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/evidence/capture',r=>r.fulfill({json:{status:'ready',items:[]}}));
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

 const vehicle='30000000-0000-4000-8000-000000000056';
 const period='40000000-0000-4000-8000-000000000056';
 const car={id:vehicle,periodId:period,nickname:'รถทดสอบรอบ',make:'Toyota',model:'Fortuner',status:'ACTIVE'};
 const garage={status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicle,vehicles:[car],
  privateAvailable:true,catalog:{makes:[],models:[],variants:[]}};
 await page.route('**/api/garage',r=>r.fulfill({json:garage}));
 await page.route('**/api/garage/vehicles/*',r=>r.fulfill({json:garage}));
 const rows:any[]=[];let writes=0,receiptKm=100200;
 const estimate={status:'ready',baselineRecordId:'old-actual',baselineKm:99500,estimatedKm:100200,recordedDistanceKm:700,missingRounds:0,asOf:'2026-12-24T10:00:00Z'};
 const taskFixture=[{code:'TRANSMISSION_FLUID',name:'เปลี่ยนน้ำมันเกียร์',dueKm:100000},{code:'BRAKE_FLUID',name:'เปลี่ยนน้ำมันเบรก',dueKm:100400},{code:'TIRE_REPLACEMENT',name:'เปลี่ยนยาง',dueKm:100500}].map(x=>({...x,state:'NOT_DUE',reason:'SERVICE_INTERVAL',dueDate:null,actualKm:99500,actualAt:'2026-12-24T00:00:00Z',lastServiceAt:null,evidence:null}));
 await page.route('**/api/usage/list',r=>r.fulfill({json:{status:'ready',vehicleId:vehicle,periodId:period,latestActual:writes?{id:'new-actual-'+writes,valueKm:writes===1?100000:100500}:{id:'old-actual',valueKm:99500},gpsEstimate:writes===2?{...estimate,policyVersion:2,observedRecordId:'new-actual-2',baselineRecordId:'new-actual-2',baselineKm:100500,estimatedKm:100500,recordedDistanceKm:0,approximate:false}:writes===1?{...estimate,policyVersion:2,observedRecordId:'new-actual-1',estimatedKm:receiptKm,recordedDistanceKm:receiptKm-99500,approximate:true}:{...estimate,estimatedKm:receiptKm,recordedDistanceKm:receiptKm-99500},latestEstimate:{estimatedKm:99900},odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100}}));
 await page.route('**/api/maintenance/*',r=>r.fulfill({json:{status:'ready',vehicleId:vehicle,periodId:period,asOf:'2026-12-24',variantKnown:true,items:taskFixture,documents:[],warranties:[],eligible:[]}}));
 await page.route('**/api/services/*',async route=>{
  const {vehicleId,details}=route.request().postDataJSON();
  if(details.action==='record'){
   writes++;
   expect(details.odometerKm).toBe(writes===1?'100000':'100500');
   expect(details.nextIntervalsKm).toEqual({ENGINE_OIL:'7000'});
   rows.push({id:details.requestId,performedAt:details.performedAt,workType:details.workType,odometerKm:Number(details.odometerKm),
    paymentState:'UNKNOWN',lines:[],payments:[],warranties:[],tasks:['เปลี่ยนน้ำมันเครื่อง'],
    nextIntervals:[{code:'ENGINE_OIL',name:'เปลี่ยนน้ำมันเครื่อง',intervalKm:7000,dueKm:Number(details.odometerKm)+7000}]});
  }
  await route.fulfill({json:{status:'ready',vehicleId,periodId:period,entries:rows,eligible:[],
    tasks:[{code:'ENGINE_OIL',name:'เปลี่ยนน้ำมันเครื่อง'}],historyLimit:100}});
 });
 await page.goto('/');
 const summary=page.getByTestId('vehicle-summary-เลขไมล์');
 await expect(summary).toContainText('≈ 100,200');
 await expect(summary).not.toContainText('99,500');
 receiptKm=100300;await page.evaluate(({vehicle,period})=>window.dispatchEvent(new CustomEvent('scc-mileage-available',{detail:{vehicleId:vehicle,periodId:period}})),{vehicle,period});
 await expect(summary).toContainText('≈ 100,300');
 await page.getByRole('button',{name:/เลือกรถ Toyota Fortuner/}).click();
 const dash=page.getByRole('region',{name:'สรุปสถานะรถ'});
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์ล่าสุด'})).toContainText('≈ 100,300');
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์ล่าสุด'})).not.toContainText('99,500');
 await dash.getByRole('button',{name:'ดูเลขไมล์ล่าสุด'}).click();
 const odo=page.getByRole('region',{name:'บันทึกการใช้งานรถ'});
 await expect(odo.getByText('≈ 100,300 กม.',{exact:true})).toBeVisible();
 await expect(odo.getByText('เลขไมล์จริงที่บันทึก',{exact:true})).toHaveCount(0);
 await expect(odo.getByText('99,500 กม.',{exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'กลับเมนูรถ',exact:true}).click();
 for(const label of ['เปลี่ยนน้ำมันเกียร์','เปลี่ยนน้ำมันเบรก','เปลี่ยนยาง'])await expect(dash.getByRole('button',{name:new RegExp(label)})).toContainText('จาก GPS');
 await page.getByRole('navigation',{name:'เมนูงานรถ'}).getByRole('button',{name:'ซ่อมบำรุง',exact:true}).click();
 const form=page.getByRole('region',{name:'ประวัติซ่อมบำรุง'});
 await expect(form.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน (กม.)')).toBeVisible();
 await form.getByLabel('งานที่ทำ',{exact:true}).fill('ถ่ายน้ำมันเครื่อง');
 await expect(form.getByRole('button',{name:'เปลี่ยนน้ำมันเครื่อง',exact:true})).toHaveAttribute('aria-pressed','true');
 await expect(form.getByLabel('งานที่ทำ',{exact:true})).toHaveValue('ถ่ายน้ำมันเครื่อง');
 const next=form.getByLabel('เปลี่ยนน้ำมันเครื่อง: ระยะถึงรอบถัดไป (กม.)');
 await expect(next).toHaveValue('');
 await expect(next).toHaveJSProperty('required',true);
 await form.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน (กม.)').fill('100000');
 await form.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();
 expect(writes).toBe(0);
 await next.fill('7000');
 await expect(form.getByText('ครบกำหนดที่ 107,000 กม.')).toBeVisible();
 await form.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();
 await expect(form.getByText('บันทึกงานซ่อมบำรุงสำเร็จ')).toBeVisible();
 await expect(form.getByText('เปลี่ยนน้ำมันเครื่อง: รอบถัดไป 107,000 กม.')).toBeVisible();
 await form.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();
 await form.getByText('เลือกชนิดงานเพื่อคำนวณรอบถัดไป',{exact:true}).click();
 await form.getByRole('checkbox',{name:'เปลี่ยนน้ำมันเครื่อง',exact:true}).check();
 await expect(next).toHaveValue('');
 await expect(form.getByRole('button',{name:/ใช้ระยะจากแผน/})).toHaveCount(0);
 expect(writes).toBe(1);
 await form.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 await page.getByRole('button',{name:'กลับเมนูรถ',exact:true}).click();
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์ล่าสุด'})).toContainText('≈ 100,300 กม.');
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์ล่าสุด'})).not.toContainText('100,000');
 await page.route('**/api/maintenance/*',r=>r.fulfill({json:{status:'ready',vehicleId:vehicle,periodId:period,asOf:'2026-12-24',variantKnown:true,items:[{code:'ENGINE_OIL',name:'เปลี่ยนน้ำมันเครื่อง',state:'DUE',reason:'SERVICE_INTERVAL',planMode:'INTERVAL',personalKmInterval:10000,dueKm:107000,dueDate:null,actualKm:100000,actualAt:'2026-12-24T00:00:00Z',lastServiceAt:null,evidence:null}],documents:[],warranties:[],eligible:[]}}));
 await page.getByRole('navigation',{name:'เมนูงานรถ'}).getByRole('button',{name:'แผนดูแลรถ',exact:true}).click();
 const plan=page.getByRole('region',{name:'แผนดูแลรถ'});
 await expect(plan.getByRole('button',{name:'บันทึกงานที่ทำแล้ว'})).toHaveCount(0);
 await expect(plan.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน (กม.)')).toHaveCount(0);
 await expect(plan.getByLabel('เปลี่ยนทุก (กม.)')).toHaveCount(0);
 await expect(plan.getByText('รอบส่วนตัว · 10,000 กม.')).toBeVisible();
 await page.getByRole('button',{name:'กลับเมนูรถ',exact:true}).click();
 await page.getByRole('navigation',{name:'เมนูงานรถ'}).getByRole('button',{name:'ซ่อมบำรุง',exact:true}).click();
 await form.getByLabel('งานที่ทำ',{exact:true}).fill('ถ่ายน้ำมันเครื่อง');
 await expect(form.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน (กม.)')).toHaveValue('');
 await expect(next).toHaveValue('');
 await form.getByRole('button',{name:'ใช้ระยะจากแผน (10,000 กม.)'}).click();
 await expect(next).toHaveValue('10000');
 await form.getByRole('button',{name:'กำหนดเอง',exact:true}).click();
 await expect(next).toHaveValue('');
 await form.getByLabel('เลขไมล์จริง ณ วันที่ทำงาน (กม.)').fill('100500');
 await next.fill('7000');
 await expect(form.getByText('ครบกำหนดที่ 107,500 กม.')).toBeVisible();
 await form.getByRole('button',{name:'บันทึกงานซ่อมบำรุง',exact:true}).click();
 await expect.poll(()=>writes).toBe(2);
 await expect(form.getByText('บันทึกงานซ่อมบำรุงสำเร็จ')).toBeVisible();
 expect(rows[1].nextIntervals[0].dueKm).toBe(107500);
 await page.getByRole('button',{name:'กลับเมนูรถ',exact:true}).click();
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์จริงล่าสุด'})).toContainText('100,500 กม.');
 await expect(dash.getByRole('button',{name:'ดูเลขไมล์จริงล่าสุด'})).not.toContainText('100,300');
 await page.getByRole('navigation',{name:'เมนูงานรถ'}).getByRole('button',{name:'ซ่อมบำรุง',exact:true}).click();
 await form.getByLabel('งานที่ทำ',{exact:true}).fill('ถ่ายน้ำมันเครื่อง');
 await expect(next).toHaveValue('');
 await form.getByRole('button',{name:'ใช้ระยะจากแผน (10,000 กม.)'}).click();
 await expect(next).toHaveValue('10000');
 await next.fill('8000');
 await expect(next).toHaveValue('8000');
 expect(writes).toBe(2);
});
