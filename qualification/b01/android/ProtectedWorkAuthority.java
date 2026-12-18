package app.smartcarconnect.b00syntheticpair;

/** Fail closed using the server's clock and a conservative monotonic deadline. */
final class ProtectedWorkAuthority {
    private final long deadline;
    final long maxDelayMs;
    ProtectedWorkAuthority(long requestStarted,long localNow,long serverNow,long serverEnd,long maxDelaySeconds) {
        if(requestStarted>localNow||serverEnd<=serverNow||maxDelaySeconds<=0||maxDelaySeconds>2678400)
            throw new IllegalArgumentException("No work authority");
        deadline=Math.addExact(requestStarted,serverEnd-serverNow);
        if(deadline<=localNow)throw new IllegalArgumentException("Work authority expired");
        maxDelayMs=Math.min(60000,Math.multiplyExact(maxDelaySeconds,1000));
    }
    long remaining(long localNow){return Math.max(0,deadline-localNow);}
    boolean canRetry(long localNow,long firstQueued){return localNow>=firstQueued&&remaining(localNow)>0&&localNow-firstQueued<maxDelayMs;}
}
