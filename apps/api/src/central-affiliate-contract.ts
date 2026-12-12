/**
 * A11 isolated contract. NOT wired to any live route, writer or provider.
 * All proof objects must eventually come from a trusted server-side adapter;
 * neither a browser payload nor a URL alone establishes authorization.
 * No network access, metadata scraping, user IDs or persistent writes.
 */
export type ExactIdentity = Readonly<{
 marketplace: 'SHOPEE_TH'; sellerId: string; itemId: string; variantId: string;
}>;
export type IdentityProof = Readonly<{
 identity: ExactIdentity; verified: boolean; expiresAt: number; policyVersion: string;
}>;
export type Policy = Readonly<{
 providerAuthorized: boolean; privacyAuthorized: boolean; channelAuthorized: boolean;
 queueEnabled: boolean; affiliateEnabled: boolean; commercialHostingAuthorized: boolean;
 accountId: string; channelId: string; version: string; expiresAt: number;
}>;
export type CentralLink = Readonly<{
 identity: ExactIdentity; accountId: string; channelId: string;
 url: string; status: 'DRAFT'|'ACTIVE'|'RETIRED';
 verified: boolean; expiresAt: number; policyVersion: string;
}>;
export type WorkItem = Readonly<{identity: ExactIdentity; listingUrl: string;
 status: 'MISSING'|'UNDER_REVIEW'|'BLOCKED'|'READY'}>;
export type Reorder = Readonly<{originalUrl: string; effectiveUrl: string;
 source: 'ORIGINAL'|'AFFILIATE'; disclosure: string|null}>;
const numeric = /^[1-9][0-9]{0,29}$/;
const affiliateUrl = /^https:\/\/(s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}$/;
const current = (expiry:number, now:number) => Number.isFinite(now)&&Number.isFinite(expiry)&&expiry>now;
function key(i:ExactIdentity):string|null {
 if(i.marketplace!=='SHOPEE_TH'||!numeric.test(i.sellerId)||!numeric.test(i.itemId)
 ||!(i.variantId==='SINGLE_VERIFIED'||numeric.test(i.variantId)))return null;
 return [i.marketplace,i.sellerId,i.itemId,i.variantId].join(':');
}
function cleanIdentity(i:ExactIdentity):ExactIdentity {
 return {marketplace:i.marketplace,sellerId:i.sellerId,itemId:i.itemId,variantId:i.variantId};
}
function policyValid(p:Policy,now:number):boolean {
 return p.providerAuthorized===true&&p.privacyAuthorized===true&&p.channelAuthorized===true
 &&!!p.accountId&&!!p.channelId&&!!p.version&&current(p.expiresAt,now);
}
function proofKey(proof:IdentityProof|null,p:Policy,now:number):string|null {
 return proof&&proof.verified===true&&proof.policyVersion===p.version&&current(proof.expiresAt,now)
 ?key(proof.identity):null;
}
function candidates(k:string, links:readonly CentralLink[],p:Policy):CentralLink[] {
 return links.filter(l=>l.accountId===p.accountId&&l.channelId===p.channelId&&key(l.identity)===k&&l.status!=='RETIRED');
}
function usable(l:CentralLink,p:Policy,now:number):boolean {
 return l.status==='ACTIVE'&&l.verified===true&&l.policyVersion===p.version&&current(l.expiresAt,now)&&affiliateUrl.test(l.url);
}
export function missingLinkQueue(proofs:readonly IdentityProof[],links:readonly CentralLink[],p:Policy,now:number):WorkItem[] {
 if(!policyValid(p,now)||p.queueEnabled!==true)return [];
 const unique=new Map<string,ExactIdentity>();
 for(const proof of proofs){const k=proofKey(proof,p,now);if(k!==null)unique.set(k,cleanIdentity(proof.identity));}
 return [...unique.entries()].sort(([a],[b])=>a<b?-1:a>b?1:0).map(([k,identity])=>{
  const matches=candidates(k,links,p);
  const status:WorkItem['status']=matches.length===0?'MISSING':matches.length!==1?'BLOCKED':
   matches[0].status==='DRAFT'?'UNDER_REVIEW':usable(matches[0],p,now)?'READY':'BLOCKED';
  return {identity,listingUrl:'https://shopee.co.th/product/'+identity.sellerId+'/'+identity.itemId,status};
 });
}
export function resolveReorder(originalUrl:string,proof:IdentityProof|null,links:readonly CentralLink[],p:Policy,now:number,preferOriginal=false):Reorder {
 const fallback:Reorder={originalUrl,effectiveUrl:originalUrl,source:'ORIGINAL',disclosure:null};
 if(preferOriginal||!policyValid(p,now)||p.affiliateEnabled!==true||p.commercialHostingAuthorized!==true)return fallback;
 const k=proofKey(proof,p,now);if(k===null)return fallback;
 const matches=candidates(k,links,p);
 if(matches.length!==1||!usable(matches[0],p,now))return fallback;
 return {originalUrl,effectiveUrl:matches[0].url,source:'AFFILIATE',disclosure:'แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์นี้'};
}
