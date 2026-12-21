package app.smartcarconnect.releasebridge;
public final class RouteWatchMotionTest {
 private static void eq(RouteWatchMotion.Decision expected,boolean mock,boolean speedFlag,boolean accFlag,float speed,float acc){
  var result=RouteWatchMotion.assess(mock,speedFlag,accFlag,speed,acc);
  if(result!=expected||RouteWatchMotion.maySend(true,result)!=(expected==RouteWatchMotion.Decision.MOVING)
      ||!RouteWatchMotion.maySend(false,result))throw new AssertionError("motion decision or scope");
 }
 public static void main(String[] args){
  var stopped=RouteWatchMotion.Decision.STATIONARY;
  var moving=RouteWatchMotion.Decision.MOVING;
  var unknown=RouteWatchMotion.Decision.UNKNOWN;
  eq(stopped,false,true,true,0f,.4f);
  eq(stopped,false,true,true,.3f,.5f);
  eq(moving,false,true,true,5f,.5f);
  eq(moving,false,true,true,13f,1f);
  eq(unknown,false,true,true,3f,.25f);
  eq(unknown,false,true,true,5f,1f);
  eq(unknown,false,true,true,10f,3f);
  eq(unknown,false,false,true,20f,.25f);
  eq(unknown,false,true,false,20f,.25f);
  eq(unknown,true,true,true,15f,.3f);
  eq(unknown,false,true,true,Float.NaN,.25f);
  eq(unknown,false,true,true,15f,Float.POSITIVE_INFINITY);
  eq(unknown,false,true,true,-1f,.2f);
  eq(unknown,false,true,true,80f,.2f);
  eq(unknown,false,true,true,10f,0f);
  System.out.println("SCC_ROUTE_WATCH_MOTION_JVM_PASS");
 }
}
