import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer,request} from 'node:http';
import {once} from 'node:events';
import {startRequestMetrics} from '../dist/request-metrics.js';

test('aggregate only, private URL/body/header absent, status and aborted counted exactly once',async t=>{
 t.mock.timers.enable({apis:['setInterval']});
 const lines=[];
 let abortedResponse,abortSeen;
 const abortReady=new Promise(resolve=>{abortSeen=resolve;});
 const server=createServer((req,res)=>{
  if(req.url.startsWith('/abort')){
   abortedResponse=res;
   abortSeen();return;
  }
  req.resume();
  res.statusCode=req.url.startsWith('/error')?503:req.url.startsWith('/bad')?400:req.url.startsWith('/redirect')?302:200;
  res.end('ok');
 });
 const stop=startRequestMetrics(server,line=>lines.push(JSON.parse(line)));
 t.after(async()=>{stop();server.closeAllConnections();if(server.listening)await new Promise(resolve=>server.close(resolve));});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const port=server.address().port;
 const send=path=>new Promise((resolve,reject)=>{
  const req=request({host:'127.0.0.1',port,path,method:'POST',headers:{Authorization:'Bearer private-token','X-Account':'private-user'}},res=>{res.resume();res.once('end',()=>resolve(res.statusCode));});
  req.once('error',reject);req.end('private-body coordinates=15,100');
 });
 assert.equal(await send('/api/health/live?probe=secret'),200);
 assert.equal(await send('/api/health/ready'),200);
 t.mock.timers.tick(60_000);assert.equal(lines.length,0);
 assert.equal(await send('/success/private-identifier'),200);
 assert.equal(await send('/bad?private-query'),400);
 assert.equal(await send('/error/private-identifier'),503);
 assert.equal(await send('/redirect'),302);
 const aborted=request({host:'127.0.0.1',port,path:'/abort/private-coordinate'});
 aborted.on('error',()=>{});aborted.end();
 await abortReady;
 const closed=once(abortedResponse,'close');aborted.destroy();await closed;
 t.mock.timers.tick(59_999);assert.equal(lines.length,0);
 t.mock.timers.tick(1);
 assert.equal(lines.length,1);
 const report=lines[0];
 assert.deepEqual(Object.keys(report),['event','total','success2xx','client4xx','server5xx','other','aborted','admissionLimited','latencyBucketUpperMs','latencyCounts']);
 assert.deepEqual([report.total,report.success2xx,report.client4xx,report.server5xx,report.other,report.aborted],[5,1,1,1,1,1]);
 assert.equal(report.admissionLimited,0);
 assert.equal(report.latencyCounts.length,10);assert.equal(report.latencyCounts.reduce((a,b)=>a+b,0),5);
 assert.doesNotMatch(JSON.stringify(report),/private|Bearer|coordinates/);
 t.mock.timers.tick(60_000);assert.equal(lines.length,1);
 await send('/success');
 stop();stop();t.mock.timers.tick(120_000);assert.equal(lines.length,1);
 assert.equal(await send('/success'),200);
});
