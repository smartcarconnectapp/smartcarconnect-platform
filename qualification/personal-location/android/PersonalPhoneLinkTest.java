package app.smartcarconnect.releasebridge;
public final class PersonalPhoneLinkTest {
 public static void main(String[] args){
  String id="00000000-0000-4000-8000-000000000001";
  String frag="#vehicleId="+id+"&periodId="+id+"&scopeId="+id;
  String path=PersonalPhoneLink.ROOT+PersonalPhoneLink.PATH;
  if(PersonalPhoneLink.parse(path+frag)==null)throw new AssertionError("exact link rejected");
  if(!"start".equals(PersonalPhoneLink.parse(path+frag+"&action=start").action)||
     !"stop".equals(PersonalPhoneLink.parse(path+frag+"&action=stop").action)||
     PersonalPhoneLink.parse(path+frag+"&action=toggle")!=null||
     PersonalPhoneLink.parse(path+frag+"&action=start&action=stop")!=null)throw new AssertionError("exact action");
  PersonalPhoneLink watched=PersonalPhoneLink.parse(path+frag+"&action=start&watch=OWNER_WATCH_V1");
  PersonalPhoneLink company=PersonalPhoneLink.parse(path+frag+"&kind=COMPANY&action=start&watch=OWNER_WATCH_V1");
  if(watched==null||!watched.watch||company==null||!company.watch||company.kind!=PhoneLocationKind.COMPANY||
     PersonalPhoneLink.parse(path+frag+"&action=stop&watch=OWNER_WATCH_V1")!=null||
     PersonalPhoneLink.parse(path+frag+"&action=start&watch=anything")!=null||
     PersonalPhoneLink.parse(path+frag+"&action=start&watch=OWNER_WATCH_V1&watch=OWNER_WATCH_V1")!=null)
   throw new AssertionError("watch consent start only");
  for(String bad:new String[]{path+"?x=1"+frag,path+frag+"&credential=x",path+frag+"&scopeId="+id,path+frag.replace("periodId","scopeId"),
      path.replace("https:","http:")+frag,path.replace(".vercel.app",".vercel.app.example.org")+frag,path.replace("/gps/","/gps/x/")+frag,
      path.replace(".vercel.app",".vercel.app:443")+frag,path.replace("smartcarconnect.vercel.app","user@smartcarconnect.vercel.app")+frag,path+frag.replace("000001","%3000001")})
   if(PersonalPhoneLink.parse(bad)!=null)throw new AssertionError("untrusted link accepted");
  if(!id.equals(PersonalPhoneLink.enrollmentAttempt(path+"#connect="+id))||PersonalPhoneLink.enrollmentAttempt(path+"#connect="+id+"&token=bad")!=null)
   throw new AssertionError("enrollment link scope");
  System.out.println("SCC_PERSONAL_PHONE_LINK_JVM_PASS");
 }
}
