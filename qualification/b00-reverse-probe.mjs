// B00 synthetic-only, no DB, no credentials, no app start, no private app data.
import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {spawn,spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
assert.equal(process.env.RUNNER_NAME,'SmartCar');
const adb=process.env.LOCALAPPDATA+'\\Android\\Sdk\\platform-tools\\adb.exe';
function cmd(args){const r=spawnSync(adb,args,{encoding:'utf8',timeout:8000,windowsHide:true});if(r.status!==0)throw Error('ADB command failed or timed out: '+args.at(-1));return r.stdout;}
const devices=cmd(['devices']).split(/\r?\n/).map(x=>x.match(/^(\S+)\s+device\s*$/)?.[1]).filter(Boolean);
const selected=devices.filter(x=>createHash('sha256').update(x).digest('hex')==='ef30c663395f69445a19e5a6e51fc483eec7c633b18e0c60c8fe499abecb8fbf');
assert.equal(selected.length,1,'Authorized handset unavailable');
const run=args=>cmd(['-s',selected[0],...args]);
const pkg='app.smartcarconnect.b00syntheticpair';
assert.ok(run(['shell','pm','path',pkg]).trim().startsWith('package:'));
const activities=run(['shell','dumpsys','activity','activities']);
const resumed=activities.split(/\r?\n/).filter(x=>/mResumedActivity|topResumedActivity|ResumedActivity:/.test(x));
console.log('B00 APP STATUS '+JSON.stringify({installed:true,resumedEvidence:resumed.length>0,syntheticAppResumed:resumed.some(x=>x.includes(pkg+'/'))}));
assert.ok(!run(['reverse','--list']).includes('tcp:55433'),'Existing reverse mapping; preserve it');
let owned=false,connections=0,received=false;
const sockets=new Set();
const server=createServer(socket=>{connections++;sockets.add(socket);socket.on('close',()=>sockets.delete(socket));socket.on('error',()=>{});socket.setTimeout(4000,()=>socket.destroy());let data='';socket.on('data',chunk=>{data+=chunk.toString('utf8');if(data.length>64){socket.destroy();return;}if(data.includes('B00-PROBE')){received=true;socket.end('B00-PROBE-OK\n');}});});
try{
 await new Promise((ok,fail)=>{server.once('error',fail);server.listen(0,'127.0.0.1',ok)});
 run(['reverse','tcp:55433','tcp:'+server.address().port]);owned=true;
 assert.ok(run(['reverse','--list']).includes('tcp:55433'),'Reverse mapping not listed');
 const result=await new Promise(resolve=>{const p=spawn(adb,['-s',selected[0],'shell','toybox','nc','-w','3','127.0.0.1','55433'],{windowsHide:true});let out='',err=false;const timer=setTimeout(()=>{p.kill();resolve({ok:false,timedOut:true});},8000);p.stdout.on('data',b=>{out+=b.toString('utf8');if(out.length>256)p.kill()});p.stderr.on('data',()=>{err=true});p.on('error',()=>{clearTimeout(timer);resolve({ok:false,spawnError:true});});p.stdin.on('error',()=>{});p.on('close',code=>{clearTimeout(timer);resolve({ok:out.includes('B00-PROBE-OK'),exitCode:code,stderrPresent:err});});p.stdin.end('B00-PROBE\n');});
 console.log('B00 USB PROBE '+JSON.stringify({...result,connections,received}));
 assert.ok(result.ok&&received&&connections>0,'Shell-to-Windows reverse TCP round trip not proven');
}finally{
 try{if(owned){run(['reverse','--remove','tcp:55433']);assert.ok(!run(['reverse','--list']).includes('tcp:55433'));console.log('B00 PROBE REVERSE CLEANUP COMPLETE');}}finally{for(const s of sockets)s.destroy();await new Promise(ok=>server.close(ok));}
}
