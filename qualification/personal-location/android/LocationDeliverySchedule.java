package app.smartcarconnect.releasebridge;

/** Elapsed-time schedule; network changes can only wake a missed network round. */
final class LocationDeliverySchedule {
    static final long INTERVAL=300_000L, RETRY=30_000L, REPLAY_MAX=120_000L;
    private long at, afterGeneration;
    private boolean wakeOnNetwork;
    LocationDeliverySchedule(long start){at=start;}
    long due(long generation){return wakeOnNetwork&&generation!=afterGeneration?0:at;}
    void normal(long started){at=started+INTERVAL;wakeOnNetwork=false;}
    void retry(long now,long generation,boolean networkFailure){
        at=now+RETRY;afterGeneration=generation;wakeOnNetwork=networkFailure;
    }
    static boolean packetFresh(long now,long created){return now>=created&&now-created<REPLAY_MAX;}
}