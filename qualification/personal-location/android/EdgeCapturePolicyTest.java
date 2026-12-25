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
  var N=EdgeCapturePolicy.Subscription.NONE;
  var R=EdgeCapturePolicy.Subscription.REGISTER;
  var C=EdgeCapturePolicy.Subscription.RECYCLE;
  var X=EdgeCapturePolicy.Subscription.REMOVE;
  check(EdgeCapturePolicy.subscription(0,true,true,false,-1)==R,"first registration");
  check(EdgeCapturePolicy.subscription(89999,true,true,true,0)==N,"first fix gets full window");
  check(EdgeCapturePolicy.subscription(90000,true,true,true,0)==C,"silent callback recycle");
  check(EdgeCapturePolicy.subscription(105000,true,true,true,90000)==N,"recycle rate limited");
  check(EdgeCapturePolicy.subscription(300000,true,true,true,299000)==N,"stationary callbacks healthy");
  check(EdgeCapturePolicy.subscription(90000,true,false,true,0)==X,"provider loss removes");
  check(EdgeCapturePolicy.subscription(105000,true,false,false,-1)==N,"stay inactive when disabled");
  check(EdgeCapturePolicy.subscription(120000,true,true,false,-1)==R,"provider restored same share");
  check(EdgeCapturePolicy.subscription(120000,false,true,false,-1)==N,"no resume after stop or expiry");
  check(EdgeCapturePolicy.subscription(120000,false,true,true,0)==X,"remove on stop or permission loss");
  System.out.println("EDGE_CAPTURE_POLICY_PASS 21");
 }
}
