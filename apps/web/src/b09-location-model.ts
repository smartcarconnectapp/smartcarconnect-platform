export type LocationScope =
  { kind: 'PERSONAL'; scopeId: string; vehicleId: string; periodId: string } |
  { kind: 'COMPANY'; organizationId: string; fleetUseId?: string; vehicleId: string; periodId: string };
export type SharingState = 'not_started' | 'sharing' | 'stopped' | 'unknown';
export type LocationPoint = { occurredAt: string; latitude: number; longitude: number; accuracyMeters: number };
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const intervalWithGrace = 7 * 60_000;
const object = (val: unknown): Record<string,unknown> | null =>
  val !== null && typeof val === 'object' && !Array.isArray(val) ? val as Record<string,unknown> : null;
const finite = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n);
const timestamp = (x: unknown): x is string => typeof x === 'string' && /(?:Z|[+-]\d{2}:\d{2})$/i.test(x) && Number.isFinite(Date.parse(x));
export const isValidScope = (s: LocationScope) => [s.vehicleId, s.periodId,
  ...(s.kind === 'PERSONAL' ? [s.scopeId] : [s.organizationId, ...(s.fleetUseId ? [s.fleetUseId] : [])])].every(x=>uuid.test(x));
export function matchingTrial(choices: unknown, scope: LocationScope, now: number): string | null {
  if (!Array.isArray(choices) || !isValidScope(scope)) throw Error('Invalid vehicle scope');
  const matched = choices.map(object).filter(c => c && c.vehicleId === scope.vehicleId &&
    c.periodId === scope.periodId && c.scopeKind === scope.kind &&
    (scope.kind === 'PERSONAL' ? c.scopeId === scope.scopeId :
      c.organizationId === scope.organizationId && (scope.fleetUseId ? c.fleetUseId === scope.fleetUseId : c.fleetUseId === null)) &&
    typeof c.trialId === 'string' && uuid.test(c.trialId) && timestamp(c.endsAt) && Date.parse(c.endsAt) > now);
  if (matched.length > 1) throw Error('Ambiguous vehicle scope');
  return typeof matched[0]?.trialId === 'string' ? matched[0].trialId : null;
}
export function readLocation(payload: unknown, now: number) {
  const p = object(payload);
  if (p?.status !== 'ready' || !Object.hasOwn(p,'latest')) throw Error('Invalid location response');
  const state: SharingState = p.sharingState === 'not_started' || p.sharingState === 'sharing' || p.sharingState === 'stopped' ? p.sharingState : 'unknown';
  const o = object(p.latest);
  if (p.latest !== null && (!o || !timestamp(o.occurredAt) || Date.parse(o.occurredAt) > now + 30_000 ||
      !finite(o.latitude) || Math.abs(o.latitude) > 90 || !finite(o.longitude) || Math.abs(o.longitude) > 180 ||
      !finite(o.accuracyMeters) || o.accuracyMeters < 0 || o.accuracyMeters > 10_000)) throw Error('Invalid location point');
  const point: LocationPoint | null = o ? { occurredAt:o.occurredAt as string, latitude:o.latitude as number, longitude:o.longitude as number, accuracyMeters:o.accuracyMeters as number } : null;
  return { state, point, apkAvailable:p.apkAvailable===true, phoneLinked:typeof p.phoneLinked==='boolean' ? p.phoneLinked : undefined };
}
export function isStale(point: LocationPoint, now: number): boolean {
  return now - Date.parse(point.occurredAt) > intervalWithGrace;
}
