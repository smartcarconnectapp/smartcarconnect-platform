package app.smartcarconnect.releasebridge;
final class OfflineShareTest {
 static void ok(boolean b){if(!b)throw new AssertionError();}
 public static void main(String[] args){
  long start=1000,deadline=OfflineShare.until(start,36_000_000L,true);
  ok(deadline==start+28_800_000L);
  ok(OfflineShare.until(start,300_000L,false)==start+90_000L);
  ok(OfflineShare.until(start,60_000,true)==61_000L);
  ok(EdgeCapturePolicy.mayCapture(1_201_000,deadline,true,false));
  ok(!EdgeCapturePolicy.mayCapture(deadline,deadline,true,false));
  ok(!EdgeCapturePolicy.mayCapture(start,deadline,true,true));
  ok(!EdgeCapturePolicy.mayCapture(start,deadline,false,false));
  ok(!OfflineShare.historyTurn(300000,-1,-1,0));
  ok(OfflineShare.historyTurn(315000,300000,-1,123));
  ok(!OfflineShare.historyTurn(316000,300000,315000,123));
  ok(!OfflineShare.historyTurn(360000,300000,315000,123));
  OfflineShare.Fault f=new OfflineShare.Fault();
  f.failed(1000);ok(!f.due(121001,true,true));f.failed(31000);
  ok(!f.due(60999,true,true));ok(!f.due(61000,true,false));ok(!f.due(61000,false,true));
  ok(f.due(61000,true,true));ok(!f.due(120999,true,true));
  for(int i=1;i<120;i++)ok(f.due(61000+i*60000L,true,true));
  f.recovered();ok(!f.due(7500000,true,true));
  f.failed(510000);f.failed(540000);ok(f.due(630000,true,true));
  System.out.println("OFFLINE_SHARE_CADENCE_PRIVACY_ALERT_PASS");
 }
}
