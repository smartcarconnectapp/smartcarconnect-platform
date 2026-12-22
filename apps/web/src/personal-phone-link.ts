const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
type PhoneLinkScope={kind:string;vehicleId:string;periodId:string;scopeId:string};
export type ShareAction = 'start' | 'stop';
export function companyDriverPhoneLink(scope:{kind:string;vehicleId:string;periodId:string;scopeId:string},action:ShareAction):string|null {
 if((action!=='start'&&action!=='stop')||scope.kind!=='COMPANY'||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+'&kind=COMPANY&action='+action;
}
export function personalGuestPhoneLink(scope:{vehicleId:string;periodId:string;scopeId:string},action:ShareAction):string|null {
 if((action!=='start'&&action!=='stop')||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+'&kind=PERSONAL_GUEST&action='+action;
}
export function personalPhoneLink(scope:{kind:string;vehicleId:string;periodId:string;scopeId:string},action?:ShareAction):string|null {
 if((action!==undefined&&action!=='start'&&action!=='stop')||scope.kind!=='PERSONAL'||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+(action?'&action='+action:'');
}

// Keep regular driver and owner share links unchanged, even during a pilot.
// The web can offer this only after an authenticated, matching route-watch response.
// Native consent and the database lease are still required to start a watch.
export function personalRouteWatchStartLink(scope:PhoneLinkScope,result:{scope:PhoneLinkScope;mode:string;currentState:string}|null,enabled:boolean):string|null {
 if(!enabled||!result||result.mode!=='routine'||result.currentState!=='not_sharing'||scope.kind!=='PERSONAL')return null;
 const current=result.scope;
 if(!current||current.kind!==scope.kind||current.vehicleId!==scope.vehicleId||current.periodId!==scope.periodId||current.scopeId!==scope.scopeId)return null;
 const link=personalPhoneLink(scope,'start');
 return link?link+'&watch=OWNER_WATCH_V1':null;
}

// This ID is a lookup hint, not consent or an authentication credential.
// Android must claim the server record using its own current device authentication.
export function homeShareRequestLink(requestId:string):string|null {
 if(typeof requestId!=='string'||requestId.length!==36||!uuid.test(requestId))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#home='+requestId;
}
// Explicit release package avoids the PWA capturing its own same-origin URL.
// Keep the opaque, short-lived request and authenticated native claim unchanged.
export function nativeHomeShareIntentLink(requestId:string,userAgent:string):string|null {
 const https=homeShareRequestLink(requestId);
 if(!https||!/Android/i.test(userAgent)||!/Chrome\//i.test(userAgent))return https;
 return 'intent://smartcarconnect.vercel.app/gps/phone.html#home='+requestId+
  '#Intent;scheme=https;package=app.smartcarconnect.releasebridge;S.browser_fallback_url='+encodeURIComponent(https)+';end';
}
