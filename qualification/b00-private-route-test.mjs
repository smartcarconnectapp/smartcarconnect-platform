import assert from 'node:assert/strict';
import {privateHost,route,peerAllowed} from './b00-private-route.mjs';
const net={test:[{family:'IPv4',internal:false,address:'192.168.8.20',netmask:'255.255.255.0'}]};
let n=0;function ok(x){assert.ok(x);n++}function deny(h,p,ns=net){assert.throws(()=>route(h,p,ns));n++}
const r=route('192.168.8.20','192.168.8.21',net);ok(r.port===55434&&peerAllowed(r,'192.168.8.21'));
ok(!peerAllowed(r,'192.168.8.22'));ok(!peerAllowed(r,'::ffff:192.168.8.21'));ok(!peerAllowed(r,'127.0.0.1'));
for(const h of ['0.0.0.0','8.8.8.8','127.0.0.1','172.15.0.1','100.64.0.1','192.168.08.1','192.168.8.1:55434','example.com','192.168.8.255'])ok(!privateHost(h));
deny('192.168.8.20','192.168.9.21');deny('192.168.8.20','192.168.8.20');deny('192.168.8.30','192.168.8.21');deny('192.168.8.20','8.8.8.8');deny('192.168.8.20','192.168.8.21',{test:[{...net.test[0],internal:true}]});
deny('192.168.8.20','192.168.8.21',{test:[{...net.test[0],netmask:'0.0.0.0'}]});
console.log('TOTAL PRIVATE ROUTE '+n+' PASS (synthetic interfaces)');
