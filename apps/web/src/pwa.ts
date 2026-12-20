export function registerPwa(onWaiting:(worker:ServiceWorker)=>void,onActivated:()=>void) {
 if(!('serviceWorker' in navigator)||!import.meta.env.PROD)return ()=>{};
 let disposed=false;let previous=navigator.serviceWorker.controller;
 let registration:ServiceWorkerRegistration|undefined;
 let installing:ServiceWorker|null=null;
 let lastCheck=0;
 const check=()=>{
  if(disposed||!registration||!navigator.onLine||document.visibilityState!=='visible'||Date.now()-lastCheck<30000)return;
  lastCheck=Date.now();void registration.update().catch(()=>{});
 };
 const inspect=()=>{if(!disposed&&registration?.waiting&&navigator.serviceWorker.controller)onWaiting(registration.waiting);};
 const onState=()=>{if(installing?.state==='installed')inspect();};
 const onUpdate=()=>{installing?.removeEventListener('statechange',onState);installing=registration?.installing??null;installing?.addEventListener('statechange',onState);};
 // A different tab can activate a waiting worker. Never reload this tab implicitly.
 const change=()=>{const next=navigator.serviceWorker.controller;const changed=!!previous&&!!next&&next!==previous;previous=next;if(changed&&!disposed)onActivated();};
 navigator.serviceWorker.addEventListener('controllerchange',change);
 void navigator.serviceWorker.register('/sw.js',{updateViaCache:'none'}).then(reg=>{
  if(disposed)return;registration=reg;inspect();reg.addEventListener('updatefound',onUpdate);onUpdate();
  document.addEventListener('visibilitychange',check);window.addEventListener('online',check);check();
 }).catch(()=>{/* online web shell remains usable */});
 return ()=>{disposed=true;document.removeEventListener('visibilitychange',check);window.removeEventListener('online',check);navigator.serviceWorker.removeEventListener('controllerchange',change);registration?.removeEventListener('updatefound',onUpdate);installing?.removeEventListener('statechange',onState);};
}
