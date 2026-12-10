export function registerPwa(onWaiting:(worker:ServiceWorker)=>void) {
 if(!('serviceWorker' in navigator)||!import.meta.env.PROD)return ()=>{};
 let disposed=false;let reloading=false;const hadController=Boolean(navigator.serviceWorker.controller);
 const inspect=(reg:ServiceWorkerRegistration)=>{if(!disposed&&reg.waiting&&navigator.serviceWorker.controller)onWaiting(reg.waiting);};
 const change=()=>{if(hadController&&!reloading){reloading=true;location.reload();}};
 navigator.serviceWorker.addEventListener('controllerchange',change);
 void navigator.serviceWorker.register('/sw.js').then(reg=>{
  inspect(reg);
  reg.addEventListener('updatefound',()=>{const worker=reg.installing;worker?.addEventListener('statechange',()=>{if(worker.state==='installed')inspect(reg);});});
 }).catch(()=>{/* online web shell remains usable */});
 return ()=>{disposed=true;navigator.serviceWorker.removeEventListener('controllerchange',change);};
}
