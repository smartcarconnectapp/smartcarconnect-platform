const attemptPattern=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const TTL=120000;
export const bridgeMarkerKey='scc:personal-device-link:v1';
export const bridgePrefix='#phone-link?';
export const releasePhoneOrigin='https://smartcarconnect.vercel.app';
export type PendingDeviceLink={attempt:string;accountId:string;vehicle:string;scope:string;period:string;expires:number;kind?:'COMPANY'|'PERSONAL_GUEST'};
export function nativeEnrollmentLink(attempt:string) {
 return attemptPattern.test(attempt)?releasePhoneOrigin+'/gps/phone.html#connect='+attempt:null;
}
 // The enrollment gesture can explicitly launch the signed release package in Chrome.
 // Only the opaque attempt is carried; the existing server/device challenge still applies.
export function nativeEnrollmentIntentLink(attempt:string, userAgent:string) {
 const https=nativeEnrollmentLink(attempt);
 if(!https||!/Android/i.test(userAgent)||!/Chrome\//i.test(userAgent))return https;
 return 'intent://smartcarconnect.vercel.app/gps/phone.html#connect='+attempt+
  '#Intent;scheme=https;package=app.smartcarconnect.releasebridge;S.browser_fallback_url='+encodeURIComponent(https)+';end';
}
export function decodeEnrollmentCallback(hash:string,storage:string|null,accountId:string,now:number) {
 if(!hash.startsWith(bridgePrefix)||!Number.isFinite(now))return null;
 try{
  const input=new URLSearchParams(hash.slice(bridgePrefix.length));
  const attempt=input.get('attempt'),challenge=input.get('challenge');
  if([...input.keys()].join(',')!=='attempt,challenge'||!attempt||!attemptPattern.test(attempt)||!challenge||!hex.test(challenge))return null;
  const m=JSON.parse(storage??'null') as PendingDeviceLink|null;
  if(!m||(m.kind!==undefined&&m.kind!=='COMPANY'&&m.kind!=='PERSONAL_GUEST')||m.attempt!==attempt||m.accountId!==accountId||!Number.isFinite(m.expires)||m.expires<=now||m.expires>now+TTL||
   ![m.accountId,m.vehicle,m.scope,m.period].every(v=>typeof v==='string'&&attemptPattern.test(v)))return null;
  return {m,challenge};
 }catch{return null;}
}
