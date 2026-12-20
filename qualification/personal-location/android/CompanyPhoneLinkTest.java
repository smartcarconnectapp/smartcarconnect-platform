package app.smartcarconnect.releasebridge;

public final class CompanyPhoneLinkTest {
    private static final String VEHICLE="00000000-0000-4000-8000-000000000001";
    private static final String PERIOD="00000000-0000-4000-8000-000000000002";
    private static final String ORG="00000000-0000-4000-8000-000000000003";
    private static void require(boolean ok){if(!ok)throw new AssertionError("Company phone contract");}
    public static void main(String[] args){
        String url=PersonalPhoneLink.ROOT+PersonalPhoneLink.PATH;
        String v="vehicleId="+VEHICLE,p="periodId="+PERIOD,o="scopeId="+ORG;
        String company=v+"&"+p+"&"+o+"&kind=COMPANY&action=start";
        PersonalPhoneLink start=PersonalPhoneLink.parse(url+"#"+company);
        require(start!=null&&start.kind==PhoneLocationKind.COMPANY&&"start".equals(start.action)&&
            start.vehicle.equals(VEHICLE)&&start.period.equals(PERIOD)&&start.garage.equals(ORG));
        PersonalPhoneLink stop=PersonalPhoneLink.parse(url+"#action=stop&kind=COMPANY&"+o+"&"+p+"&"+v);
        require(stop!=null&&stop.kind==PhoneLocationKind.COMPANY&&"stop".equals(stop.action));
        for(String malformed:new String[]{
            company.replace("kind=COMPANY&",""),company.replace("&action=start",""),company.replace("action=start","action=choose"),
            company.replace("kind=COMPANY","kind=PERSONAL"),company.replace("kind=COMPANY","kind=company"),
            company.replace("kind=COMPANY","kind=%43OMPANY"),company.replace("vehicleId=","vehicle="),
            company.replace("periodId=","period="),company.replace("scopeId=","assignmentId="),
            company.replace(o,"scopeId="),company.replace(o,"scopeId="+ORG.replace("000003","%3000003")),
            company+"&assignmentId="+ORG,company+"&action=stop",company+"&token=secret",company+"&scopeId="+ORG,
            company.replace(o,"kind=COMPANY"),company.replace(o,"scopeId=="+ORG),company+"&"
        }){
            PersonalPhoneLink result=PersonalPhoneLink.parse(url+"#"+malformed);
            // Absence of kind is the original untyped personal link, not a company action.
            if(malformed.equals(company.replace("kind=COMPANY&","")))
                require(result!=null&&result.kind==PhoneLocationKind.PERSONAL&&"start".equals(result.action));
            else require(result==null);
        }
        require(PersonalPhoneLink.parse(url+"?x=1#"+company)==null);
        require(PersonalPhoneLink.parse(url.replace(".vercel.app",".vercel.app.example.org")+"#"+company)==null);
        require(PersonalPhoneLink.parse(url.replace(".vercel.app",".vercel.app:443")+"#"+company)==null);
        require(PersonalPhoneLink.enrollmentAttempt(url+"#"+company)==null);
        require(PhoneLocationKind.fromJournal(false,null)==PhoneLocationKind.PERSONAL);
        require(PhoneLocationKind.fromJournal(true,"PERSONAL")==PhoneLocationKind.PERSONAL);
        require(PhoneLocationKind.fromJournal(true,"COMPANY")==PhoneLocationKind.COMPANY);
        for(Object invalid:new Object[]{null,"","company","../","ADMIN",42})try{
            PhoneLocationKind.fromJournal(true,invalid);throw new AssertionError("Unexpected routing fallback");
        }catch(IllegalArgumentException expected){}
        require(PhoneLocationKind.PERSONAL.endpoint.equals("/api/vehicles/personal-phone-location"));
        require(PhoneLocationKind.COMPANY.endpoint.equals("/api/vehicles/company-phone-location"));
        require(!PhoneLocationKind.PERSONAL.scopeKey(VEHICLE,PERIOD,ORG).equals(PhoneLocationKind.COMPANY.scopeKey(VEHICLE,PERIOD,ORG)));
        require(!PhoneLocationKind.COMPANY.scopeKey(VEHICLE,PERIOD,ORG).equals(PhoneLocationKind.COMPANY.scopeKey(VEHICLE,ORG,ORG)));
        String share="00000000-0000-4000-8000-000000000004";
        PhoneLocationKind c=PhoneLocationKind.COMPANY,pKind=PhoneLocationKind.PERSONAL;
        require(PhoneLocationKind.matchesStopJournal(c,true,"COMPANY",share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(PhoneLocationKind.matchesStopJournal(pKind,false,null,share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,false,null,share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(pKind,true,"COMPANY",share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,true,"bad",share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,true,"COMPANY","missing",VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,true,"COMPANY",share,VEHICLE,PERIOD,ORG,PERIOD,PERIOD,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,true,"COMPANY",share,VEHICLE,PERIOD,ORG,VEHICLE,VEHICLE,ORG));
        require(!PhoneLocationKind.matchesStopJournal(c,true,"COMPANY",share,VEHICLE,PERIOD,ORG,VEHICLE,PERIOD,VEHICLE));
        require(PhoneLocationKind.confirmedStop(200,"ready","stopped"));
        require(!PhoneLocationKind.confirmedStop(403,"denied",""));
        require(!PhoneLocationKind.confirmedStop(200,"ready","sharing"));
        require(!PhoneLocationKind.confirmedStop(200,"denied","stopped"));
        require(!PhoneLocationKind.confirmedStop(503,"",""));
        System.out.println("SCC_COMPANY_PHONE_LINK_AND_EXPLICIT_STOP_RECOVERY_JVM_PASS");
    }
}
