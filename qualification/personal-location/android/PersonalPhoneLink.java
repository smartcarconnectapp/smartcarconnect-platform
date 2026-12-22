package app.smartcarconnect.releasebridge;
import java.net.URI;
import java.util.HashMap;
import java.util.Map;

/** Vehicle selection only. Never put the account or handset credential in a link. */
final class PersonalPhoneLink {
    static final String ROOT="https://smartcarconnect.vercel.app";
    static final String PATH="/gps/phone.html";
    final String vehicle,period,garage,action;
    final PhoneLocationKind kind;
    final boolean watch;
    private PersonalPhoneLink(String v,String p,String g,String a,PhoneLocationKind k,boolean w){vehicle=v;period=p;garage=g;action=a;kind=k;watch=w;}
    static String enrollmentAttempt(String input){
        if(input==null||input.length()>190)return null;
        String prefix=ROOT+PATH+"#connect=";
        if(!input.startsWith(prefix))return null;
        String attempt=input.substring(prefix.length());
        return PersonalLocationLease.uuid(attempt)?attempt:null;
    }
    // Only an opaque request ID. It grants no authority and never enters parse().
    static String homeShareRequestId(String input){
        String prefix=ROOT+PATH+"#home=";
        if(input==null||input.length()!=prefix.length()+36||!input.startsWith(prefix))return null;
        String id=input.substring(prefix.length());
        return PersonalLocationLease.uuid(id)?id:null;
    }
    static PersonalPhoneLink parse(String input){
        if(input==null||input.length()>260)return null;
        try{
            URI u=URI.create(input);
            if(!"https".equals(u.getScheme())||!"smartcarconnect.vercel.app".equals(u.getRawAuthority())||
               !PATH.equals(u.getRawPath())||u.getRawQuery()!=null||u.getRawFragment()==null)return null;
            String fragment=u.getRawFragment(), marker="&watch=OWNER_WATCH_V1";
            boolean watch=fragment.endsWith(marker);
            if(watch)fragment=fragment.substring(0,fragment.length()-marker.length());
            String[] f=fragment.split("&",-1);
            if(f.length==5)return typed(f,watch);
            if((f.length!=3&&f.length!=4)||!f[0].startsWith("vehicleId=")||!f[1].startsWith("periodId=")||!f[2].startsWith("scopeId="))return null;
            String v=f[0].substring(10),p=f[1].substring(9),g=f[2].substring(8);
            if(!PersonalLocationLease.uuid(v)||!PersonalLocationLease.uuid(p)||!PersonalLocationLease.uuid(g))return null;
            String a=f.length==3?"choose":"action=start".equals(f[3])?"start":"action=stop".equals(f[3])?"stop":null;
            return a==null||(watch&&!"start".equals(a))?null:new PersonalPhoneLink(v,p,g,a,PhoneLocationKind.PERSONAL,watch);
        }catch(IllegalArgumentException malformed){return null;}
    }

    private static PersonalPhoneLink typed(String[] fields,boolean watch){
        Map<String,String> values=new HashMap<>();
        for(String field:fields){
            int separator=field.indexOf('=');
            if(separator<=0||field.indexOf('=',separator+1)>=0)return null;
            String key=field.substring(0,separator);
            if(!("vehicleId".equals(key)||"periodId".equals(key)||"scopeId".equals(key)||
                 "kind".equals(key)||"action".equals(key)))return null;
            if(values.putIfAbsent(key,field.substring(separator+1))!=null)return null;
        }
        String action=values.get("action"),vehicle=values.get("vehicleId"),period=values.get("periodId"),scope=values.get("scopeId");
        String typedKind=values.get("kind");
        PhoneLocationKind kind="COMPANY".equals(typedKind)?PhoneLocationKind.COMPANY:
            "PERSONAL_GUEST".equals(typedKind)?PhoneLocationKind.PERSONAL_GUEST:null;
        if(kind==null||(watch&&!"start".equals(action))||!("start".equals(action)||"stop".equals(action))||
            !PersonalLocationLease.uuid(vehicle)||!PersonalLocationLease.uuid(period)||!PersonalLocationLease.uuid(scope))return null;
        return new PersonalPhoneLink(vehicle,period,scope,action,kind,watch);
    }
}
