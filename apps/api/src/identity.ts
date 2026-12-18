/** Identity-provider verification only. This result is not domain authorization. */
const allowedProviders=['google','facebook','custom:line','email'] as const;
const stagingAuth='https://mnoevtwjngysachswivj.supabase.co';
type Provider=typeof allowedProviders[number];
type Config={url:string;key:string;providers:Provider[];manualLinking:boolean};
export type IdentityResult={kind:'verified';subject:string;providers:Provider[];sessionId:string}|{kind:'unauthorized'|'unavailable'};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function provider(v:unknown):v is Provider{return typeof v==='string'&&(allowedProviders as readonly string[]).includes(v);}
function claims(token:string):{sub?:unknown;session_id?:unknown;exp?:unknown;iss?:unknown;role?:unknown}|null {
 try{return JSON.parse(Buffer.from(token.split('.')[1],'base64url').toString('utf8'));}catch{return null;}
}
export function createIdentity(env:NodeJS.ProcessEnv,transport:typeof fetch=fetch){
 const url=env.SCC_AUTH_URL,key=env.SCC_AUTH_PUBLISHABLE_KEY;
 const staging=env.SCC_ENV==='staging'&&env.SCC_B09_ISOLATED_AUTH==='true';
 let config:Config|null=null;
 if(url||key||env.SCC_AUTH_PROVIDERS){
  if(url!==(staging?stagingAuth:'https://dlgqnjsyseshrsetdvte.supabase.co')||!key||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key))throw new Error('Invalid DEV auth boundary');
  const providers=(env.SCC_AUTH_PROVIDERS??'').split(',').map(x=>x.trim()).filter(Boolean);
  if(!providers.every(provider)||new Set(providers).size!==providers.length||(staging?(providers.length!==1||providers[0]!=='email'):providers.includes('email')))throw new Error('Invalid auth provider allowlist');
  config={url,key,providers,manualLinking:!staging&&env.SCC_AUTH_MANUAL_LINKING==='true'};
 }
 return {
  config:()=>config?{url:config.url,publishableKey:config.key,providers:config.providers,manualLinking:config.manualLinking}:null,
  verify:async(header:string|undefined):Promise<IdentityResult>=>{
   const token=header?.match(/^Bearer ([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)$/i)?.[1];
   if(!token||token.length>12000)return {kind:'unauthorized'};
   if(!config||config.providers.length===0)return {kind:'unavailable'};
   const c=claims(token);
   // Reject malformed claims early; never trust decoded claims until the provider validates the same bearer.
   if(!c||typeof c.sub!=='string'||!uuid.test(c.sub)||typeof c.session_id!=='string'||!uuid.test(c.session_id)||c.iss!==config.url+'/auth/v1'||c.role!=='authenticated'||typeof c.exp!=='number'||c.exp<=Date.now()/1000)return {kind:'unauthorized'};
   try{
    const r=await transport(config.url+'/auth/v1/user',{headers:{apikey:config.key,Authorization:'Bearer '+token},redirect:'error',cache:'no-store',signal:AbortSignal.timeout(8000)});
    if(r.status===401||r.status===403)return {kind:'unauthorized'};
    if(!r.ok)return {kind:'unavailable'};
    const u=await r.json() as {id?:unknown;role?:unknown;is_anonymous?:unknown;identities?:unknown};
    if(u.id!==c.sub||u.role!=='authenticated'||u.is_anonymous!==false||!Array.isArray(u.identities))return {kind:'unauthorized'};
    const providers=[...new Set(u.identities.map((x:unknown)=>x&&typeof x==='object'&&'provider' in x?x.provider:null).filter(provider))];
    if(!providers.some(x=>config!.providers.includes(x)))return {kind:'unauthorized'};
    return {kind:'verified',subject:c.sub,sessionId:c.session_id,providers};
   }catch{return {kind:'unavailable'};}
  }
 };
}
export type Identity=ReturnType<typeof createIdentity>;
