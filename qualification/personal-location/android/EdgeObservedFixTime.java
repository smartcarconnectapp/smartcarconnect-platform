package app.smartcarconnect.releasebridge;

/**
 * A measured GNSS fix carries a trusted Android elapsed-time stamp. Map that
 * stamp to UTC using the first authenticated positive permit's server time and
 * elapsed response-arrival time. This avoids future/old provider wall-clock
 * timestamps rejecting fresh measured fixes and avoids clock jumps/reordering.
 * The anchor is conservative by response latency; no coordinate is synthesized.
 */
final class EdgeObservedFixTime {
    final long serverAtPermit,elapsedAtPermit;
    EdgeObservedFixTime(long serverAtPermit,long elapsedAtPermit){
        if(serverAtPermit<=0||elapsedAtPermit<0)throw new IllegalArgumentException("Invalid permit time anchor");
        this.serverAtPermit=serverAtPermit;this.elapsedAtPermit=elapsedAtPermit;
    }
    long now(long elapsed){return elapsed<elapsedAtPermit?-1:serverAtPermit+(elapsed-elapsedAtPermit);}
    long observed(long measured,long elapsedNow){
        if(measured<elapsedAtPermit||!FreshFixQuality.recent(measured,elapsedNow))return -1;
        return now(measured);
    }
}