import assert from 'node:assert/strict';
import {test} from 'node:test';
import {androidOffer,checkSmartCarAndroidApp,hasInstalledSmartCarAndroidApp,installedSmartCarAndroidApp} from '../src/android-install-detection.ts';
const id='app.smartcarconnect.releasebridge';
test('only a positive match for the local native Android package suppresses download',async()=>{
 const local={getInstalledRelatedApps:async function(){assert.equal(this,local);return [{platform:'play',id}];}};
 assert.equal(await hasInstalledSmartCarAndroidApp(local),true);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>[]}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>[{platform:'webapp',id},{platform:'play',id:'app.unrelated'}]}),false);
});
test('unsupported, rejected, malformed or timed out is not proof of absence',async()=>{
 assert.equal(await hasInstalledSmartCarAndroidApp({}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>{throw Error();}}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>({platform:'play',id})}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:()=>new Promise(()=>{})},5),false);
});
test('authorized RC13 can be offered as an update without a duplicate install',async()=>{
 assert.equal(androidOffer(false,'rc13',{status:'missing'}),null);
 assert.equal(androidOffer(true,'rc13',{status:'missing'}),'install');
 assert.equal(androidOffer(true,'rc14',{status:'unknown'}),null);
 assert.equal(androidOffer(true,'rc14',{status:'unknown'},true),'unknown');
 assert.equal(androidOffer(true,undefined,{status:'installed',app:{version:null}}),null);
 assert.deepEqual(await installedSmartCarAndroidApp({getInstalledRelatedApps:async()=>[{platform:'play',id,version:'0.1.0-rc12'}]}),{version:'0.1.0-rc12'});
 for(const version of ['0.1.0-rc12','6'])assert.equal(androidOffer(true,'rc13',{status:'installed',app:{version}}),'update');
 for(const version of ['0.1.0-rc13','13','0.1.0-rc14',null])assert.equal(androidOffer(true,'rc13',{status:'installed',app:{version}}),null);
 const installed=await checkSmartCarAndroidApp({getInstalledRelatedApps:async()=>[{platform:'play',id,version:'0.1.0-rc14'}]});
 assert.equal(androidOffer(true,'rc14',installed,true),null);
});
test('RC15 offers the signed update only for a proven older installed version',()=>{
 for(const version of ['14','0.1.0-rc14','13'])assert.equal(androidOffer(true,'rc15',{status:'installed',app:{version}}),'update');
 for(const version of ['15','0.1.0-rc15','16',null])assert.equal(androidOffer(true,'rc15',{status:'installed',app:{version}}),null);
 assert.equal(androidOffer(false,'rc15',{status:'installed',app:{version:'14'}}),null);
 assert.equal(androidOffer(true,'rc15',{status:'unknown'}),null);
 assert.equal(androidOffer(true,'rc15',{status:'missing'}),'install');
});
