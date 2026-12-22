package app.smartcarconnect.releasebridge;

/** Only accepts the authenticated server response. An App Link carries no command contents. */
final class HomeShareCommand {
    final PhoneLocationKind kind;
    final String vehicle,period,scope,action,audienceOwnerId;
    private HomeShareCommand(PhoneLocationKind k,String v,String p,String s,String a,String owner){
        kind=k;vehicle=v;period=p;scope=s;action=a;audienceOwnerId=owner;
    }
    static HomeShareCommand parse(Object kind,Object vehicle,Object period,Object scope,Object action,Object owner){
        if(!(kind instanceof String)||!(vehicle instanceof String)||!(period instanceof String)||!(scope instanceof String)||
           !PersonalLocationLease.uuid((String)vehicle)||!PersonalLocationLease.uuid((String)period)||
           !PersonalLocationLease.uuid((String)scope)||!("start".equals(action)||"stop".equals(action)))return null;
        PhoneLocationKind k;
        try{k=PhoneLocationKind.valueOf((String)kind);}catch(IllegalArgumentException invalid){return null;}
        if(k==PhoneLocationKind.PERSONAL_GUEST?(!(owner instanceof String)||!PersonalLocationLease.uuid((String)owner)):owner!=null)return null;
        return new HomeShareCommand(k,(String)vehicle,(String)period,(String)scope,(String)action,(String)owner);
    }
    boolean matchesAudience(GuestLocationAudience guest,long now){
        return kind==PhoneLocationKind.PERSONAL_GUEST?
            guest!=null&&audienceOwnerId.equals(guest.ownerId)&&guest.availableFor(vehicle,period,scope,now):guest==null;
    }
}
