package app.smartcarconnect.releasebridge;

/** Only integer health counters. No location, IDs, times, credentials or free text. */
final class EdgeDiagnosticSnapshot {
    static int increment(int n){return Math.min(999999,n+1);}
    static int age(long last,long now){return last<0||last>now?3601:(int)Math.min(3600,(now-last)/1000);}
    static String capture(boolean provider,boolean registered,boolean lease,int callbacks,int valid,int stored,int age){
        return "1,"+bit(provider)+","+bit(registered)+","+bit(lease)+","+clamp(callbacks,999999)+","+clamp(valid,999999)+","+clamp(stored,999999)+","+clamp(age,3601);
    }
    static String report(String capture,int pending,int http,boolean abandoned){
        return "v1,"+(capture==null?"0,0,0,0,0,0,0,3601":capture)+","+clamp(pending,16)+","+(http>=100&&http<=599?http:0)+","+bit(abandoned);
    }
    private static int clamp(int v,int cap){return Math.max(0,Math.min(v,cap));}
    private static int bit(boolean b){return b?1:0;}
    private EdgeDiagnosticSnapshot(){}
}