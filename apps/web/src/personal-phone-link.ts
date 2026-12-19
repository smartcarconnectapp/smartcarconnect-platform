const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
export function personalPhoneLink(scope:{kind:string;vehicleId:string;periodId:string;scopeId:string}):string|null {
 if(scope.kind!=='PERSONAL'||![scope.vehicleId,scope.periodId,scope.scopeId].every(z=>uuid.test(z)))return null;
 return 'https://smartcarconnect.vercel.app/gps/phone.html#vehicleId='+scope.vehicleId+'&periodId='+scope.periodId+'&scopeId='+scope.scopeId;
}
