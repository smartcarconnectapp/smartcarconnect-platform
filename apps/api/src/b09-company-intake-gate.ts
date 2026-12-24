type Body=Record<string,unknown>;
// Older clients and personal claims retain their behavior. Gate the sensitive
// company target at the server before calling the SQL layer, not just in UI.
export const blockedCompanyIntake=(enabled:boolean,body:Body)=>!enabled&&(body.action==='claim'||body.action==='ownerLinkClaim')&&
 (Object.hasOwn(body,'companyId')||Object.hasOwn(body,'periodId'));
export function projectCompanyIntake<T extends Body>(enabled:boolean,action:unknown,result:T){
 if(enabled||(action!=='inbox'&&action!=='ownerLinkPreview'))return result;
 const {companyVehicles:_,companyVehiclesHasMore:__,...gateClosed}=result;
 return gateClosed;
}
