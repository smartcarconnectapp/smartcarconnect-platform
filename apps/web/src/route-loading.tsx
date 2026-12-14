import {Component,Suspense,type ReactNode} from 'react';
// Local fallback keeps identity, navigation and unrelated mounted forms intact.
// No automatic reload or retry of an uncertain write when an old chunk is unavailable.
class RouteErrorBoundary extends Component<{children:ReactNode},{failed:boolean}>{
 state={failed:false};
 static getDerivedStateFromError(){return {failed:true};}
 render(){return this.state.failed?<section role="alert" className="rounded-xl border border-border bg-surface p-4 text-sm"><p className="font-semibold">ยังเปิดส่วนนี้ไม่ได้</p><p className="mt-1">ตรวจสอบการเชื่อมต่อ หากมีเวอร์ชันใหม่ให้บันทึกงานที่ค้างก่อนอัปเดต หรือกลับมาเปิดแอปใหม่เมื่อพร้อม</p></section>:this.props.children;}
}
export function RouteLoading({children}:{children:ReactNode}){
 return <RouteErrorBoundary><Suspense fallback={<p role="status" className="rounded-xl border border-border bg-surface p-4 text-sm">กำลังเปิดส่วนนี้…</p>}>{children}</Suspense></RouteErrorBoundary>;
}
