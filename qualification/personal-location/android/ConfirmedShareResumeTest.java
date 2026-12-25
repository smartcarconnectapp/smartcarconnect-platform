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
        // The real service composes these gates before any GNSS subscription or send.
        // A missing marker represents graceful/ambiguous teardown (fail closed).
        String share="00000000-0000-4000-a000-000000000001";
        String other="00000000-0000-4000-a000-000000000002";
        String now="2026-12-25T00:00:00.000Z", ends="2026-12-25T00:01:00.000Z";
        if(!ConfirmedShareResume.usable(share,share,7,7,1000,61000)
            ||!ExplicitStopIntent.mayResume(null,share)
            ||PersonalLocationLease.remaining(200,"sharing",ends,now)!=60000)
            throw new AssertionError("same-boot abrupt process restart with positive current permit");
        if(ConfirmedShareResume.usable(share,null,7,7,1000,61000)
            ||ExplicitStopIntent.mayResume(share,share)
            ||ConfirmedShareResume.usable(share,other,7,7,1000,61000)
            ||ConfirmedShareResume.usable(share,share,8,7,1000,61000)
            ||ConfirmedShareResume.usable(share,share,7,7,61000,61000))
            throw new AssertionError("graceful teardown, explicit stop, new share, reboot or expiry");
        if(PersonalLocationLease.remaining(403,"denied",ends,now)!=0
            ||PersonalLocationLease.remaining(401,"denied",ends,now)!=0
            ||PersonalLocationLease.remaining(200,"stopped",ends,now)!=0
            ||PersonalLocationLease.remaining(200,"sharing",now,now)!=0
            ||EdgeCapturePolicy.mayCapture(1000,0,true,false)
            ||EdgeCapturePolicy.mayCapture(1000,61000,false,false)
            ||EdgeCapturePolicy.mayCapture(1000,61000,true,true))
            throw new AssertionError("no capture after revoked/expired permit, permission loss or stop");
        System.out.println("SCC_CONFIRMED_SHARE_RESUME_JVM_PASS");
    }
}