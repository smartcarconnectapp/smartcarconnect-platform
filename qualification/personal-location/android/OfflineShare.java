package app.smartcarconnect.releasebridge;

/** Elapsed time only. An offline permit authorizes capture, never network transmission. */
final class OfflineShare {
 static final long MAX=8L*60*60*1000, LIVE=90_000L, DRAIN=15_000L;
 static long until(long start,long remaining,boolean opted){
  return start+Math.max(0L,Math.min(opted?MAX:EdgeCapturePolicy.LEASE_MS,remaining));
 }
 static boolean historyTurn(long now,long lastLive,long lastHistory,long lastAck){
  return lastAck>0 && lastLive>=0 && now>=lastLive && now-lastLive<45_000L
   && (lastHistory<0||now-lastHistory>=DRAIN);
 }
 static final class Fault {
  private long began=-1;
  private long warnedAt=-1; private int attempts;
  void failed(long at){if(began<0)began=at;attempts++;}
  void recovered(){began=-1;warnedAt=-1;attempts=0;}
  boolean due(long now,boolean active,boolean online){
   if(!active||!online||attempts<2||began<0||now-began<60_000L||warnedAt>=0&&now-warnedAt<60_000L)return false;
   warnedAt=now;return true;
  }
 }
}
