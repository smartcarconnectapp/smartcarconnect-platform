package app.smartcarconnect.releasebridge;
public final class LocationIngestDecisionTest {
    public static void main(String[] args){
        if(LocationIngestDecision.from(403,false)!=LocationIngestDecision.RECHECK_PERMIT||
            LocationIngestDecision.from(401,false)!=LocationIngestDecision.STOP_CREDENTIAL||
            LocationIngestDecision.from(429,false)!=LocationIngestDecision.RETRY_NEW_FIX||
            LocationIngestDecision.from(502,false)!=LocationIngestDecision.RETRY_SAME_PACKET||
            LocationIngestDecision.from(200,false)!=LocationIngestDecision.RETRY_SAME_PACKET||
            LocationIngestDecision.from(200,true)!=LocationIngestDecision.ACCEPT||
            LocationIngestDecision.from(409,false)!=LocationIngestDecision.NEXT_ROUND)
            throw new AssertionError("distinguish point acknowledgement from consent authority");
        if(LocationIngestDecision.restoreDue(100,200)!=200||LocationIngestDecision.restoreDue(200,100)!=200||
            LocationIngestDecision.restoreDue(100,300_101)!=100)
            throw new AssertionError("preserve only a valid pending five-minute schedule");
        System.out.println("SCC_LOCATION_INGEST_DECISION_JVM_PASS");
    }
}