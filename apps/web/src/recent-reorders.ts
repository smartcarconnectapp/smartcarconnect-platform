import {useEffect,useRef,useState} from 'react';

const ONE_DAY=24*60*60*1000;
const idPattern=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
type Entries=Record<string,number>;
const empty=():Entries=>Object.create(null) as Entries;
function valid(value:unknown,now=Date.now()):Entries{
 const result=empty();
 if(value&&typeof value==='object'&&!Array.isArray(value)){
  for(const [id,expires] of Object.entries(value).slice(0,200)){
   if(idPattern.test(id)&&Number.isSafeInteger(expires)&&expires>now&&expires<=now+ONE_DAY)result[id]=expires;
  }
 }
 return result;
}
function read(key:string):Entries|null{
 try{const raw=localStorage.getItem(key);if(!raw||raw.length>16000)return empty();return valid(JSON.parse(raw));}catch{return null;}
}
function write(key:string,items:Entries){
 try{if(Object.keys(items).length)localStorage.setItem(key,JSON.stringify(items));else localStorage.removeItem(key);}catch{/* Device storage may be disabled. Keep this session usable. */}
}

// This is a device-local display hint. It is never purchase or cashback evidence.
export function useRecentReorders(accountId:string){
 const key='scc-reorder-purchase-prompt:v1:'+accountId;
 const [state,setState]=useState(()=>({key,entries:read(key)??empty()}));
 const current=useRef(state);
 const active=state.key===key?state.entries:empty();
 function update(entries:Entries){current.current={key,entries};setState(current.current);}
 useEffect(()=>{
  const sync=()=>{
   const saved=read(key)??(current.current.key===key?current.current.entries:empty());
   const entries=valid(saved);
   update(entries);
   write(key,entries);
  };
  sync();
  const onStorage=(e:StorageEvent)=>{if(e.key===key||e.key===null)sync();};
  const onVisible=()=>{if(document.visibilityState==='visible')sync();};
  window.addEventListener('storage',onStorage);
  document.addEventListener('visibilitychange',onVisible);
  return()=>{window.removeEventListener('storage',onStorage);document.removeEventListener('visibilitychange',onVisible);};
 },[key]);
 useEffect(()=>{
  const next=Math.min(...Object.values(active));
  if(!Number.isFinite(next))return;
  const timer=window.setTimeout(()=>{
   const entries=valid(read(key)??(current.current.key===key?current.current.entries:empty()));
   update(entries);write(key,entries);
  },Math.max(1,next-Date.now()+1));
  return()=>window.clearTimeout(timer);
 },[key,active]);
 function change(id:unknown,clickedAt?:number){
  if(typeof id!=='string'||!idPattern.test(id))return;
  const entries=valid(read(key)??(current.current.key===key?current.current.entries:empty()));
  if(clickedAt!==undefined){if(clickedAt+ONE_DAY>Date.now())entries[id]=clickedAt+ONE_DAY;}
  else delete entries[id];
  const limited=valid(entries);write(key,limited);update(limited);
 }
 return {has:(id:string)=>active[id]>Date.now(),remember:(id:string,clickedAt:number)=>change(id,clickedAt),clear:(id:unknown)=>change(id)};
}
