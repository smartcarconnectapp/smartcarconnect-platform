const appId='app.smartcarconnect.releasebridge';
type RelatedAppNavigator={getInstalledRelatedApps?:()=>Promise<unknown>};
type InstalledApp={version:string|null};
export type AndroidInstallCheck =
 | {status:'installed';app:InstalledApp} | {status:'missing'} | {status:'unknown'};

// Only the canonical, configured install surface may treat a successful empty result as absent.
// Unavailable API, timeouts and malformed results must never force a reinstall.
export async function checkSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,associationVerified=false,timeoutMs=1500):Promise<AndroidInstallCheck>{
 const related=agent as RelatedAppNavigator;
 if(typeof related.getInstalledRelatedApps!=='function')return {status:'unknown'};
 let timer:ReturnType<typeof setTimeout>|undefined;
 try {
  const result=await Promise.race([related.getInstalledRelatedApps(),new Promise<null>(resolve=>{timer=setTimeout(()=>resolve(null),timeoutMs);})]);
  if(!Array.isArray(result))return {status:'unknown'};
  const installed=result.find(value=>value&&typeof value==='object'&&value.platform==='play'&&value.id===appId);
  if(installed)return {status:'installed',app:{version:typeof installed.version==='string'?installed.version:null}};
  return {status:associationVerified?'missing':'unknown'};
 }catch{return {status:'unknown'};}
 finally{if(timer!==undefined)clearTimeout(timer);}
}
export async function installedSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,timeoutMs=1500):Promise<InstalledApp|null>{
 const result=await checkSmartCarAndroidApp(agent,false,timeoutMs);
 return result.status==='installed'?result.app:null;
}
export async function hasInstalledSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,timeoutMs=1500):Promise<boolean>{
 return (await installedSmartCarAndroidApp(agent,timeoutMs))!==null;
}
export function androidOffer(allowed:boolean,release:unknown,check:AndroidInstallCheck,onDemand=false):'install'|'update'|'unknown'|null{
 if(!allowed)return null;
 if(check.status==='missing')return 'install';
 if(check.status==='unknown')return onDemand?'unknown':null;
 if(release!=='rc13'&&release!=='rc14'&&release!=='rc15')return null;
 const code=check.app.version?.match(/^(?:0\.1\.0-rc)?(\d+)$/)?.[1];
 // Missing version evidence is not evidence that the APK is outdated.
 return code&&Number(code)<(release==='rc15'?15:release==='rc14'?14:13)?'update':null;
}
