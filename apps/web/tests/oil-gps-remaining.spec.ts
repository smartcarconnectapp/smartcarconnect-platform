import {test,expect} from '@playwright/test';

test('oil remaining follows the validated GPS mileage and preserves the confirmed target',async({page})=>{
 const vehicle='30000000-0000-4000-8000-000000000056',period='40000000-0000-4000-8000-000000000056';
 const actual=523034,due=525761,actualId='fixture-actual';
 let displayed=523047,baseline=actualId,mileageReads=0,oilState='NOT_DUE';
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'fixture',providers:['facebook']}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicle,vehicles:[{id:vehicle,periodId:period,make:'Mitsubishi',model:'Triton',status:'ACTIVE'}],catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],shared:[],outgoing:[]}}));
 await page.route('**/api/usage/list',r=>{mileageReads++;return r.fulfill({json:{status:'ready',vehicleId:vehicle,periodId:period,latestActual:{id:actualId,valueKm:actual},gpsEstimate:{status:'ready',policyVersion:2,observedRecordId:baseline,baselineRecordId:actualId,baselineKm:actual,estimatedKm:displayed,recordedDistanceKm:displayed-actual,missingRounds:0,asOf:new Date().toISOString(),approximate:true},odometer:[],estimates:[],energy:[],metrics:null,historyLimit:100}});});
 await page.route('**/api/maintenance/list',r=>r.fulfill({json:{status:'ready',vehicleId:vehicle,periodId:period,asOf:'2026-12-24',items:[{code:'ENGINE_OIL',state:oilState,dueKm:due,dueDate:null,actualKm:actual}],documents:[]}}));
 await page.goto('/');
 const odo=page.getByTestId('vehicle-summary-เลขไมล์'),oil=page.getByTestId('vehicle-summary-น้ำมันเครื่อง');
 const refresh=async()=>{
  const before=mileageReads;
  await page.evaluate(({vehicle,period})=>window.dispatchEvent(new CustomEvent('scc-mileage-available',{detail:{vehicleId:vehicle,periodId:period}})),{vehicle,period});
  await expect.poll(()=>mileageReads).toBeGreaterThan(before);
 };
 await expect(odo).toContainText('≈ 523,047 กม.');
 await expect(oil).toContainText('≈ อีก 2,714 กม.');
 await expect(oil).toHaveAttribute('title',/เป้าหมาย 525,761 กม.*ประมาณจาก GPS/);
 displayed=523060;await refresh();await expect(oil).toContainText('≈ อีก 2,701 กม.');
 baseline='stale-actual';await refresh();await expect(odo).toContainText('523,034 กม.');await expect(oil).toContainText('อีก 2,727 กม.');await expect(oil).not.toContainText('≈');
 baseline=actualId;displayed=due;await refresh();await expect(oil).toContainText('ประมาณถึงกำหนด');
 oilState='DUE';await page.reload();await expect(oil).toContainText('ถึงกำหนด');await expect(oil).not.toContainText('ประมาณ');
});
