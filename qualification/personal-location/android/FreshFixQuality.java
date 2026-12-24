package app.smartcarconnect.releasebridge;

/** Select a recent measured fix, never invent or promote low accuracy to exact. */
final class FreshFixQuality {
    static final float TARGET_ACCURACY_METERS=30f;
    static final long MAX_FALLBACK_AGE_MS=15_000L;
    static boolean valid(float accuracy, long measured, long began) {
        return Float.isFinite(accuracy)&&accuracy>0f&&measured>=began;
    }
    static boolean preferred(float accuracy) {
        return Float.isFinite(accuracy)&&accuracy>0f&&accuracy<=TARGET_ACCURACY_METERS;
    }
    static boolean recent(long measured,long now) {
        return measured<=now&&now-measured<=MAX_FALLBACK_AGE_MS;
    }
    static boolean replace(float oldAccuracy,long oldMeasured,float incomingAccuracy,long incomingMeasured) {
        if(incomingMeasured<oldMeasured)return false;
        return !recent(oldMeasured,incomingMeasured)||incomingAccuracy<=oldAccuracy;
    }
    private FreshFixQuality(){}
}
