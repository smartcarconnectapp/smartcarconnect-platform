import React from 'react';
import {createRoot} from 'react-dom/client';
import {FleetWorkspace} from '../../src/fleet-workspace';
import '../../src/style.css';
if(location.hostname!=='127.0.0.1')throw new Error('Loopback-only fixture');
const role=new URLSearchParams(location.search).get('role')==='DRIVER'?'driver':'owner';
const access={accountId:'synthetic-'+role,token:'synthetic-browser-fixture'};
createRoot(document.getElementById('root')!).render(<FleetWorkspace access={access} initialOrganizationId="00000000-0000-0000-0000-000000000001" frontOffice/>);
