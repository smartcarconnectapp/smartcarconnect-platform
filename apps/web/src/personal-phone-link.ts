const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const watchSuffix=(action?:string)=>action==='start'&&import.meta.env.VITE_SCC_ROUTE_WATCH_NATIVE_CONSENT==='true'?'&watch=OWNER_WATCH_V1':'';
export type ShareAction = 'start' | 'stop';
export function companyDriverPhoneLink(scope:{kind:string;vehicleId:string;periodId:string;scopeId:string},action:ShareAction):string|null {
 if((action!=='start'&&action!=='stop')||scope.kind!=='COMPANY'||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+'&kind=COMPANY&action='+action+watchSuffix(action);
}
export function personalGuestPhoneLink(scope:{vehicleId:string;periodId:string;scopeId:string},action:ShareAction):string|null {
 if((action!=='start'&&action!=='stop')||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+'&kind=PERSONAL_GUEST&action='+action+watchSuffix(action);
}
export function personalPhoneLink(scope:{kind:string;vehicleId:string;periodId:string;scopeId:string},action?:ShareAction):string|null {
 if((action!==undefined&&action!=='start'&&action!=='stop')||scope.kind!=='PERSONAL'||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId+(action?'&action='+action:'')+watchSuffix(action);
}
