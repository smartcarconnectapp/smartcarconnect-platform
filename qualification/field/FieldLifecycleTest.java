package app.smartcarconnect.b00qualification;
import java.util.UUID;
public final class FieldLifecycleTest {
 private static void check(boolean result){if(!result)throw new AssertionError("field lifecycle");}
 public static void main(String[] args){
  PeriodicPlan plan=new PeriodicPlan(1000);
  for(int i=0;i<145;i++){check(plan.due()==1000L+i*300000L);check(!plan.missedWindow(plan.due()));plan.advance();}
  long delayed=plan.due()+3*300000L+70000L;plan.skipMissed(delayed);check(plan.due()>delayed);check(plan.waitMs(delayed)>0);
  final long[] t={1000000};
  EphemeralFixQueue q=new EphemeralFixQueue(UUID.randomUUID(),new EphemeralFixQueue.Clock(){public long utcMillis(){return t[0];}public long elapsedMillis(){return t[0];}},12L*3600000,true);
  t[0]+=5L*3600000;check(q.offer(true,false,t[0],t[0],0,0,10));check(q.size()==1);check(!q.offer(true,false,t[0],t[0],0,0,10));
  t[0]+=61000;check(q.next()==null);check(q.offer(true,false,t[0],t[0],0,0,10));q.stop();check(q.next()==null);check(!q.offer(true,false,t[0],t[0],0,0,10));
  System.out.println("FIELD MONOTONIC SCHEDULE BEYOND FOUR HOURS / NO CATCHUP / FRESHNESS / STOP PASS (synthetic only)");
 }
}
