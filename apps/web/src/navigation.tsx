import {createContext,useContext,useLayoutEffect,useRef} from 'react';
export const NavigationContext=createContext<{register:(check:()=>boolean)=>()=>void;canLeave:()=>boolean}>({register:()=>()=>{},canLeave:()=>true});
export function useNavigationGuard(blocked:boolean){
 const {register}=useContext(NavigationContext),current=useRef(blocked);current.current=blocked;
 useLayoutEffect(()=>register(()=>current.current),[register]);
}
