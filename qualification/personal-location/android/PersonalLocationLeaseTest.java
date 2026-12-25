package app.smartcarconnect.releasebridge;
public final class PersonalLocationLeaseTest {
    public static void main(String[] args){
        if(!"2026-12-19T13:00:00.000Z".equals(PersonalLocationLease.timestamp(1797685200000L)))
            throw new AssertionError("exact UTC millis");
        String start="2026-12-19T13:00:00.000Z",end="2026-12-19T13:05:00.000Z";
        if(PersonalLocationLease.remaining(200,"sharing",end,start)!=300_000L||
           PersonalLocationLease.remaining(403,"sharing",end,start)!=0||
           PersonalLocationLease.remaining(200,"stopped",end,start)!=0||
           PersonalLocationLease.remaining(200,"sharing",start,end)!=0||
           PersonalLocationLease.remaining(200,"sharing","2026-12-19T13:05:00+00:00",start)!=0||
           PersonalLocationLease.remaining(200,"sharing","2026-12-20T13:00:00.000Z",start)!=28_800_000L)
            throw new AssertionError("permit closed/default/deadline");
        if(!PersonalLocationLease.uuid("be123456-1234-4321-abcd-0000aad0b321")||PersonalLocationLease.uuid("sample?token=abc"))
            throw new AssertionError("canonical ids");
        if(!PersonalLocationLease.terminalPermit(200,"stopped",end,start)||
           !PersonalLocationLease.terminalPermit(200,"sharing",start,end)||
           !PersonalLocationLease.terminalPermit(200,"sharing",start,start)||
           PersonalLocationLease.terminalPermit(200,"sharing",end,start)||
           PersonalLocationLease.terminalPermit(200,"sharing","malformed",start)||
           PersonalLocationLease.terminalPermit(200,"unknown",end,start)||
           PersonalLocationLease.terminalPermit(503,"stopped",end,start))
            throw new AssertionError("terminal permit vs unavailable receipt");
        System.out.println("SCC_ANDROID_PERSONAL_LEASE_PASS");
    }
}
