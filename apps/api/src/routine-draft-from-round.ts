import { estimateHistoryRoadPairs } from './owner-history-road.js';
import { compactRoad, MAX_ROUTE_SHAPE_POINTS, parsePlanAnchors, type RouteSuggester } from './route-suggestion.js';

type Point = [number, number];
export type RoutineDraftFix = { latitude: number; longitude: number; accuracyMeters: number; occurredAt: string; segmentStart: boolean };
type Segment = { kind: 'sampled' | 'signal_gap'; reason?: 'missing_fix'|'low_accuracy'; from: string; to: string; road: Point[] | null };
export type RoutineDraft = {
  segments: Segment[];
  alignment: Point[] | null;
  requiresReview: true;
  usableFixCount: number;
  excludedFixCount: number;
  incomplete: boolean;
};
const GAP_MS = 7 * 60_000;
const MAX_ANCHOR_ACCURACY_M = 100;
const MAX_BRIDGES = 12;
const MAX_ANCHORS = 100;
const distanceMeters = (a: Point, b: Point) => 111195 * Math.hypot(
  b[0] - a[0], (((b[1] - a[1] + 540) % 360) - 180) * Math.cos((a[0] + b[0]) * Math.PI / 360),
);
const lngDelta = (a: number, b: number) => ((b - a + 540) % 360) - 180;
function distanceToRoad(fix: RoutineDraftFix, line: readonly Point[]): number{
 const c=Math.cos(fix.latitude*Math.PI/180),u=fix.longitude,v=fix.latitude;
 let nearest=Infinity;
 for(let i=1;i<line.length;i++){
  const a=line[i-1],b=line[i],x0=lngDelta(u,a[1])*c,y0=a[0]-v;
  const dx=lngDelta(a[1],b[1])*c,dy=b[0]-a[0],denom=dx*dx+dy*dy;
  const t=denom?Math.max(0,Math.min(1,-(x0*dx+y0*dy)/denom)):0;
  nearest=Math.min(nearest,111195*Math.hypot(x0+t*dx,y0+t*dy));
 }
 return nearest;
}
const asPoint = (fix: RoutineDraftFix): Point => [fix.latitude, fix.longitude];
const validFix = (fix: RoutineDraftFix) => Number.isFinite(Date.parse(fix.occurredAt)) &&
  Number.isFinite(fix.accuracyMeters) && fix.accuracyMeters >= 1 && fix.accuracyMeters <= MAX_ANCHOR_ACCURACY_M &&
  Number.isFinite(fix.latitude) && Math.abs(fix.latitude) <= 80 &&
  Number.isFinite(fix.longitude) && Math.abs(fix.longitude) <= 180;

