package app.smartcarconnect.b00qualification;
public final class PeriodicPlanTest {
 static int n;
 static void check(boolean b,String msg){if(!b)throw new AssertionError(msg);System.out.println("PASS "+msg);n++;}
 public static void main(String[] args){
  PeriodicPlan p=new PeriodicPlan(1000);
  check(p.due()==1000&&p.waitMs(1000)==0,"first slot");
  check(p.requestBudget(1000)==60000,"first request bound");
  check(p.requestBudget(60000)==1000,"late slot remaining budget");
  check(p.missedWindow(61000)&&p.requestBudget(61000)==0,"expired slot skipped");
  p.advance();check(p.due()==301000&&p.waitMs(120000)==181000,"absolute second slot");
  check(p.missedWindow(400000),"second slot skipped, no catch-up");
  p.advance();check(p.due()==601000&&p.waitMs(400000)==201000,"absolute third slot");
  check(p.requestBudget(601000)==60000,"third slot bound");
  p.advance();check(p.finished(),"three slots only");
  System.out.println("TOTAL "+n+" PASS");
 }
}
