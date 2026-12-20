// Separate scoped worker: no fetch handler, no cache, and no access to the commerce subscription.
self.addEventListener('install',e=>e.waitUntil(self.skipWaiting()));
self.addEventListener('push',e=>e.waitUntil(self.registration.showNotification('SmartCarConnect',{
 body:'มีเหตุเกี่ยวกับรถของคุณ เปิด SmartCarConnect เพื่อดูรายละเอียด',
 tag:'scc-route-watch',icon:'/icons/icon-192.png'
})));
self.addEventListener('notificationclick',e=>{
 e.notification.close();
 e.waitUntil((async()=>{
  const target=new URL('/#scc-route-alerts',self.location.origin).href;
  const windows=await self.clients.matchAll({type:'window',includeUncontrolled:true});
  const existing=windows.find(c=>c.url===target);
  if(existing)return existing.focus();
  return self.clients.openWindow(target);
 })());
});
