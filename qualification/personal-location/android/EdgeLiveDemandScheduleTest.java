package app.smartcarconnect.releasebridge;
public final class EdgeLiveDemandScheduleTest {
  static void eq(long a,long b){if(a!=b)throw new AssertionError(a+" != "+b);}
  public static void main(String[] args){
    LocationDeliverySchedule s=new LocationDeliverySchedule(1000);
    s.edge(1000,15);eq(s.due(0),16000);eq(s.due(99),16000);
    s.edge(16000,60);eq(s.due(0),76000);
    s.edge(76000,1);eq(s.due(0),136000);
    s.retry(150000,3,true);eq(s.due(3),180000);eq(s.due(4),0);
    s.edge(180000,15);eq(s.due(5),195000);
    s.normal(195000,196000);eq(s.due(0),255000);
    eq(LocationDeliverySchedule.nextEdge(1000,-1),61000);
    System.out.println("EDGE_LIVE_DEMAND_SCHEDULE_PASS");
  }
}