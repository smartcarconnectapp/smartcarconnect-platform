package app.smartcarconnect.releasebridge;
public final class LocationDeliveryScheduleTest {
    private static void equal(long expected,long actual){if(expected!=actual)throw new AssertionError(expected+" != "+actual);}
    public static void main(String[] args){
        LocationDeliverySchedule d=new LocationDeliverySchedule(0);
        equal(0,d.due(1));
        d.normal(0); equal(300_000,d.due(2)); // network switch before next round does not trigger a fix
        d.retry(306_000,2,true);
        equal(336_000,d.due(2)); // fall back if OS misses notification
        equal(0,d.due(3)); // validated network returns before the fallback
        d.normal(312_000); equal(612_000,d.due(4)); // no duplicate on repeated notifications
        d.retry(612_500,4,false); equal(642_500,d.due(5)); // server throttling stays backed off
        if(!LocationDeliverySchedule.packetFresh(119_999,0)||LocationDeliverySchedule.packetFresh(120_000,0)||
            LocationDeliverySchedule.packetFresh(49,50))throw new AssertionError("stale packet replay");
        System.out.println("SCC_LOCATION_DELIVERY_RECOVERY_JVM_PASS");
    }
}