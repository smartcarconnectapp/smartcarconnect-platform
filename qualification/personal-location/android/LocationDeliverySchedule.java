package app.smartcarconnect.releasebridge;

/** Elapsed-time schedule; network changes can only wake a missed network round. */
final class LocationDeliverySchedule {
    static final long INTERVAL=60_000L, RETRY=30_000L, REPLAY_MAX=120_000L;
    private long at, afterGeneration;
    private boolean wakeOnNetwork;
    LocationDeliverySchedule(long start){at=start;}
    long due(long generation){return wakeOnNetwork&&generation!=afterGeneration?0:at;}
    private static final long FIRST_FIX_MS=27_000L, EXTRA_FIX_MS=18_000L, SEND_RESERVE_MS=3_000L;
    // The server rejects accepted fix timestamps separated by 45 seconds or less.
    private static final long FIX_SPACING_MS=47_000L;
    static long firstFixBudget(long now,long deadline){
        return Math.max(0L,Math.min(FIRST_FIX_MS,deadline-now));
    }
    static long extraFixBudget(long began,long now,long deadline,boolean canCollect){
        return canCollect?Math.max(0L,Math.min(EXTRA_FIX_MS,Math.min(deadline,began+INTERVAL)-now-SEND_RESERVE_MS)):0L;
    }
    static long nextNormal(long started,long acceptedFixAt){
        return Math.max(started+INTERVAL,acceptedFixAt>0?acceptedFixAt+FIX_SPACING_MS:0L);
    }
    // Only a successfully authorized edge permit may accelerate uploads.
    // Sampling/consent/lease stay unchanged. Unknown values fail back to 60s.
    static long edgeInterval(int serverSeconds){return serverSeconds==15?15_000L:INTERVAL;}
    static long nextEdge(long started,int serverSeconds){return started+edgeInterval(serverSeconds);}
    void edge(long started,int serverSeconds){at=nextEdge(started,serverSeconds);wakeOnNetwork=false;}
    void normal(long started){normal(started,0L);}
    void normal(long started,long acceptedFixAt){at=nextNormal(started,acceptedFixAt);wakeOnNetwork=false;}
    void retry(long now,long generation,boolean networkFailure){
        at=now+RETRY;afterGeneration=generation;wakeOnNetwork=networkFailure;
    }
    static boolean packetFresh(long now,long created){return now>=created&&now-created<REPLAY_MAX;}
}