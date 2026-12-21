package app.smartcarconnect.releasebridge;

enum LocationIngestDecision {
    ACCEPT, STOP_CREDENTIAL, RECHECK_PERMIT, RETRY_NEW_FIX, RETRY_SAME_PACKET, NEXT_ROUND;
    static LocationIngestDecision from(int code,boolean accepted){
        if(code==200&&accepted)return ACCEPT;
        if(code==401)return STOP_CREDENTIAL;
        // The server uses 403 for both an unauthorized share and a rejected sample timestamp.
        // Do not collect or send again until the exact share passes a fresh permit.
        if(code==403)return RECHECK_PERMIT;
        if(code==429)return RETRY_NEW_FIX;
        if(code==200||ShareConnectivityPolicy.temporary(code))return RETRY_SAME_PACKET;
        return NEXT_ROUND;
    }
    static long restoreDue(long now,long saved){
        return saved>now&&saved-now<=LocationDeliverySchedule.INTERVAL?saved:now;
    }
}