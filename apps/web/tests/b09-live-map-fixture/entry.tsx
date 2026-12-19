import { createRoot } from 'react-dom/client';
import { B09DriverLocationCard, B09VehicleLocationCard } from '../../src/b09-vehicle-location';
import type { LocationScope } from '../../src/b09-location-model';
import '../../src/style.css';

const u=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const mode=new URLSearchParams(location.search).get('mode');
const scope:LocationScope=mode==='personal' ? {kind:'PERSONAL',vehicleId:u(1),periodId:u(2),scopeId:u(3)} :
  {kind:'COMPANY',vehicleId:u(1),periodId:u(2),organizationId:u(4)};
createRoot(document.getElementById('root')!).render(mode==='driver'?
  <B09DriverLocationCard token="local-fixture-only" scope={scope}/>:
  <B09VehicleLocationCard token="local-fixture-only" scope={scope}/>);
