// Read only when explicitly requested. Match the existing native saved-product URL boundary.
export function copiedProductUrl(text:string):string|null{
 if(!text||text.length>8000)return null;
 const urls=[...new Set(text.match(/https?:\/\/[^\s]+/gi)??[])];
 if(urls.length!==1)return null;
 const url=urls[0];
 if(url.length>2000||/[\u0000-\u001f\u007f-\u009f\\]/.test(url)||!/^https:\/\/(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)\/.+$/.test(url))return null;
 return url;
}
