package app.smartcarconnect.b00qualification;

import java.util.UUID;
import java.util.Locale;
import java.util.ArrayDeque;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.TimeZone;
import java.math.BigDecimal;
import java.math.RoundingMode;

/**
 * B00 isolated real-payload preparation. NOT wired to Android or a network.
 * Requires explicit session admission by caller. Memory-only, no resume.
 * One event in flight; a lost response keeps its immutable ID and body.
 * Caller must check permission/consent and call stop before any further send.
 */
public final class EphemeralFixQueue {
    public interface Clock { long utcMillis(); long elapsedMillis(); }
    private static final long MAX_AGE=60000L, MAX_SESSION=14400000L;
    private final UUID session;
    private final Clock clock;
    private final long endWall,endMono,startWall,startMono;
    private long lastWall,lastMono;
    private int admitted;
    private boolean stopped;
    private final ArrayDeque<Event> items=new ArrayDeque<>();
    public static final class Event {
        public final UUID id;
        public final String body;
        private final long wall,mono;
        private Event(UUID id,String body,long wall,long mono) {
            this.id=id;this.body=body;this.wall=wall;this.mono=mono;
        }
    }
    public EphemeralFixQueue(UUID session,Clock clock,long durationMs,boolean explicitConsent) {
        if(!explicitConsent || session==null || clock==null || durationMs<=0 || durationMs>MAX_SESSION)
            throw new IllegalArgumentException("Bounded explicit consent required");
        this.session=session;this.clock=clock;
        startWall=lastWall=clock.utcMillis();startMono=lastMono=clock.elapsedMillis();
        endWall=Math.addExact(startWall,durationMs);endMono=Math.addExact(startMono,durationMs);
    }
    private boolean live(){
        if(stopped)return false;
        long w=clock.utcMillis(),m=clock.elapsedMillis();
        if(w<lastWall||m<lastMono||w>=endWall||m>=endMono){stop();return false;}
        lastWall=w;lastMono=m;return true;
    }
    private static boolean finite(double n){return !Double.isNaN(n)&&!Double.isInfinite(n);}
    private static String decimal(double n,int scale){return BigDecimal.valueOf(n).setScale(scale,RoundingMode.HALF_UP).toPlainString();}
    private static String iso(long ms){SimpleDateFormat f=new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",Locale.US);f.setTimeZone(TimeZone.getTimeZone("UTC"));return f.format(new Date(ms));}
    /** Called only for a V1-accepted, nonmock fix; additional fail-closed contract checks. */
    public synchronized boolean offer(boolean accepted,boolean mock,long fixWall,long fixMono,double lat,double lon,double accuracy) {
        if(!live()||!accepted||mock||!items.isEmpty())return false;
        if(fixWall<startWall||fixMono<startMono||fixWall>lastWall||fixMono>lastMono)return false;
        if(lastWall-fixWall>MAX_AGE||lastMono-fixMono>MAX_AGE)return false;
        if(Math.abs((lastWall-fixWall)-(lastMono-fixMono))>5000L)return false;
        if(!finite(lat)||!finite(lon)||!finite(accuracy)||Math.abs(lat)>90||Math.abs(lon)>180||accuracy<0||accuracy>99999999.99)return false;
        UUID id=UUID.randomUUID();
        String body="{\"schemaVersion\":1,\"sessionId\":\""+session+"\",\"events\":[{\"producerEventId\":\""+id+"\",\"occurredAt\":\""+iso(fixWall)+"\",\"latitude\":"+decimal(lat,6)+",\"longitude\":"+decimal(lon,6)+",\"accuracyMeters\":"+decimal(accuracy,2)+"}]}";
        items.add(new Event(id,body,fixWall,fixMono));admitted++;return true;
    }
    /** Re-check deadline before each attempt; never return stale/off-duty items. */
    public synchronized Event next(){
        if(!live())return null;
        while(!items.isEmpty()&&(lastWall-items.peek().wall>MAX_AGE||lastMono-items.peek().mono>MAX_AGE))items.remove();
        return items.peek();
    }
    /** Only authenticated receipt for the exact current event may acknowledge it. */
    public synchronized boolean acknowledge(UUID id,String status){
        Event e=next();if(e==null||!e.id.equals(id))return false;
        if(!"accepted".equals(status)&&!"duplicate".equals(status))return false;
        items.remove();return true;
    }
    public synchronized int size(){next();return items.size();}
    public synchronized void stop(){stopped=true;items.clear();}
    public synchronized void revoke(){stop();}
}
