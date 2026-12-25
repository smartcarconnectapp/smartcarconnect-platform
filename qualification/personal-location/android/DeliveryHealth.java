package app.smartcarconnect.releasebridge;
/** Monotonic delivery watermark. Starting collection is not a server acknowledgement. */
final class DeliveryHealth {
    static final long WINDOW=300_000L, RECOVERY_GRACE=60_000L, RECENT_FIX=120_000L;
    enum Warning { NONE, NO_FRESH_FIX, NO_UPLOAD_RECEIPT, UNKNOWN }
    private long reference; private boolean warned;
    DeliveryHealth(long now){reference=now;}
    void acknowledge(long now){if(now>=reference){reference=now;warned=false;}}
    void pauseForStationary(long now){if(now>=reference){reference=now;warned=false;}}
    boolean warnOnce(long now){return warning(now,false,-1,-1)!=Warning.NONE;}
    Warning warning(long now,boolean edgeObserved,long recoveryAt,long lastValidFix){
        if(warned||now<reference)return Warning.NONE;
        // Early warning is restricted to an attempted recovery still lacking a valid fix.
        // Ordinary stationary capture/batch cadence remains covered by the 5-minute window.
        boolean early=edgeObserved&&recoveryAt>=reference&&now>=recoveryAt&&
            now-recoveryAt>=RECOVERY_GRACE&&lastValidFix<recoveryAt;
        if(!early&&now-reference<WINDOW)return Warning.NONE;
        warned=true;
        if(!edgeObserved)return Warning.UNKNOWN;
        return lastValidFix>=0&&now>=lastValidFix&&now-lastValidFix<=RECENT_FIX
            ?Warning.NO_UPLOAD_RECEIPT:Warning.NO_FRESH_FIX;
    }
}
