import {Component,Suspense,useContext,type ReactNode} from 'react';
import {NavigationContext} from './navigation';
import {hasOwnerDraft} from './owner-draft-recovery';
// A React.lazy rejection can be cached for the lifetime of the page. Never retry
// a write or automatically reload a page with unrelated work still mounted.
class RouteErrorBoundary extends Component<{children:ReactNode;recover:()=>boolean},{failed:boolean;blocked:boolean}>{
 state={failed:false,blocked:false};
 static getDerivedStateFromError(){return {failed:true,blocked:false};}
 render(){return this.state.failed?<section role="alert" className="rounded-xl border border-border bg-surface p-4 text-sm"><p className="font-semibold">ยังเปิดส่วนนี้ไม่ได้</p><p className="mt-1">ตรวจสอบอินเทอร์เน็ตและงานที่ยังไม่ได้บันทึก หากเคยกดส่งรายการแล้ว ให้ตรวจผลก่อนส่งซ้ำ</p><button type="button" className="mt-3 min-h-11 rounded-xl border border-border px-3 font-semibold text-action-ink" onClick={()=>{if(!this.props.recover())this.setState({blocked:true});}}>เปิดแอปใหม่</button>{this.state.blocked&&<p role="status" className="mt-2">ยังเปิดใหม่ไม่ได้ กรุณาเชื่อมต่อและบันทึกหรือตรวจสอบงานเดิมให้เรียบร้อยก่อน</p>}</section>:this.props.children;}
}
export function RouteLoading({children}:{children:ReactNode}){
 const {canLeave,canReload}=useContext(NavigationContext);
 const recover=()=>{if(!navigator.onLine||hasOwnerDraft()||!(canReload?canReload():canLeave()))return false;window.location.reload();return true;};
 return <RouteErrorBoundary recover={recover}><Suspense fallback={<p role="status" className="rounded-xl border border-border bg-surface p-4 text-sm">กำลังเปิดส่วนนี้…</p>}>{children}</Suspense></RouteErrorBoundary>;
}
