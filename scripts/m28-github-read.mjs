import {spawnSync} from 'node:child_process';
import assert from 'node:assert/strict';
const root='https://api.github.com/repos/smartcarconnectapp/smartcarconnect-platform';
const candidate='de967ae4ec8251a69314157334f7ca202683644e', priorMain='47ba509aacf6b64cd7e2ebfe6792a48d3202e0f0';
const transient=new Set([5,6,7,18,28,52,55,56,92]);
const retryStatus=new Set([408,429,500,502,503,504]);
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
export async function getJson(path,{runner=spawnSync,delay=pause,token=process.env.GH_TOKEN}={}){
 assert(typeof token==='string'&&token.length>0&&!/[^\x21-\x7e]/.test(token),'GitHub token missing or unsafe header characters');
 assert(/^\/(branches\/main|pulls\/62|actions\/runs\/\d+|actions\/runs\?event=push&head_sha=[a-f0-9]{40})$/.test(path),'unapproved read endpoint');
 const env={...process.env};for(const k of ['GH_TOKEN','GITHUB_TOKEN','SCC_DEV_ADMIN_URL','SCC_DEV_CA_PEM','DATABASE_URL','MIGRATION_DATABASE_URL'])delete env[k];
 for(let attempt=1;attempt<=3;attempt++){
  const p=runner('curl',['--disable','--silent','--show-error','--connect-timeout','5','--max-time','10','--proto','=https','--http1.1','--header','@-','--write-out','\\n%{http_code}',root+path],{input:'Authorization: Bearer '+token+'\nAccept: application/vnd.github+json\nConnection: close\n',env,encoding:'utf8',maxBuffer:4*1024*1024});
  if(p.error)throw Error('GitHub read client failed to execute');
  let retry=false;
  if(p.status!==0){
   if(!transient.has(p.status))throw Error('GitHub read failed: curl exit '+p.status);
   retry=true;
  }else{
   const raw=String(p.stdout),split=raw.lastIndexOf('\n');
   const status=Number(raw.slice(split+1));
   if(status===200){
    try{return JSON.parse(raw.slice(0,split));}catch{throw Error('GitHub read response invalid JSON');}
   }
   if(!retryStatus.has(status))throw Error('GitHub read rejected: HTTP '+status);
   retry=true;
  }
  if(retry&&attempt<3){console.log('Transient GitHub read failure; bounded retry '+attempt+'/2');await delay(500*attempt);}
 }
 throw Error('GitHub read unavailable after three attempts');
}
export async function checkSource(qualified=true){
 const main=await getJson('/branches/main');
 const p=await getJson('/pulls/62');
 assert.equal(main.commit.sha,priorMain,'main moved; reconcile before effect');
 assert.equal(p.state,'open');if(qualified){assert.equal(p.draft,true);assert.equal(p.merged,false);}assert.equal(p.base.sha,priorMain);assert.equal(p.head.sha,candidate);assert.equal(p.head.repo.id,1490773785);
 if(qualified)for(const id of [49191550991,49191550990]){
  const r=await getJson('/actions/runs/'+id);assert.equal(r.head_sha,candidate);assert.equal(r.conclusion,'success');
 }
 console.log(qualified?'Exact main, PR62 and both qualification runs verified':'Exact main and PR62 verified for isolated rehearsal');
}
export async function checkRehearsal(){
 const sha=process.env.GITHUB_SHA;assert(/^[a-f0-9]{40}$/.test(sha||''),'invalid delivery SHA');
 const j=await getJson('/actions/runs?event=push&head_sha='+sha);
 assert(j.workflow_runs.some(x=>x.head_sha===sha&&x.head_branch==='commerce/m28-dev-delivery'&&x.path==='.github/workflows/a00-schema.yml'&&x.conclusion==='success'),'exact repair rehearsal not successful');
 const p=await getJson('/actions/runs/49190815022');assert.equal(p.head_sha,'8d5382bcbea4a7fbc567e91a2add056d5be2871d');assert.equal(p.conclusion,'success');
 console.log('Exact delivery rehearsal and existing M28 proof verified');
}
async function selfTest(){
 const opts={token:'test_token',delay:async()=>{}};
 let calls=0;
 const recovered=await getJson('/branches/main',{...opts,runner:()=>{calls++;return calls===1?{status:56}:calls===2?{status:0,stdout:'{}\n503'}:{status:0,stdout:'{"ok":true}\n200'};}});
 assert.deepEqual(recovered,{ok:true});assert.equal(calls,3);
 calls=0;await assert.rejects(getJson('/branches/main',{...opts,runner:()=>{calls++;return {status:0,stdout:'{}\n403'};}}),/HTTP 403/);assert.equal(calls,1);
 calls=0;await assert.rejects(getJson('/branches/main',{...opts,runner:()=>{calls++;return {status:56};}}),/three attempts/);assert.equal(calls,3);
 calls=0;await assert.rejects(getJson('/branches/main',{...opts,runner:()=>{calls++;return {status:60};}}),/curl exit 60/);assert.equal(calls,1);
 calls=0;await getJson('/branches/main',{...opts,token:'synthetic.jwt-like_token+part/==',runner:(_cmd,_args,options)=>{calls++;assert(options.input.startsWith('Authorization: Bearer synthetic.jwt-like_token+part/==\n'));return {status:0,stdout:'{}\n200'};}});assert.equal(calls,1);
 for(const token of ['', 'invalid\nX-Injected:yes','invalid\r','invalid token','invalid\t']){calls=0;await assert.rejects(getJson('/branches/main',{...opts,token,runner:()=>{calls++;throw Error('must not execute');}}),/unsafe header characters/);assert.equal(calls,0);}
 console.log('PASS bounded transient recovery, permanent denial, exhaustion, TLS rejection, opaque token and header safety');
}
if(process.argv[2]==='--self-test')await selfTest();
if(process.argv[2]==='--source')await checkSource();
if(process.argv[2]==='--isolated-source')await checkSource(false);
if(process.argv[2]==='--rehearsal')await checkRehearsal();
