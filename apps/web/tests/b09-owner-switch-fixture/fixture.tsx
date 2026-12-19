import {useState} from 'react';
import {OwnerPhoneReturnNotice,takeOwnerPhoneRequest,useOwnerPhoneSetup} from '../../src/b09-owner-handoff';
import {createRoot} from 'react-dom/client';
import {B09VehicleLocationCard} from '../../src/b09-vehicle-location';
const id=(x:number)=>'fa000000-1000-4000-9000-'+String(x).padStart(12,'0');
const access={token:'fixture-only',accountId:id(8)} as Parameters<typeof useOwnerPhoneSetup>[1];
function Fixture(){
 const [request,setRequest]=useState(takeOwnerPhoneRequest);
 const {setup,failed}=useOwnerPhoneSetup(request,access);
 return <div>
 <OwnerPhoneReturnNotice request={request} failed={failed}/>
 {request?.attemptId&&<div aria-hidden="true" style={{height:1400}}/>}
 <input aria-label="ข้อมูลรถ" defaultValue="ร่างเดิม"/>
 <B09VehicleLocationCard heading={<h2>Tritron ทดสอบ</h2>} token="fixture-only"
 ownerSetup={setup} onCancelOwnerSetup={()=>setRequest(null)}
 scope={{kind:'PERSONAL',scopeId:id(1),periodId:id(2),vehicleId:id(3)}}/>
</div>;
}
createRoot(document.getElementById('root')!).render(<Fixture/>);
