package app.smartcarconnect.b00qualification;
/** Pair response contract; never extend the server grant by clock skew. */
public final class PeriodicPairWindow {
    public static long remaining(long issued,long expires,long duration,long localWall,long roundTrip){
        if(duration!=720000L||expires-issued!=duration||roundTrip<0||roundTrip>10000L)throw new IllegalArgumentException("PAIR_CONTRACT");
        long skew=localWall-issued;
        if(skew < -5000L || skew > roundTrip+5000L)throw new IllegalArgumentException("CLOCK_SKEW");
        long remaining=duration-roundTrip-1000L;
        if(remaining<670000L)throw new IllegalArgumentException("PAIR_BUDGET");
        return remaining;
    }
}
