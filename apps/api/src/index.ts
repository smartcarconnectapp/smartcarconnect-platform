import {createDatabase} from './database.js';
import {createIdentity} from './identity.js';
import {createApi} from './server.js';
const db=createDatabase(process.env);
const revision=process.env.RENDER_GIT_COMMIT??process.env.SCC_REVISION??'local';
const server=createApi(db,revision,createIdentity(process.env));
server.listen(Number(process.env.PORT??3001),'0.0.0.0',()=>console.log('SmartCarConnect API listening'));
for(const signal of ['SIGTERM','SIGINT'] as const)process.once(signal,()=>server.close(()=>void db.close()));