export async function draftRoutineFromCompletedRound(
  fixes: readonly RoutineDraftFix[],
  round: { startedAt: string; endedAt: string; partial: boolean },
  suggest: RouteSuggester,
  reviewedWaypoints: ReadonlyMap<number, readonly Point[]> = new Map(),
): Promise<RoutineDraft | null> {
  const start = Date.parse(round.startedAt), end = Date.parse(round.endedAt);
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start || fixes.length < 2 || fixes.length > 1500) return null;
  const groups: RoutineDraftFix[][] = [];
  let broken = true, lastTimestamp = -Infinity;
  for (const fix of fixes) {
    const at = Date.parse(fix.occurredAt);
    if (!Number.isFinite(at) || at < start || at > end || at <= lastTimestamp) return null;
    lastTimestamp = at;
    if (fix.segmentStart) broken = true;
    if (!validFix(fix)) { broken = true; continue; }
    const latest = groups.at(-1)?.at(-1);
    if (!latest || broken || at - Date.parse(latest.occurredAt) > GAP_MS) groups.push([]);
    else if (Math.max(0,distanceMeters(asPoint(latest), asPoint(fix))-latest.accuracyMeters-fix.accuracyMeters) * 3600 / (at - Date.parse(latest.occurredAt)) > 150) return null;
    groups.at(-1)!.push(fix);
    broken = false;
  }
  if (!groups.length || groups.length - 1 > MAX_BRIDGES ||
      [...reviewedWaypoints.keys()].some(i => !Number.isInteger(i) || i < 0 || i >= groups.length - 1)) return null;
  const first = groups[0][0], last = groups.at(-1)!.at(-1)!;
  const anchorsIn = groups.flat();
  // Require observed movement; long gaps alone cannot manufacture a trip between stationary readings.
  if (anchorsIn.length < 3 || !anchorsIn.some(fix => distanceMeters(asPoint(first), asPoint(fix)) >= 250)) return null;
  const indexOfFix=new Map(fixes.map((fix,index)=>[fix,index] as const));
  // Use exactly the same bounded per-pair road calculation as the history map on short/medium trips.
  // On high-density trips retain ordered block routing, with the same fix-coverage checks.
  const reference=fixes.length<=49?await estimateHistoryRoadPairs(fixes,suggest,48):null;
  let incomplete = round.partial || Date.parse(first.occurredAt) - start > GAP_MS || end - Date.parse(last.occurredAt) > GAP_MS;
  const segments: Segment[] = [];
  async function addSegment(kind: Segment['kind'], left: RoutineDraftFix, right: RoutineDraftFix, anchors: Point[], evidence: readonly RoutineDraftFix[],referencePair?:Point[]|null,reason?:Segment['reason']) {
    const raw = referencePair!==undefined?referencePair:anchors.length >= 2 && anchors.length <= MAX_ANCHORS ? await suggest(anchors) : null;
    const road = raw && raw.length >= 2 && raw.length <= MAX_ROUTE_SHAPE_POINTS &&
      raw.every(point => Array.isArray(point) && point.length === 2 && Number.isFinite(point[0]) && Math.abs(point[0]) <= 80 &&
        Number.isFinite(point[1]) && Math.abs(point[1]) <= 180) &&
      distanceMeters(asPoint(left), raw[0]) <= 100 && distanceMeters(asPoint(right), raw.at(-1)!) <= 100 &&
      evidence.every(fix=>distanceToRoad(fix,raw)<=Math.max(25,Math.min(250,fix.accuracyMeters+10))) ? raw : null;
    if (!road) incomplete = true;
    segments.push({ kind, ...(reason?{reason}:{}), from: left.occurredAt, to: right.occurredAt, road });
  }
  for (const [i, group] of groups.entries()) {
    if (i > 0) {
      const left = groups[i - 1].at(-1)!, right = group[0];
      const anchors = parsePlanAnchors([asPoint(left), ...(reviewedWaypoints.get(i - 1) ?? []), asPoint(right)]);
      const skipped=fixes.slice(indexOfFix.get(left)!+1,indexOfFix.get(right)!);
      const observed=[left,...skipped,right];
      const missing=observed.slice(1).some((p,i)=>p.segmentStart||Date.parse(p.occurredAt)-Date.parse(observed[i].occurredAt)>GAP_MS);
      // Uncertain points do not become route anchors, but their bounded uncertainty can rule out a drastic shortcut.
      const evidence=observed.filter(p=>Number.isFinite(p.accuracyMeters)&&p.accuracyMeters>=1&&p.accuracyMeters<=200);
      await addSegment('signal_gap', left, right, anchors ?? [],evidence,undefined,missing?'missing_fix':'low_accuracy');
    }
    if(reference){
      for(let k=1;k<group.length;k++){
        const left=group[k-1],right=group[k];
        if(distanceMeters(asPoint(left),asPoint(right))<20)continue;
        await addSegment('sampled',left,right,[asPoint(left),asPoint(right)],[left,right],reference.pairs.get(indexOfFix.get(right)!)??null);
      }
      continue;
    }
    // Bound the route request without silently skipping any sampled interval.
    for (let offset = 0; offset + 1 < group.length; offset += MAX_ANCHORS - 1) {
      const subset = group.slice(offset, offset + MAX_ANCHORS);
      const anchors: Point[] = [asPoint(subset[0])];
      for (const fix of subset.slice(1)) if (distanceMeters(anchors.at(-1)!, asPoint(fix)) >= 15) anchors.push(asPoint(fix));
      const endFix = subset.at(-1)!;
      if (anchors.length > 1) {
        const endpoint = asPoint(endFix);
        if (distanceMeters(anchors.at(-1)!, endpoint) >= 15) anchors.push(endpoint);
        else anchors[anchors.length - 1] = endpoint;
        await addSegment('sampled', subset[0], endFix, anchors,subset);
      }
    }
  }
  // Missing routes or mismatched snapped endpoints are never bridged with a synthetic straight line.
  const outline: Point[] = [];
  for (const segment of segments) {
    if (!segment.road) continue;
    if (outline.length && distanceMeters(outline.at(-1)!, segment.road[0]) > 12) incomplete = true;
    outline.push(...segment.road);
  }
  const alignment = incomplete ? null : compactRoad(outline);
  return { segments, alignment, requiresReview: true, incomplete: incomplete || alignment === null,
    usableFixCount: anchorsIn.length, excludedFixCount: fixes.length-anchorsIn.length };
}
