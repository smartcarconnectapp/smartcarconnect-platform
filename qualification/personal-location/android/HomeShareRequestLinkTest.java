package app.smartcarconnect.releasebridge;
public final class HomeShareRequestLinkTest {
  public static void main(String[] args) {
    String id="00000000-0000-4000-a000-000000000001";
    String link=PersonalPhoneLink.ROOT+PersonalPhoneLink.PATH+"#home="+id;
    if(!id.equals(PersonalPhoneLink.homeShareRequestId(link)))throw new AssertionError("valid request rejected");
    if(PersonalPhoneLink.parse(link)!=null)throw new AssertionError("home request passed legacy parser");
    if(PersonalPhoneLink.enrollmentAttempt(link)!=null)throw new AssertionError("home request passed enrollment parser");
    for(String wrong:new String[]{link+"\n",link+"&action=start",link.replace("https:","http:"),link.replace(".vercel.app",".vercel.app.example"),link.replace("#home","?v=1#home"),link.replace("a000","A000")}){
      if(PersonalPhoneLink.homeShareRequestId(wrong)!=null)throw new AssertionError("invalid home request accepted");
    }
    System.out.println("HOME_SHARE_NATIVE_LINK_PASS");
  }
}
