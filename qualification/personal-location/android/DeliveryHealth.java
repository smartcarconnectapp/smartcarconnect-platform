package app.smartcarconnect.releasebridge;
/** Monotonic delivery watermark. Starting collection is not a server acknowledgement. */
final class DeliveryHealth {
    static final long WINDOW=300_000L;
    private long reference; private boolean warned;
    DeliveryHealth(long now){reference=now;}
    void acknowledge(long now){if(now>=reference){reference=now;warned=false;}}
    void pauseForStationary(long now){if(now>=reference){reference=now;warned=false;}}
    boolean warnOnce(long now){
        if(warned||now<reference||now-reference<WINDOW)return false;
        warned=true;return true;
    }
}
