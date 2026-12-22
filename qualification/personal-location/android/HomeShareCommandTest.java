package app.smartcarconnect.releasebridge;
public final class HomeShareCommandTest {
  public static void main(String[] args){
    String id="00000000-0000-4000-a000-000000000001",other="00000000-0000-4000-a000-000000000002";
    HomeShareCommand personal=HomeShareCommand.parse("PERSONAL",id,id,id,"start",null);
    if(personal==null||!personal.matchesAudience(null,123))throw new AssertionError("personal rejected");
    HomeShareCommand guest=HomeShareCommand.parse("PERSONAL_GUEST",id,id,id,"start",id);
    GuestLocationAudience real=GuestLocationAudience.parse(200,"ready","Owner",id,id,id,id,100);
    GuestLocationAudience changed=GuestLocationAudience.parse(200,"ready","Other owner",other,id,id,id,100);
    if(guest==null||!guest.matchesAudience(real,200)||guest.matchesAudience(changed,200)||guest.matchesAudience(real,95_000))
       throw new AssertionError("guest disclosure must match and remain fresh");
    if(HomeShareCommand.parse("PERSONAL",id,id,id,"start",id)!=null||
       HomeShareCommand.parse("PERSONAL_GUEST",id,id,id,"start",null)!=null||
       HomeShareCommand.parse("COMPANY",id,id,id,"share",null)!=null||
       HomeShareCommand.parse("COMPANY",id,id,id,"stop",null)==null)throw new AssertionError("bad command accepted");
    System.out.println("HOME_SHARE_COMMAND_JVM_PASS");
  }
}
