import {createRoot} from 'react-dom/client';
import {GaragePanel} from '../../src/garage';
import {FleetWorkspace} from '../../src/fleet-workspace';
import '../../src/style.css';
const f = new URLSearchParams(location.search);
const access={accountId:'scc-fixture',token:'fixture-only'};
if(f.get('area')==='app'){void import('../../src/main');}
else createRoot(document.getElementById('root')!).render(f.get('area')==='fleet'?
  <FleetWorkspace access={access} initialOrganizationId="00000000-0000-0000-0000-000000000104" frontOffice/>:
  <GaragePanel access={access}/>);
