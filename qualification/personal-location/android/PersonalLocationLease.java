package app.smartcarconnect.releasebridge;

import java.time.Instant;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;

/** Pure wire/time helpers. Never take a phone fix before a positive server permit. */
final class PersonalLocationLease {
    private static final DateTimeFormatter ISO_MS=new DateTimeFormatterBuilder().appendInstant(3).toFormatter();
    static boolean uuid(String v){return v!=null&&v.matches("[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}");}
    static String timestamp(long millis){return ISO_MS.format(Instant.ofEpochMilli(millis));}
    static long remaining(int status,String state,String ends,String now){
        if(status!=200||!"sharing".equals(state)||!canonical(ends)||!canonical(now))return 0;
        try {return Math.max(0,Math.min(28_800_000L,Math.subtractExact(Instant.parse(ends).toEpochMilli(),Instant.parse(now).toEpochMilli())));}
        catch(RuntimeException bad){return 0;}
    }
    // A stopped/expired response is terminal; malformed 200 stays unavailable, not permission.
    static boolean terminalPermit(int code,String state,String ends,String now){
        if(code!=200)return false;
        if("stopped".equals(state)||"expired".equals(state)||"revoked".equals(state)||"denied".equals(state))return true;
        if(!"sharing".equals(state)||!canonical(ends)||!canonical(now))return false;
        try{return !Instant.parse(ends).isAfter(Instant.parse(now));}catch(RuntimeException bad){return false;}
    }
    private static boolean canonical(String s){return s!=null&&s.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}Z");}
}
