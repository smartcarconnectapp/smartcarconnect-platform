import {createRoadRouterGateway} from './osrm-gateway.js';
const key=process.env.SCC_OWNER_ROUTE_ROUTER_KEY;
if(!key)throw new Error('SCC_OWNER_ROUTE_ROUTER_KEY must be configured');
const server=createRoadRouterGateway(key);
server.listen(5201,'127.0.0.1');
for(const event of ['SIGTERM','SIGINT'] as const)process.once(event,()=>server.close());
