import {createRoot} from 'react-dom/client';
import {B09VehicleLocationCard} from '../../src/b09-vehicle-location';
const id=(x:number)=>'fa000000-1000-4000-9000-'+String(x).padStart(12,'0');
createRoot(document.getElementById('root')!).render(<div>
 <input aria-label="ข้อมูลรถ" defaultValue="ร่างเดิม"/>
 <B09VehicleLocationCard heading={<h2>Tritron ทดสอบ</h2>} token="fixture-only"
 scope={{kind:'PERSONAL',scopeId:id(1),periodId:id(2),vehicleId:id(3)}}/>
</div>);
