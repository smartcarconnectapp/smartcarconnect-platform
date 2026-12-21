package app.smartcarconnect.releasebridge;
public final class ConfirmedShareResumeTest {
    public static void main(String[] args){
        if(!ConfirmedShareResume.usable("one","one",7,7,10L,100L) ||
             ConfirmedShareResume.usable("one",null,7,7,10L,100L) ||
             ConfirmedShareResume.usable("one","other",7,7,10L,100L) ||
             ConfirmedShareResume.usable("one","one",8,7,10L,100L) ||
             ConfirmedShareResume.usable("one","one",-1,-1,10L,100L) ||
             ConfirmedShareResume.usable("one","one",7,7,100L,100L) ||
             ConfirmedShareResume.usable("one","one",7,7,10L,11L+ShareConnectivityPolicy.MAX_SHARE_MS))
            throw new AssertionError("restart must not broaden confirmed consent");
        System.out.println("SCC_CONFIRMED_SHARE_RESUME_JVM_PASS");
    }
}