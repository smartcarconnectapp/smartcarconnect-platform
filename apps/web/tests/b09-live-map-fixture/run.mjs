import assert from 'node:assert/strict';
import {mkdtemp, readFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {chromium, devices, expect} from '@playwright/test';
import {build} from 'vite';

const entry='tests/b09-live-map-fixture/index.html';
const root=process.cwd(), out=await mkdtemp(path.join(tmpdir(),'scc-live-map-'));
const origin='https://smartcarconnect-platform.vercel.app';
const u=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const point=(longitude,age=0)=>({longitude,latitude:13.75,accuracyMeters:20,occurredAt:new Date(Date.now()-age).toISOString()});
let browser;
process.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED='true';
process.env.VITE_SCC_B09_OWNER_INSTALL_ENABLED='false';
try {
  await build({root,envFile:false,logLevel:'error',build:{outDir:out,emptyOutDir:true,rollupOptions:{input:path.resolve(root,entry)}}});
  browser=await chromium.launch({executablePath:process.env.SCC_B09_BROWSER,headless:true,args:['--disable-background-networking','--no-first-run']});
  for (const mode of ['personal','company','driver']) {
    const context=await browser.newContext({...devices['Pixel 7'],serviceWorkers:'block'});
    try {
      const page=await context.newPage(), actions=[], external=[], errors=[];
      page.on('pageerror',e=>errors.push(String(e)));
      let latest=null, health='waiting', sharingState='sharing', denied=false, restricted=false, wrongScope=false;
      await context.route('**/*',async route=>{
        const url=new URL(route.request().url());
        if(url.origin!==origin){external.push(url.origin);return route.abort();}
        if(!url.pathname.startsWith('/api/')){
          const file=url.pathname==='/'?entry:url.pathname.slice(1);
          if(file!==entry&&!/^assets\/[\w.-]+$/.test(file))return route.fulfill({status:404});
          return route.fulfill({body:await readFile(path.join(out,file)),contentType:file.endsWith('.html')?'text/html':file.endsWith('.css')?'text/css':'text/javascript'});
        }
        assert.equal(route.request().headers().authorization,'Bearer local-fixture-only');
        const action=url.pathname.split('/').at(-1);
        actions.push(action);
        if(denied)return route.fulfill({status:403,json:{status:'denied'}});
        const viewerRole=mode==='driver'?'DRIVER':'OWNER', company=mode!=='personal';
        if(action==='vehicles')return route.fulfill({json:{status:'ready',vehicles:[{
          trialId:u(5),vehicleId:u(1),periodId:wrongScope?u(99):u(2),scopeKind:company?'COMPANY':'PERSONAL',
          scopeId:u(3),organizationId:u(4),fleetUseId:null,endsAt:new Date(Date.now()+360000).toISOString()
        }]}});
        assert.deepEqual(route.request().postDataJSON(),{trialId:u(5)});
        assert.ok(action==='status'||action==='latest');
        return route.fulfill({json:{status:'ready',viewerRole,sharingState,phoneLinked:true,canControl:false,
          locationRestricted:restricted,latest:action==='latest'?latest:null,
          deliveryHealth:{state:health,lastFreshAt:health==='receiving'?latest?.occurredAt??null:null}}});
      });
      await page.goto(origin+'/?mode='+mode);
      const map=page.getByRole('img',{name:/แผนที่ภาพรวม/});
      const tick=async()=>{await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));};
      if(mode==='driver'){
        await expect(page.getByRole('region',{name:'แชร์ตำแหน่งสำหรับคนขับ'})).toBeVisible();
        await expect.poll(()=>actions.includes('status')).toBe(true);
        assert.ok(!actions.includes('latest'));
        await expect(map).toHaveCount(0);
      } else {
        await expect.poll(()=>actions.includes('status')).toBe(true);
        assert.ok(!actions.includes('latest'),'Closed panel must not request coordinates');
        await page.getByRole('button',{name:'เมนู GPS'}).click();
        await expect(page.getByText('เปิดแชร์แล้ว รอตำแหน่งจากโทรศัพท์')).toBeVisible();
        await expect(map).toHaveCount(0);
        latest=point(100.50);health='receiving';
        await expect(map).toBeVisible({timeout:13000}); // automatic polling, no manual refresh or focus event
        const s1=await map.locator('path').first().getAttribute('d');
        latest=point(100.70);await tick();
        await expect(map.locator('path').first()).not.toHaveAttribute('d',s1);
        const s2=await map.locator('path').first().getAttribute('d');
        await page.getByRole('button',{name:'ซูมเข้า'}).click();
        await expect(map.locator('path').first()).not.toHaveAttribute('d',s2);
        latest=point(100.70,480000);health='stale';await tick();
        await expect(page.getByText('พิกัดล่าสุด · ยังไม่อัปเดต')).toBeVisible();
        sharingState='stopped';health='off';await tick();
        await expect(map).toHaveCount(0);
        sharingState='sharing';latest=point(100.70);health='receiving';await tick();
        await expect(map).toBeVisible();
        restricted=true;await tick();await expect(map).toHaveCount(0);
        restricted=false;await tick();await expect(map).toBeVisible();
        wrongScope=true;await tick();await expect(map).toHaveCount(0);
        wrongScope=false;await tick();await expect(map).toBeVisible();
        denied=true;await tick();await expect(map).toHaveCount(0);
      }
      assert.deepEqual(external,[],'Map never contacts an external map provider');
      assert.deepEqual(errors,[]);
      console.log('B09_LIVE_MAP_SMOKE_OK',mode);
    } finally {await context.close();}
  }
} finally {await browser?.close();await rm(out,{recursive:true,force:true});}
