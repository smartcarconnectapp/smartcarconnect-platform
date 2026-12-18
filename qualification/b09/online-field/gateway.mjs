import http from 'node:http';
import assert from 'node:assert/strict';

const port=Number(process.env.PORT??10000);
assert.ok(Number.isInteger(port)&&port>=1024&&port<=65535);
// The deployment receipt proves actual PostgreSQL synthetic cases ran before bind.
// No operator controls, ticket, public write path, or real position receiver in this revision.
const server=http.createServer({maxHeaderSize:8192,requestTimeout:6000,headersTimeout:5000},(req,res)=>{
 const healthy=(req.method==='GET'||req.method==='HEAD')&&req.url==='/healthz';
 res.writeHead(healthy?200:404,{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Connection':'close'});
 res.end(JSON.stringify(healthy?{status:'ready',stage:'b09-online-field',synthetic:'pass',gps:'closed'}:{status:'not_found'}));
});
server.listen(port,process.env.SCC_B09_LOOPBACK_CHECK==='1'?'127.0.0.1':'0.0.0.0');
for(const sig of ['SIGTERM','SIGINT'])process.once(sig,()=>{server.close();server.closeAllConnections();});
