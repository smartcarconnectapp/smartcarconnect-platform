package app.smartcarconnect.releasebridge;
import java.net.URI;

/** Vehicle selection only. Never put the account or handset credential in a link. */
final class PersonalPhoneLink {
    static final String ROOT="https://smartcarconnect.vercel.app";
    static final String PATH="/gps/phone.html";
    final String vehicle,period,garage,action;
    private PersonalPhoneLink(String v,String p,String g,String a){vehicle=v;period=p;garage=g;action=a;}
    static String enrollmentAttempt(String input){
        if(input==null||input.length()>190)return null;
        String prefix=ROOT+PATH+"#connect=";
        if(!input.startsWith(prefix))return null;
        String attempt=input.substring(prefix.length());
        return PersonalLocationLease.uuid(attempt)?attempt:null;
    }
    static PersonalPhoneLink parse(String input){
        if(input==null||input.length()>260)return null;
        try{
            URI u=URI.create(input);
            if(!"https".equals(u.getScheme())||!"smartcarconnect.vercel.app".equals(u.getRawAuthority())||
               !PATH.equals(u.getRawPath())||u.getRawQuery()!=null||u.getRawFragment()==null)return null;
            String[] f=u.getRawFragment().split("&",-1);
            if((f.length!=3&&f.length!=4)||!f[0].startsWith("vehicleId=")||!f[1].startsWith("periodId=")||!f[2].startsWith("scopeId="))return null;
            String v=f[0].substring(10),p=f[1].substring(9),g=f[2].substring(8);
            if(!PersonalLocationLease.uuid(v)||!PersonalLocationLease.uuid(p)||!PersonalLocationLease.uuid(g))return null;
            String a=f.length==3?"choose":"action=start".equals(f[3])?"start":"action=stop".equals(f[3])?"stop":null;
            return a==null?null:new PersonalPhoneLink(v,p,g,a);
        }catch(IllegalArgumentException malformed){return null;}
    }
}
