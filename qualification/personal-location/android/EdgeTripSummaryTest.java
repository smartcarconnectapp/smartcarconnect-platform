package app.smartcarconnect.releasebridge;
import java.util.Arrays;
final class EdgeTripSummaryTest {
 static void check(boolean ok){if(!ok)throw new AssertionError("trip summary");}
 public static void main(String[] args){
  EdgeTripSummary.Fix a=new EdgeTripSummary.Fix(0,15,100,5),
   b=new EdgeTripSummary.Fix(60_000,15.002,100,5),
   c=new EdgeTripSummary.Fix(120_000,15.002,100,5),
   d=new EdgeTripSummary.Fix(180_000,15.003,100,500),
   e=new EdgeTripSummary.Fix(420_000,15.004,100,5);
  EdgeTripSummary.Result r=EdgeTripSummary.analyze(Arrays.asList(a,b,c,d,e));
  check(r.movingMs==60_000);check(r.nearMs==60_000);check(r.unknownMs==300_000);
  check(r.coveredMs==420_000);check(r.measuredMeters>200&&r.measuredMeters<240);check(r.usableLegs==2);
  EdgeTripSummary.Result invalid=EdgeTripSummary.analyze(Arrays.asList(a,new EdgeTripSummary.Fix(15_000,-80,170,5)));
  check(invalid.unknownMs==15_000&&invalid.measuredMeters==0);
  System.out.println("EDGE_TRIP_SUMMARY_PASS 7");
 }
}
