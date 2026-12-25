package app.smartcarconnect.releasebridge;
public final class EdgeObservedFixTimeTest {
 static void eq(long a,long b){if(a!=b)throw new AssertionError(a+" != "+b);}
 public static void main(String[] args){
  long trusted=1798106590000L;EdgeObservedFixTime c=new EdgeObservedFixTime(trusted,100000L);
  eq(c.observed(100100,100200),trusted+100);
  eq(c.observed(115100,115150),trusted+15100);
  // Unrelated provider wall clock ahead or behind cannot invalidate elapsed measurement.
  eq(c.observed(130100,130200),trusted+30100);
  eq(c.observed(99999,100000),-1);
  eq(c.observed(130100,145101),-1);
  eq(c.observed(130101,130100),-1);
  eq(c.now(99999),-1);
  if(!EdgeCapturePolicy.uploadEligible(c.now(130200),c.observed(130100,130200)))throw new AssertionError();
  if(c.observed(130100,130200)-c.observed(115100,115150)!=15000)throw new AssertionError();
  System.out.println("EDGE_OBSERVED_FIX_TIME_PASS");
 }
}