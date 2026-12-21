package app.smartcarconnect.releasebridge;
public final class LocationDeliveryScheduleTest {
    private static void equal(long expected,long actual){if(expected!=actual)throw new AssertionError(expected+" != "+actual);}
    public static void main(String[] args){
        LocationDeliverySchedule d=new LocationDeliverySchedule(0);
        equal(0,d.due(1));
        d.normal(0); equal(60_000,d.due(2)); // network switch before next round does not trigger a fix
        d.retry(66_000,2,true);
        equal(96_000,d.due(2)); // fall back if OS misses notification
        equal(0,d.due(3)); // validated network returns before the fallback
        d.normal(72_000); equal(132_000,d.due(4)); // no duplicate on repeated notifications
        d.retry(132_500,4,false); equal(162_500,d.due(5)); // server throttling stays backed off
        if(!LocationDeliverySchedule.packetFresh(119_999,0)||LocationDeliverySchedule.packetFresh(120_000,0)||
            LocationDeliverySchedule.packetFresh(49,50))throw new AssertionError("stale packet replay");
        equal(27_000,LocationDeliverySchedule.firstFixBudget(0,120_000));
        equal(2_000,LocationDeliverySchedule.firstFixBudget(0,2_000));
        equal(18_000,LocationDeliverySchedule.extraFixBudget(100_000,127_500,200_000,true));
        equal(1_000,LocationDeliverySchedule.extraFixBudget(100_000,127_500,131_500,true));
        equal(0,LocationDeliverySchedule.extraFixBudget(100_000,127_500,130_500,true));
        equal(0,LocationDeliverySchedule.extraFixBudget(100_000,127_500,200_000,false));
        equal(0,LocationDeliverySchedule.extraFixBudget(100_000,160_000,200_000,true));
        equal(160_000,LocationDeliverySchedule.nextNormal(100_000,100_500));
        equal(190_000,LocationDeliverySchedule.nextNormal(100_000,143_000));
        d.normal(100_000,143_000); equal(190_000,d.due(6));
        d.normal(190_000,190_500); equal(250_000,d.due(7));
        System.out.println("SCC_LOCATION_DELIVERY_RECOVERY_JVM_PASS");
    }
}