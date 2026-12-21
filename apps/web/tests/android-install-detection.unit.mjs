import assert from 'node:assert/strict';
import {test} from 'node:test';
import {hasInstalledSmartCarAndroidApp} from '../src/android-install-detection.ts';
const id='app.smartcarconnect.releasebridge';
test('only a positive match for the local native Android package suppresses download',async()=>{
 const local={getInstalledRelatedApps:async function(){assert.equal(this,local);return [{platform:'play',id}];}};
 assert.equal(await hasInstalledSmartCarAndroidApp(local),true);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>[]}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>[{platform:'webapp',id},{platform:'play',id:'app.unrelated'}]}),false);
});
test('unsupported, rejected, malformed or timed out leaves download eligible',async()=>{
 assert.equal(await hasInstalledSmartCarAndroidApp({}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>{throw Error();}}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:async()=>({platform:'play',id})}),false);
 assert.equal(await hasInstalledSmartCarAndroidApp({getInstalledRelatedApps:()=>new Promise(()=>{})},5),false);
});