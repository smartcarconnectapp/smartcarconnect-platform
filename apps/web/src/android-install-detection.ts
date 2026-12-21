const appId='app.smartcarconnect.releasebridge';
type RelatedAppNavigator={getInstalledRelatedApps?:()=>Promise<unknown>};
export async function hasInstalledSmartCarAndroidApp(agent:Navigator|RelatedAppNavigator,timeoutMs=1500):Promise<boolean>{
 const related=agent as RelatedAppNavigator;
 if(typeof related.getInstalledRelatedApps!=='function')return false;
 let timer:ReturnType<typeof setTimeout>|undefined;
 try {
  const result=await Promise.race([related.getInstalledRelatedApps(),new Promise<null>(resolve=>{timer=setTimeout(()=>resolve(null),timeoutMs);})]);
  return Array.isArray(result)&&result.some(value=>value&&typeof value==='object'&&value.platform==='play'&&value.id===appId);
 }catch{return false;}
 finally{if(timer!==undefined)clearTimeout(timer);}
}
