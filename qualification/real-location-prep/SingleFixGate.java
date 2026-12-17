package app.smartcarconnect.b00qualification;

/** First-slot acceptance predicate from hash-verified V1. No Android or I/O. */
public final class SingleFixGate {
    private final EphemeralFixQueue queue;
    private final long requested;
    private boolean closed,accepted;
    public SingleFixGate(EphemeralFixQueue queue,long requested,boolean consent,boolean permission){
        if(queue==null||!consent||!permission)throw new IllegalArgumentException("explicit consent and permission required");
        this.queue=queue;this.requested=requested;
    }
    public synchronized boolean offer(boolean permission,boolean gpsEnabled,boolean mock,boolean hasAccuracy,
            long now,long fixMono,long fixWall,double lat,double lon,double accuracy){
        if(closed||accepted)return false;
        if(!permission||!gpsEnabled){stop();return false;}
        long age=now-fixMono;
        // Same nonmock, age, request boundary and 60s first-slot checks as V1.
        boolean valid=!mock&&age>=0&&age<=60000&&fixMono>=requested&&now>=requested&&now-requested<=60000;
        if(!valid||!hasAccuracy)return false;
        accepted=queue.offer(true,false,fixWall,fixMono,lat,lon,accuracy);
        return accepted;
    }
    public synchronized EphemeralFixQueue.Event next(boolean permission,boolean gpsEnabled){
        if(!permission||!gpsEnabled){stop();return null;}
        return closed?null:queue.next();
    }
    public synchronized void stop(){closed=true;queue.stop();}
}
