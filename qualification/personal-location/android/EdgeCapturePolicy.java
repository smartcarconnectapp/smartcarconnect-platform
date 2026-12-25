package app.smartcarconnect.releasebridge;

/** In-boot cadence only. Unknown is never treated as stationary. */
final class EdgeCapturePolicy {
    static final long MOVING_MS=15_000L, STOPPED_MS=60_000L, LONG_STOPPED_MS=120_000L;
    static final long LEASE_MS=90_000L, BATCH_MS=60_000L, UPLOAD_MAX_AGE_MS=9*60_000L;
    // GNSS recovery uses elapsed callback time, not emitted/stored point cadence.
    static final long WATCHDOG_TICK_MS=15_000L, CALLBACK_SILENCE_MS=90_000L;
    enum Subscription { NONE, REMOVE, REGISTER, RECYCLE }
    static Subscription subscription(long now,boolean allowed,boolean providerEnabled,boolean registered,long lastCallbackOrRegistration){
        if(!allowed||!providerEnabled)return registered?Subscription.REMOVE:Subscription.NONE;
        if(!registered)return Subscription.REGISTER;
        return now>=lastCallbackOrRegistration&&now-lastCallbackOrRegistration>=CALLBACK_SILENCE_MS
            ?Subscription.RECYCLE:Subscription.NONE;
    }
    enum Motion { MOVING, STATIONARY, UNKNOWN }
    private long stationarySince=-1,lastEmission=-1;
    private Motion state=Motion.UNKNOWN;
    Motion observe(long now,boolean hasSpeed,boolean hasSpeedAccuracy,float speed,float speedAccuracy,float quality) {
        if(!hasSpeed||!hasSpeedAccuracy||!Float.isFinite(speed)||!Float.isFinite(speedAccuracy)||speed<0f||
            speedAccuracy<=0f||speedAccuracy>2f||!FreshFixQuality.preferred(quality)) {
            stationarySince=-1; return state=Motion.UNKNOWN;
        }
        if(speed-2*speedAccuracy>=1.5f){stationarySince=-1;return state=Motion.MOVING;}
        if(speed+2*speedAccuracy<=1.5f){
            if(stationarySince<0||now<stationarySince)stationarySince=now;
            return state=now-stationarySince>=30_000L?Motion.STATIONARY:Motion.UNKNOWN;
        }
        stationarySince=-1;return state=Motion.UNKNOWN;
    }
    long interval(long now){return state!=Motion.STATIONARY?MOVING_MS:
        stationarySince>=0&&now-stationarySince>=300_000L?LONG_STOPPED_MS:STOPPED_MS;}
    boolean due(long now){return lastEmission<0||(now>=lastEmission&&now-lastEmission>=interval(now));}
    void emitted(long now){lastEmission=now;}
    static long leaseEnd(long now,long serverRemaining){return now+Math.max(0L,Math.min(LEASE_MS,serverRemaining));}
    static boolean mayCapture(long now,long leaseEnd,boolean permitted,boolean stopped){return permitted&&!stopped&&now<leaseEnd;}
    static boolean uploadEligible(long now,long occurred){return occurred<=now&&now-occurred<UPLOAD_MAX_AGE_MS;}
}
