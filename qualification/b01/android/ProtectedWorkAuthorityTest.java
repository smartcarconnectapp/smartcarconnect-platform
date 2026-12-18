package app.smartcarconnect.b00syntheticpair;

import java.util.UUID;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.PeriodicPlan;

public final class ProtectedWorkAuthorityTest {
    static void check(boolean x,String reason){if(!x)throw new AssertionError(reason);}
    static final class Clock implements EphemeralFixQueue.Clock{
        long wall=1_800_000_000_000L,mono=2000;
        public long utcMillis(){return wall;}
        public long elapsedMillis(){return mono;}
        void step(long ms){wall+=ms;mono+=ms;}
    }
    public static void main(String[] args){
        ProtectedWorkAuthority lease=new ProtectedWorkAuthority(1000,1200,1_800_000_000_000L,1_800_000_020_000L,10);
        check(lease.remaining(1200)==19800,"not conservative about RTT");
        check(lease.canRetry(11000,2000)&&!lease.canRetry(12000,2000)&&!lease.canRetry(22000,21000),"work/receipt bound");
        try{new ProtectedWorkAuthority(1000,1100,25,25,60);throw new AssertionError("expired");}
        catch(IllegalArgumentException expected){}
        PeriodicPlan plan=new PeriodicPlan(1000);
        for(int slot=0;slot<52;slot++){check(plan.due()==1000+300000L*slot,"fixed cadence");plan.advance();}
        Clock clock=new Clock();EphemeralFixQueue queue=new EphemeralFixQueue(UUID.randomUUID(),clock,25000,true);
        clock.step(10);check(!queue.offer(true,true,clock.wall,clock.mono,0.5,0.7,12.25),"mock location admitted");
        check(queue.offer(true,false,clock.wall,clock.mono,0.5,0.7,12.25),"valid synthetic fix");
        EphemeralFixQueue.Event original=queue.next();clock.step(500);
        check(queue.next().id.equals(original.id)&&queue.next().body.equals(original.body),"retry mutated the event");
        check(!queue.acknowledge(UUID.randomUUID(),"accepted")&&queue.acknowledge(original.id,"duplicate"),"wrong receipt accepted");
        clock.step(10);check(queue.offer(true,false,clock.wall,clock.mono,0.5,0.7,12.25),"next fix");
        queue.stop();check(queue.next()==null&&!queue.offer(true,false,clock.wall,clock.mono,0.5,0.7,12.25),"Stop retained location");
        System.out.println("PASS Android JVM: 300s cadence, monotonic server deadline, immutable retry, stale/mock guard, Stop clears memory");
    }
}
