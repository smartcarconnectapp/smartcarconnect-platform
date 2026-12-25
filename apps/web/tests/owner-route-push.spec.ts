import {test,expect} from '@playwright/test';

test('notification tap opens the owner inbox and permission is never requested automatically',async({page})=>{
 const id='00000000-0000-4000-8000-000000000001';
 let allow=true,registered=false;
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/**',r=>r.fulfill({status:403,json:{status:'denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',
  publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'fixture',providers:['facebook']}}));
 await page.route('**/api/vehicles/owner-route-alerts',r=>{
  const {action}=r.request().postDataJSON();
  if(!allow)return r.fulfill({status:403,json:{status:'denied'}});
  if(action==='inbox')return r.fulfill({json:{status:'ready',events:[{id,kind:'PERSONAL',scopeId:id,vehicleId:id,periodId:id,
   label:'Fixture vehicle',openedAt:'2026-12-20T09:00:00Z'}]}});
  if(action==='register')registered=true;
  if(action==='revoke')registered=false;
  return r.fulfill({json:{status:'ready',registered,publicKey:'B'+ 'A'.repeat(86)}});
 });
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const enc=(x:object)=>btoa(JSON.stringify(x)).replace(/=/g,'');
  const jwt=enc({alg:'HS256',typ:'JWT'})+'.'+enc({sub:id,exp,role:'authenticated'})+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',
   expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
  let state:PushSubscription|null=null,permissionRequests=0,registeredWorker=false;let permission:NotificationPermission="default";Object.defineProperty(Notification,"permission",{get:()=>permission});
  Object.defineProperty(Notification,'requestPermission',{value:async()=>{permissionRequests++;permission='granted';return 'granted';}});
  Object.defineProperty(window,'pushPromptCount',{get:()=>permissionRequests});
  const testRegistration={scope:location.origin+'/route-watch-push/',active:{state:'activated'},pushManager:{
   getSubscription:async()=>state,
   subscribe:async(options:PushSubscriptionOptionsInit)=>{
    state={endpoint:'https://fcm.googleapis.com/fcm/send/fixture',options:{applicationServerKey:options.applicationServerKey},unsubscribe:async()=>{state=null;return true;}} as unknown as PushSubscription;
    return state;
   }
  }};
  const {getRegistration,register}=navigator.serviceWorker;
  navigator.serviceWorker.getRegistration=(url?:string)=>url==='/route-watch-push/'?Promise.resolve(registeredWorker?testRegistration as unknown as ServiceWorkerRegistration:undefined):getRegistration.call(navigator.serviceWorker,url);
  navigator.serviceWorker.register=(url:string|URL,options?:RegistrationOptions)=>{
   if(url==='/route-watch-push/sw.js'){registeredWorker=true;return Promise.resolve(testRegistration as unknown as ServiceWorkerRegistration);}
   return register.call(navigator.serviceWorker,url,options);
  };
 });
 await page.goto('/#scc-route-alerts');
 const inbox=page.getByRole('region',{name:'แจ้งเตือนรถ'});
 await expect(inbox.getByText(/Fixture vehicle/)).toBeVisible();
 expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
 await page.getByRole('button',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้',exact:true}).click();
 const settings=page.getByRole('region',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้'});
 const route=settings.getByLabel('เฝ้าระวังเส้นทาง',{exact:true}).locator('../..');
 await expect(route.getByText('ปิดอยู่',{exact:true})).toBeVisible();
 await settings.getByRole('button',{name:'เปิดรับแจ้งเตือนที่เลือก'}).click();
 await expect(route.getByRole('button',{name:'ปิด',exact:true})).toBeVisible();
 expect(registered).toBe(true);
 await route.getByRole('button',{name:'ปิด',exact:true}).click();
 await expect(route.getByText('ปิดอยู่',{exact:true})).toBeVisible();
 expect(registered).toBe(false);
 allow=false;
 await page.reload();
 await expect(inbox.getByText('ตอนนี้ไม่สามารถเปิดรายการแจ้งเตือนได้')).toBeVisible();
 await expect(inbox.getByText(/Fixture vehicle/)).toHaveCount(0);
});
