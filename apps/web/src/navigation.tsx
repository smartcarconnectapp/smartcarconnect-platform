import {createContext,useContext,useLayoutEffect,useRef} from 'react';
export const NavigationContext=createContext<{register:(check:()=>boolean)=>()=>void;canLeave:()=>boolean;canReload?:()=>boolean}>({register:()=>()=>{},canLeave:()=>true});
export function useNavigationGuard(blocked:boolean){
 const {register}=useContext(NavigationContext),current=useRef(blocked);current.current=blocked;
 useLayoutEffect(()=>register(()=>current.current),[register]);
}

type WorkLocation={accountId:string;vehicleId:string;periodId:string;work:string|null};
const locationKey='scc-work-location-v1';
export function readWorkLocation(accountId:string):WorkLocation|null{
 try{const value=JSON.parse(sessionStorage.getItem(locationKey)??'null');return value&&value.accountId===accountId&&typeof value.vehicleId==='string'&&typeof value.periodId==='string'&&(value.work===null||typeof value.work==='string')?value:null;}catch{return null;}
}
export function rememberWorkLocation(value:WorkLocation){try{sessionStorage.setItem(locationKey,JSON.stringify(value));}catch{/* storage unavailable: in-memory navigation remains usable */}}
export function clearWorkLocation(){try{sessionStorage.removeItem(locationKey);}catch{}}
