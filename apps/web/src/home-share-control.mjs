// View decision layer for the home vehicle card. This module never sends a command.
// A native service or authenticated scoped receipt is the source of status.
const sameScope = (a,b) => !!a && !!b &&
  ['accountId','kind','vehicleId','periodId','scopeId'].every(k =>
    typeof a[k]==='string' && a[k].length>0 && a[k]===b[k]);

export function homeShareControl({scope, canShare, device, receipt, pending, isOnline}) {
  if (!canShare || !scope) return {visible:false};
  const report = sameScope(scope,receipt?.scope) ? receipt.state : null;
  const request = sameScope(scope,pending?.scope) ? pending.action : null;
  const result = (state, primary, checked=false) => ({visible:true,state,primary,checked});

  // Local stop takes effect immediately, but must not masquerade as a server receipt.
  if (request==='stop') return result('stopping',null);
  // Preserve a stop action when the known local session is still active without Internet.
  if (report==='sharing') return result(isOnline?'sharing':'waiting-to-send','stop',true);
  if (request==='start') return result(isOnline?'starting':'waiting-to-start','cancel-start');
  // An unavailable/stale result is not permission to start a second session.
  if (report!=='stopped') return result('checking',null);

  if (device==='missing') return result('off','install');
  if (device==='unknown') return result('off','open-or-install');
  if (device==='unpaired') return result('off','pair');
  if (device==='ready') return result('off','start');
  return result('checking',null);
}
