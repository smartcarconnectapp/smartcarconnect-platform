package app.smartcarconnect.releasebridge;
final class EdgeCapturePolicyTest {
 static void check(boolean ok,String name){if(!ok)throw new AssertionError(name);}
 public static void main(String[] args){
  EdgeCapturePolicy p=new EdgeCapturePolicy();
  check(p.due(0),"initial");p.emitted(0);
  check(!p.due(14999)&&p.due(15000),"15 sec");
  check(p.observe(15000,true,true,0.1f,0.2f,12)==EdgeCapturePolicy.Motion.UNKNOWN,"debounce");
  check(p.observe(45000,true,true,0.1f,0.2f,12)==EdgeCapturePolicy.Motion.STATIONARY&&p.interval(45000)==60000,"stationary");
  check(p.interval(315000)==120000,"long stationary");
  check(p.observe(316000,true,true,9,0.5f,12)==EdgeCapturePolicy.Motion.MOVING&&p.interval(316000)==15000,"motion resumes");
  check(p.observe(317000,true,true,0.1f,0.2f,500)==EdgeCapturePolicy.Motion.UNKNOWN,"uncertain never stationary");
  check(EdgeCapturePolicy.leaseEnd(1000,500000)==91000&&EdgeCapturePolicy.leaseEnd(1000,500)==1500,"bounded lease");
  check(!EdgeCapturePolicy.mayCapture(90000,90000,true,false)&&!EdgeCapturePolicy.mayCapture(0,90000,true,true),"expiry or stop");
  check(!EdgeCapturePolicy.mayCapture(0,90000,false,false),"permission");
  check(EdgeCapturePolicy.uploadEligible(600000,100000)&&!EdgeCapturePolicy.uploadEligible(700000,100000),"old backlog local only");
  System.out.println("EDGE_CAPTURE_POLICY_PASS 11");
 }
}
