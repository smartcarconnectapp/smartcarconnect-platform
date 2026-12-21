const appId='app.smartcarconnect.releasebridge';
type RelatedAppNavigator={getInstalledRelatedApps?:()=>Promise<unknown>};
type InstalledApp={version:string|null};
export async function installedSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,timeoutMs=1500):Promise<InstalledApp|null>{
 const related=agent as RelatedAppNavigator;
 if(typeof related.getInstalledRelatedApps!=='function')return null;
 let timer:ReturnType<typeof setTimeout>|undefined;
 try {
  const result=await Promise.race([related.getInstalledRelatedApps(),new Promise<null>(resolve=>{timer=setTimeout(()=>resolve(null),timeoutMs);})]);
  const installed=Array.isArray(result)?result.find(value=>value&&typeof value==='object'&&value.platform==='play'&&value.id===appId):null;
  return installed?{version:typeof installed.version==='string'?installed.version:null}:null;
 }catch{return null;}
 finally{if(timer!==undefined)clearTimeout(timer);}
}
export async function hasInstalledSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,timeoutMs=1500):Promise<boolean>{
 return (await installedSmartCarAndroidApp(agent,timeoutMs))!==null;
}
export function androidOffer(allowed:boolean,release:unknown,installed:InstalledApp|null):'install'|'update'|null{
 if(!allowed)return null;
 if(!installed)return 'install';
 if(release!=='rc13')return null;
 const code=installed.version?.match(/^(?:0\.1\.0-rc)?(\d+)$/)?.[1];
 return code&&Number(code)>=13?null:'update';
}
