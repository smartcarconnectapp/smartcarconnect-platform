export function registerPwa(onWaiting:(worker:ServiceWorker)=>void) {
 if(!('serviceWorker' in navigator)||!import.meta.env.PROD)return ()=>{};
 let disposed=false;let reloading=false;let previous=navigator.serviceWorker.controller;
 let registration:ServiceWorkerRegistration|undefined;
 let installing:ServiceWorker|null=null;
 const inspect=()=>{if(!disposed&&registration?.waiting&&navigator.serviceWorker.controller)onWaiting(registration.waiting);};
 const onState=()=>{if(installing?.state==='installed')inspect();};
 const onUpdate=()=>{installing?.removeEventListener('statechange',onState);installing=registration?.installing??null;installing?.addEventListener('statechange',onState);};
 const change=()=>{const next=navigator.serviceWorker.controller;if(previous&&next!==previous&&!reloading){reloading=true;location.reload();}previous=next;};
 navigator.serviceWorker.addEventListener('controllerchange',change);
 void navigator.serviceWorker.register('/sw.js').then(reg=>{
  if(disposed)return;registration=reg;inspect();reg.addEventListener('updatefound',onUpdate);onUpdate();
 }).catch(()=>{/* online web shell remains usable */});
 return ()=>{disposed=true;navigator.serviceWorker.removeEventListener('controllerchange',change);registration?.removeEventListener('updatefound',onUpdate);installing?.removeEventListener('statechange',onState);};
}
