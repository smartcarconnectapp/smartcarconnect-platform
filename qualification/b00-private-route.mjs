import {networkInterfaces} from 'node:os';
import assert from 'node:assert/strict';
export function privateHost(s){
 if(typeof s!=='string'||!/^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$/.test(s))return false;
 const [a,b,c,d]=s.split('.').map(Number);
 return [a,b,c,d].every(n=>n<=255)&&d>0&&d<255&&(a===10||a===172&&b>=16&&b<=31||a===192&&b===168);
}
const int=s=>s.split('.').reduce((n,x)=>(n*256+Number(x))>>>0,0);
export function route(host,peer,interfaces=networkInterfaces()){
 assert.ok(privateHost(host)&&privateHost(peer)&&host!==peer,'Exact private host and peer required');
 const eligible=Object.values(interfaces).flat().filter(x=>x.family==='IPv4'&&!x.internal&&x.address===host);
 assert.equal(eligible.length,1,'Selected address must be uniquely assigned locally');
 const m=int(eligible[0].netmask);
 assert.ok(m!==0&&m!==0xffffffff&&((~m>>>0)&((~m>>>0)+1))===0,'Valid local subnet required');
 assert.equal((int(host)&m)>>>0,(int(peer)&m)>>>0,'Same local subnet required');
 const h=int(peer)&(~m>>>0);
 assert.ok(h!==0&&(h>>>0)!==(~m>>>0),'Peer must be a host address');
 return Object.freeze({host,peer,port:55434});
}
export function peerAllowed(r,remote){return remote===r.peer;}
