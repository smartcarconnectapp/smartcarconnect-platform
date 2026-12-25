package app.smartcarconnect.releasebridge;
public final class NotificationStopScopeTest {
    public static void main(String[] args){
        String a="00000000-0000-4000-a000-000000000001", b="00000000-0000-4000-a000-000000000002";
        if(!NotificationStopScope.matches(a,a,a)||!NotificationStopScope.matches(a,null,a)
            ||!NotificationStopScope.matches(b,b,a)||NotificationStopScope.matches(a,b,a)
            ||NotificationStopScope.matches(a,null,b)||NotificationStopScope.matches(a,null,null)
            ||NotificationStopScope.matches(null,a,a)||NotificationStopScope.matches("bad",null,"bad"))
            throw new AssertionError("notification stop must be scoped to the current share or journal");
        if(ExplicitStopIntent.mayResume(a,a)||!ExplicitStopIntent.mayResume(a,b))
            throw new AssertionError("exact stop blocks its own sticky recovery");
        System.out.println("SCC_NOTIFICATION_STOP_SCOPE_PASS");
    }
}