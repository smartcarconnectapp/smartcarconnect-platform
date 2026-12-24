// Separate registration, no cache, no payload or account data on lock screen.
self.addEventListener('install',e=>e.waitUntil(self.skipWaiting()));
self.addEventListener('push',e=>e.waitUntil(self.registration.showNotification('SmartCarConnect',{
 body:'มีแจ้งเตือนต่ออายุรถของคุณ เปิด SmartCarConnect เพื่อดูรายละเอียดและรับทราบ',
 tag:'scc-renewal',icon:'/icons/icon-192.png'
})));
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil((async()=>{
 const target=new URL('/#scc-renewal-alerts',self.location.origin).href;
 const windows=await self.clients.matchAll({type:'window',includeUncontrolled:true});
 const existing=windows.find(c=>c.url===target);
 if(existing)return existing.focus();
 return self.clients.openWindow(target);
})());});
