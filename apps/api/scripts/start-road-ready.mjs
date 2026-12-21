import {spawn} from 'node:child_process';
import {existsSync} from 'node:fs';
import {fileURLToPath} from 'node:url';

const routerWanted=process.env.SCC_ROUTER_PROCESS_ENABLED==='true'&&
 process.env.SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED==='true'&&
 process.env.SCC_OWNER_ROUTE_ROUTER==='osrm-loopback';
let child;
if(routerWanted&&process.platform==='linux'&&process.arch==='x64'){
 const exe=fileURLToPath(new URL('../.owner-road-bundle/osrm-routed',import.meta.url));
 const lib=fileURLToPath(new URL('../.owner-road-bundle/lib',import.meta.url));
 const loader=fileURLToPath(new URL('../.owner-road-bundle/lib/ld-musl-x86_64.so.1',import.meta.url));
 const graph=fileURLToPath(new URL('../.owner-road-bundle/roads.osrm',import.meta.url));
 if(existsSync(loader)&&existsSync(exe)&&existsSync(graph+'.properties')){
  try{
   // Only the API can reach this socket. Never expose native access logs or inherit service secrets.
   child=spawn(loader,['--library-path',lib,exe,'--ip','127.0.0.1','--port','5000','--algorithm','mld','--threads','2',graph],{
    stdio:'ignore',env:{PATH:'/usr/bin:/bin',LANG:'C.UTF-8',TZ:'UTC'},
   });
   child.once('error',()=>console.warn('SCC optional road router unavailable'));
   child.once('exit',(_code,signal)=>{if(!signal)console.warn('SCC optional road router stopped');});
  }catch{console.warn('SCC optional road router unavailable');}
 }else console.warn('SCC optional road bundle unavailable');
}
// The API owns its health/GPS and shutdown handlers; router availability is never an API dependency.
const stopRouter=()=>{if(child&&!child.killed&&child.exitCode===null)child.kill('SIGTERM');};
try{await import('../dist/index.js');}catch(err){stopRouter();throw err;}
if(child)for(const s of ['SIGTERM','SIGINT'])process.once(s,stopRouter);
