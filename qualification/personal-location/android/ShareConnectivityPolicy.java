package app.smartcarconnect.releasebridge;
final class ShareConnectivityPolicy {
    static final long START_MS=120_000L, MAX_SHARE_MS=28_800_000L;
    static boolean mayStart(boolean cancelled,boolean allowed,long now,long bound){
        return !cancelled && allowed && now<bound;
    }
    static boolean temporary(int code){return code==408||code==429||code>=500;}
    static long end(long consent,long request,long remaining){return Math.min(consent+MAX_SHARE_MS,request+remaining);}
}