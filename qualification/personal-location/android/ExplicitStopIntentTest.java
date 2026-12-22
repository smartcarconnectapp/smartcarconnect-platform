package app.smartcarconnect.releasebridge;
public final class ExplicitStopIntentTest {
    public static void main(String[] args){
        String old="00000000-0000-4000-a000-000000000001", next="00000000-0000-4000-a000-000000000002";
        if(!ExplicitStopIntent.matches(old,old))throw new AssertionError("exact stop not recovered");
        if(ExplicitStopIntent.matches(old,next)||ExplicitStopIntent.matches(null,old)||
           ExplicitStopIntent.matches("bad","bad")||ExplicitStopIntent.matches(old,null))
            throw new AssertionError("stop crossed share boundary");
        if(ExplicitStopIntent.mayResume(old,old)||!ExplicitStopIntent.mayResume(old,next)||
           !ExplicitStopIntent.mayResume(null,old))throw new AssertionError("explicit stop resumed or blocked new consent");
        if(!PhoneLocationKind.confirmedStop(200,"ready","stopped")||PhoneLocationKind.confirmedStop(403,"denied","stopped")||
           PhoneLocationKind.confirmedStop(200,"ready","active"))throw new AssertionError("false acknowledgement");
        System.out.println("EXPLICIT_STOP_INTENT_JVM_PASS");
    }
}
