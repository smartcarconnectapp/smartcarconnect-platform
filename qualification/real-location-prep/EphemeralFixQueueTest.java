package app.smartcarconnect.b00qualification;
import java.util.UUID;

public final class EphemeralFixQueueTest {
    static class Clock implements EphemeralFixQueue.Clock {
        long w=1760000000000L,m=1000L;
        public long utcMillis(){return w;} public long elapsedMillis(){return m;}
        void advance(long t){w+=t;m+=t;}
    }
    static int n;
    static void check(boolean x,String label){if(!x)throw new AssertionError(label);System.out.println("PASS "+label);n++;}
    static EphemeralFixQueue open(Clock c){return new EphemeralFixQueue(UUID.randomUUID(),c,900000,true);}
    static boolean offer(EphemeralFixQueue q,Clock c){return q.offer(true,false,c.w,c.m,12.3456789,45.1234567,3.145);}
    public static void main(String[] args){
        Clock c=new Clock();
        try{new EphemeralFixQueue(UUID.randomUUID(),c,900000,false);throw new AssertionError("consent");}catch(IllegalArgumentException expected){check(true,"explicit consent required");}
        try{new EphemeralFixQueue(UUID.randomUUID(),c,900001,true);throw new AssertionError("duration");}catch(IllegalArgumentException expected){check(true,"bounded duration");}
        EphemeralFixQueue q=open(c);check(q.next()==null,"initial empty");
        check(!q.offer(false,false,c.w,c.m,0,0,10)&&!q.offer(true,true,c.w,c.m,0,0,10),"reject unaccepted or mock");
        check(!q.offer(true,false,c.w,c.m,91,0,10)&&!q.offer(true,false,c.w,c.m,0,-181,10)&&!q.offer(true,false,c.w,c.m,Double.NaN,0,10)&&!q.offer(true,false,c.w,c.m,0,0,-1)&&!q.offer(true,false,c.w,c.m,0,0,Double.POSITIVE_INFINITY),"reject invalid numeric data");
        check(!q.offer(true,false,c.w+1,c.m,0,0,10),"reject future timestamp");
        c.advance(70000);check(!q.offer(true,false,c.w-60001,c.m-60001,0,0,10),"reject stale fix");
        check(!q.offer(true,false,c.w-6000,c.m,0,0,10),"reject inconsistent clocks");
        check(offer(q,c),"accepted synthetic representative fix");
        EphemeralFixQueue.Event first=q.next();
        check(first.body.contains("\"latitude\":12.345679")&&first.body.contains("\"longitude\":45.123457")&&first.body.contains("\"accuracyMeters\":3.15")&&first.body.contains(first.id.toString()),"canonical wire precision and identity");
        check(q.next()==first&&q.next().body.equals(first.body),"identical retry body");
        check(!q.acknowledge(UUID.randomUUID(),"accepted")&&!q.acknowledge(first.id,"retryable")&&q.size()==1,"reject unrelated or nonterminal receipt");
        check(q.acknowledge(first.id,"duplicate")&&q.size()==0,"matching duplicate acknowledges");
        check(offer(q,c)&&offer(q,c)&&!offer(q,c),"three fixes total per trial");
        q.revoke();check(q.next()==null&&q.size()==0&&!offer(q,c),"revoke clears and closes");
        q=open(c);check(offer(q,c),"fresh trial");c.advance(60001);check(q.next()==null,"expired fix removed");
        c.advance(840000);check(!offer(q,c)&&q.size()==0,"session expired");
        q=open(c);offer(q,c);c.w--;check(q.next()==null&&!offer(q,c),"clock rollback fails closed");
        q=open(c);offer(q,c);q.stop();check(q.next()==null&&!offer(q,c),"stop closes");
        System.out.println("TOTAL "+n+" PASS");
    }
}
