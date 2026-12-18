// Only an explicit Owner test may probe. Never forward the caller's cookies or authorization.
export function shopeeAffiliateProbeUrl(value: unknown): URL|null {
 if(typeof value!=='string'||!/^https:\/\/(?:s\.shopee\.co\.th|th\.shp\.ee)\/[A-Za-z0-9_-]{1,200}(?:\?[A-Za-z0-9%=&._~-]{1,700})?$/.test(value))return null;
 return new URL(value);
}
function safeHop(url:URL){
 return url.protocol==='https:'&&!url.username&&!url.password&&!url.port&&
   ['s.shopee.co.th','th.shp.ee','shopee.co.th','www.shopee.co.th'].includes(url.hostname)&&url.href.length<=2000;
}
function productPage(url:URL,sourceUrl?:string){
 if(!['shopee.co.th','www.shopee.co.th'].includes(url.hostname))return false;
 const path=url.pathname;
 if(/^\/(?:product|opaanlp)\/[1-9]\d{0,29}\/[1-9]\d{0,29}\/?$/.test(path)||/\/[^/]{1,300}-i\.[1-9]\d{0,29}\.[1-9]\d{0,29}\/?$/.test(path))return true;
 // Shopee-generated compact product page (observed on a real Portal redirect).
 if(/^\/_lx[A-Za-z0-9_-]{1,64}\/[1-9]\d{6,29}\/?$/.test(path))return true;
 // Store-slug routes are only product evidence if they match the already saved
 // Shopee item path. A tracked generic landing page must not pass.
 if(!sourceUrl||!/^\/[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}\/[1-9]\d{6,29}\/?$/.test(path)||
    /^\/(?:buyer|cart|checkout|login|verify|captcha|error|error_page|shop|seller|search|user|account|page|campaign|category|voucher|help)\//i.test(path))return false;
 try{
  const source=new URL(sourceUrl);
  return source.protocol==='https:'&&!source.username&&!source.password&&!source.port&&
    ['shopee.co.th','www.shopee.co.th'].includes(source.hostname)&&source.pathname.replace(/\/$/,'')===path.replace(/\/$/,'');
 }catch{return false;}
}
function affiliateTracking(url:URL){
 return url.searchParams.get('utm_medium')==='affiliates'&&
   /^an_[0-9]{1,30}$/.test(url.searchParams.get('utm_source')??'')&&
   /^[A-Za-z0-9_-]{3,120}$/.test(url.searchParams.get('uls_trackid')??'');
}
export async function testShopeeAffiliateLink(value:string,transport:typeof fetch=fetch,sourceUrl?:string):Promise<boolean>{
 let url=shopeeAffiliateProbeUrl(value);if(!url)return false;
 const signal=AbortSignal.timeout(7000),visited=new Set<string>();
 try{
  for(let hops=0;hops<6;hops++){
   if(!safeHop(url)||visited.has(url.href))return false;
   visited.add(url.href);
   const r:Response=await transport(url,{method:'HEAD',redirect:'manual',signal,cache:'no-store',credentials:'omit',referrerPolicy:'no-referrer'});
   if(![301,302,303,307,308].includes(r.status))return r.status===200&&productPage(url,sourceUrl)&&affiliateTracking(url);
   const next:string|null=r.headers.get('location');if(!next)return false;
   url=new URL(next,url);
  }
 }catch{return false;}
 return false;
}
