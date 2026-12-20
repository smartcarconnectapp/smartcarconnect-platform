package app.smartcarconnect.releasebridge;

/** Brief, process-local evidence for the exact selected car and period. No coordinates or credentials. */
final class PersonalStopReceipt {
    private static final long TTL_MS=120_000L;
    private final String scopeKey;
    private final long received;
    private PersonalStopReceipt(String scopeKey,long received){this.scopeKey=scopeKey;this.received=received;}
    static PersonalStopReceipt accept(String scopeKey,int code,String status,String state,long now){
        if(scopeKey==null||scopeKey.isEmpty()||now<0||!PhoneLocationKind.confirmedStop(code,status,state))return null;
        return new PersonalStopReceipt(scopeKey,now);
    }
    boolean matches(String selected,long now){
        return scopeKey.equals(selected)&&now>=received&&now-received<TTL_MS;
    }
}
