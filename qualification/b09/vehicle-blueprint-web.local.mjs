import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {createRequire} from 'node:module';
const {build}=createRequire(new URL('../../apps/web/package.json',import.meta.url))('esbuild');
import {groupCustomerVehicles} from '../../apps/web/src/customer-vehicle-groups.ts';
import {findExactOwnedVehicle} from '../../apps/web/src/canonical-vehicle-target.ts';
const out=await mkdtemp(join(tmpdir(),'scc20y-'));
try {
 const entry=`
 import React from 'react';
 import {renderToStaticMarkup} from 'react-dom/server';
 import {FrontContextBar} from './src/front-office.tsx';
 export const render=(current,context)=>renderToStaticMarkup(React.createElement(FrontContextBar,{current,context,onChoose(){},onRefresh(){}}));
 `;
 await build({stdin:{contents:entry,resolveDir:fileURLToPath(new URL('../../apps/web/',import.meta.url)),loader:'tsx'},
  outfile:join(out,'test.cjs'),bundle:true,platform:'node',jsx:'automatic',define:{'process.env.NODE_ENV':'"production"'}});
 const {render}=await import(pathToFileURL(join(out,'test.cjs')).href);
 const home={account:'verified',contexts:[],pending:0,complete:true},personal={kind:'personal'};
 const fleet={kind:'fleet',id:'fleet',name:'บริษัทตัวอย่าง',role:'OWNER'},partner={kind:'partner',id:'shop',name:'อู่ตัวอย่าง'};
 assert.equal(render(home,personal),'');
 assert.match(render({...home,contexts:[fleet]},personal),/รถส่วนตัว.*รถบริษัท/);
 const partnerHtml=render({...home,contexts:[partner]},partner);
 assert.match(partnerHtml,/รถส่วนตัว.*รถลูกค้า/);
 assert.doesNotMatch(partnerHtml,/รถบริษัท/);
 assert.doesNotMatch(render({...home,pending:1},personal),/มุมมองรถ/);
 assert.match(render({...home,contexts:[{...fleet,role:'DRIVER'}]},personal),/รถที่ได้รับมอบหมาย/);
 const one={id:'one',customerGroup:'คุณเอ'},two={id:'two',customerGroup:' บริษัท บี '},three={id:'three',customerGroup:'คุณเอ'},unknown={id:'four'};
 const g=groupCustomerVehicles([one,two,three,unknown]);
 assert.deepEqual(g.find(x=>x.label==='คุณเอ').items,[one,three]);
 assert.deepEqual(g.find(x=>x.label==='บริษัท บี').items,[two]);
 assert.deepEqual(g.at(-1).items,[unknown]);
 const triton={id:'triton',periodId:'now',status:'ACTIVE'},other={id:'other',periodId:'now',status:'ACTIVE'};
 const owned=[other,triton];
 assert.equal(findExactOwnedVehicle(owned,{vehicleId:'triton',periodId:'now'}),triton);
 assert.equal(findExactOwnedVehicle(owned,{vehicleId:'triton',periodId:'old'}),undefined);
 assert.equal(findExactOwnedVehicle(owned,{vehicleId:'missing',periodId:'now'}),undefined);
 assert.equal(findExactOwnedVehicle([{...triton,status:'ARCHIVED'}],{vehicleId:'triton',periodId:'now'}),undefined);
 console.log('SCC20Y_HOME_NAV_CUSTOMER_GROUP_EXACT_VEHICLE_PASS');
} finally {await rm(out,{recursive:true,force:true});}
