// Only an explicit Owner test may probe. Never forward the caller's cookies or authorization.
export function shopeeAffiliateProbeUrl(value: unknown): URL|null {
 if(typeof value!=='string'||!/^https:\/\/(?:s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}(?:\?[A-Za-z0-9%=&._~-]{1,700})?$/.test(value))return null;
 return new URL(value);
}
function safeHop(url:URL){
 return url.protocol==='https:'&&!url.username&&!url.password&&!url.port&&
   ['s.shopee.co.th','th.shp.ee','shopee.co.th','www.shopee.co.th'].includes(url.hostname)&&url.href.length<=2000;
}
function productPage(url:URL){
 return ['shopee.co.th','www.shopee.co.th'].includes(url.hostname)&&
   (/^\/(?:product|opaanlp)\/[1-9]\d{0,29}\/[1-9]\d{0,29}\/?$/.test(url.pathname)||/\/[^/]{1,300}-i\.[1-9]\d{0,29}\.[1-9]\d{0,29}\/?$/.test(url.pathname));
}
function affiliateTracking(url:URL){
 return url.searchParams.get('utm_medium')==='affiliates'&&
   /^an_[0-9]{1,30}$/.test(url.searchParams.get('utm_source')??'')&&
   /^[A-Za-z0-9_-]{3,120}$/.test(url.searchParams.get('uls_trackid')??'');
}
export async function testShopeeAffiliateLink(value:string,transport:typeof fetch=fetch):Promise<boolean>{
 let url=shopeeAffiliateProbeUrl(value);if(!url)return false;
 const signal=AbortSignal.timeout(7000),visited=new Set<string>();
 try{
  for(let hops=0;hops<6;hops++){
   if(!safeHop(url)||visited.has(url.href))return false;
   visited.add(url.href);
   const r:Response=await transport(url,{method:'HEAD',redirect:'manual',signal,cache:'no-store',credentials:'omit',referrerPolicy:'no-referrer'});
   if(![301,302,303,307,308].includes(r.status))return r.status===200&&productPage(url)&&affiliateTracking(url);
   const next:string|null=r.headers.get('location');if(!next)return false;
   url=new URL(next,url);
  }
 }catch{return false;}
 return false;
}
