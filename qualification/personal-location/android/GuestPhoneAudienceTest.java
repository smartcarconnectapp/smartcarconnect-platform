package app.smartcarconnect.releasebridge;

public final class GuestPhoneAudienceTest {
    private static final String VEHICLE="00000000-0000-4000-8000-000000000001";
    private static final String PERIOD="00000000-0000-4000-8000-000000000002";
    private static final String INVITE="00000000-0000-4000-8000-000000000003";
    private static final String OWNER="00000000-0000-4000-8000-000000000004";
    private static final String SHARE="00000000-0000-4000-8000-000000000005";
    private static void yes(boolean condition){if(!condition)throw new AssertionError("Guest phone consent/audience contract");}
    private static GuestLocationAudience audience(int code,String status,Object label,Object owner){
        return GuestLocationAudience.parse(code,status,label,owner,VEHICLE,PERIOD,INVITE,1_000L);
    }
    public static void main(String[] args){
        String root=PersonalPhoneLink.ROOT+PersonalPhoneLink.PATH;
        String selection="vehicleId="+VEHICLE+"&periodId="+PERIOD+"&scopeId="+INVITE;
        String fragment=selection+"&kind=PERSONAL_GUEST&action=start";
        PersonalPhoneLink start=PersonalPhoneLink.parse(root+"#"+fragment);
        yes(start!=null&&start.kind==PhoneLocationKind.PERSONAL_GUEST&&"start".equals(start.action)&&
            VEHICLE.equals(start.vehicle)&&PERIOD.equals(start.period)&&INVITE.equals(start.garage));
        PersonalPhoneLink stop=PersonalPhoneLink.parse(root+"#action=stop&kind=PERSONAL_GUEST&"+selection);
        yes(stop!=null&&stop.kind==PhoneLocationKind.PERSONAL_GUEST&&"stop".equals(stop.action));
        for(String bad:new String[]{fragment+"&audienceOwnerId="+OWNER,fragment+"&ownerLabel=Name",fragment+"&assignmentId="+OWNER,
            fragment+"&token=x",fragment+"&kind=PERSONAL_GUEST",fragment+"&action=stop",fragment.replace("scopeId=","ownerId="),
            fragment.replace("scopeId="+INVITE,"scopeId=bad"),fragment.replace("action=start","action=choose"),
            fragment.replace("PERSONAL_GUEST","personal_guest"),fragment.replace("PERSONAL_GUEST","PERSONAL%5FGUEST")})
            yes(PersonalPhoneLink.parse(root+"#"+bad)==null);
        yes(PersonalPhoneLink.parse(root+"?recipient=guessed#"+fragment)==null);
        yes(PersonalPhoneLink.enrollmentAttempt(root+"#"+fragment)==null);
        yes(PersonalPhoneLink.parse(root+"#"+selection+"&action=start").kind==PhoneLocationKind.PERSONAL);
        yes(PersonalPhoneLink.parse(root+"#"+selection+"&kind=COMPANY&action=start").kind==PhoneLocationKind.COMPANY);

        GuestLocationAudience consent=audience(200,"ready","เจ้าของรถ",OWNER);
        yes(consent!=null&&"เจ้าของรถ".equals(consent.ownerLabel)&&OWNER.equals(consent.ownerId));
        yes(consent.availableFor(VEHICLE,PERIOD,INVITE,1_000L));
        yes(consent.availableFor(VEHICLE,PERIOD,INVITE,91_000L));
        yes(!consent.availableFor(VEHICLE,PERIOD,INVITE,91_001L));
        yes(!consent.availableFor(VEHICLE,PERIOD,INVITE,999L));
        yes(!consent.availableFor(VEHICLE,PERIOD,OWNER,2_000L));
        yes(!consent.availableFor(VEHICLE,OWNER,INVITE,2_000L));
        yes(!consent.availableFor(OWNER,PERIOD,INVITE,2_000L));
        for(Object label:new Object[]{null,"","  ","　","\nเจ้าของรถ","ชื่อ\u202Eปลอม","x".repeat(121),7})yes(audience(200,"ready",label,OWNER)==null);
        for(Object owner:new Object[]{null,"",4,"wrong","00000000-0000-4000-8000-00000000000A"})
            yes(audience(200,"ready","ชื่อ",owner)==null);
        yes(audience(403,"ready","ชื่อ",OWNER)==null);
        yes(audience(200,"denied","ชื่อ",OWNER)==null);
        yes(audience(200,"stopped","ชื่อ",OWNER)==null);
        yes(GuestLocationAudience.parse(200,"ready","ชื่อ",OWNER,VEHICLE,PERIOD,"",-1)==null);

        PhoneLocationKind kind=PhoneLocationKind.PERSONAL_GUEST;
        yes(PhoneLocationKind.fromJournal(true,"PERSONAL_GUEST")==kind);
        yes(kind.endpoint.equals("/api/vehicles/personal-guest-phone-location"));
        yes(PhoneLocationKind.matchesStopJournal(kind,true,"PERSONAL_GUEST",SHARE,VEHICLE,PERIOD,INVITE,VEHICLE,PERIOD,INVITE));
        yes(!PhoneLocationKind.matchesStopJournal(kind,true,"COMPANY",SHARE,VEHICLE,PERIOD,INVITE,VEHICLE,PERIOD,INVITE));
        yes(!PhoneLocationKind.matchesStopJournal(kind,false,null,SHARE,VEHICLE,PERIOD,INVITE,VEHICLE,PERIOD,INVITE));
        yes(!PhoneLocationKind.matchesStopJournal(kind,true,"PERSONAL_GUEST",SHARE,VEHICLE,PERIOD,INVITE,VEHICLE,PERIOD,OWNER));
        System.out.println("SCC_GUEST_PHONE_URI_AUDIENCE_AND_STOP_SCOPE_JVM_PASS");
    }
}
