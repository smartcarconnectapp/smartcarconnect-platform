package app.smartcarconnect.releasebridge;

/** A read-only, authenticated disclosure for this exact accepted personal-vehicle invitation. */
final class GuestLocationAudience {
    private static final long FRESH_MS=90_000L;
    final String ownerLabel,ownerId;
    private final String scopeKey;
    private final long checkedElapsed;
    private GuestLocationAudience(String label,String id,String selected,long checked){
        ownerLabel=label;ownerId=id;scopeKey=selected;checkedElapsed=checked;
    }
    static GuestLocationAudience parse(int code,String status,Object labelValue,Object ownerValue,
            String vehicle,String period,String invitation,long checked){
        if(code!=200||!"ready".equals(status)||!(labelValue instanceof String)||!(ownerValue instanceof String)||
           !PersonalLocationLease.uuid((String)ownerValue)||!PersonalLocationLease.uuid(vehicle)||
           !PersonalLocationLease.uuid(period)||!PersonalLocationLease.uuid(invitation)||checked<0)return null;
        String raw=(String)labelValue;
        if(raw.length()>120||raw.matches("(?s).*[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}].*")||raw.matches("(?s)[\\p{Z}\\s]*"))return null;
        return new GuestLocationAudience(raw.trim(),(String)ownerValue,PhoneLocationKind.PERSONAL_GUEST.scopeKey(vehicle,period,invitation),checked);
    }
    boolean availableFor(String vehicle,String period,String invitation,long now){
        return fresh(checkedElapsed,now)&&scopeKey.equals(PhoneLocationKind.PERSONAL_GUEST.scopeKey(vehicle,period,invitation));
    }
    long checkedElapsed(){return checkedElapsed;}
    static boolean fresh(long checked,long now){return checked>=0&&now>=checked&&now-checked<=FRESH_MS;}
}
