package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.widget.*;
import android.text.InputType;
public final class CellularPilotActivity extends Activity {
 private final Handler ui=new Handler();
 private PilotPair pair; private long pairedAt; private Button scan; private TextView pairing; private String notice="";
 private CheckBox consent;
 private Button start,stop;
 
 
 private TextView report;
 private boolean launching;
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=CellularPeriodicService.busy;start.setEnabled(!active&&!launching&&pair!=null&&android.os.SystemClock.elapsedRealtime()-pairedAt<240000);scan.setEnabled(!active);stop.setEnabled(active);
  consent.setEnabled(!active);if(pair!=null&&android.os.SystemClock.elapsedRealtime()-pairedAt>=240000){pair=null;pairing.setText("QR หมดอายุในแอป กรุณาสแกนใหม่");}report.setText(notice.isEmpty()?CellularPeriodicService.status:notice+"\n"+CellularPeriodicService.status);
  ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle state){
  super.onCreate(state);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Pilot GPS 0.3");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("โทรศัพท์ของคุณเองเท่านั้น • GPS 3 จุด ทุก 5 นาที / สูงสุด 12 นาที • พักหน้าจอได้ • เข้ารหัสก่อนส่ง HTTPS ไปฐานข้อมูลทดลอง • ปิด Wi-Fi/VPN • ถอด USB และสายชาร์จ • STOP ได้ทุกเวลา");l.addView(note);
  scan=new Button(this);scan.setText("สแกน QR รอบทดลอง");l.addView(scan);scan.setOnClickListener(v->scan());
  pairing=new TextView(this);pairing.setText("ยังไม่ได้จับคู่");l.addView(pairing);
  consent=new CheckBox(this);consent.setText("ยินยอมทดสอบพิกัดจริงขณะพักหน้าจอ สูงสุด 3 รายการ / 12 นาที");l.addView(consent);
  start=new Button(this);start.setText("START GPS — 3 FIXES");l.addView(start);
  stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);l.addView(stop);
  report=new TextView(this);report.setTextSize(16);l.addView(report);setContentView(l);
  start.setOnClickListener(v->begin());stop.setOnClickListener(v->{
    if(CellularPeriodicService.busy)startService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.STOP));
  });
 }
 private void begin(){
  if(CellularPeriodicService.busy||launching)return;
  if(!consent.isChecked()){notice=("โปรดยืนยันการทดสอบก่อน");return;}
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);consent.setChecked(false);return;
  }
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);consent.setChecked(false);return;
  }
  if(!LanFixSource.permitted(this)||!CellularPeriodicService.visiblePermission(this)){notice=("ต้องเปิด GPS และอนุญาตการแจ้งเตือนก่อนเริ่ม");return;}
  if(!CellularPeriodicService.unplugged(this)||CellularPeriodicService.cellular(this)==null){notice=("ถอดสายชาร์จและเปิดเครือข่ายมือถือก่อนเริ่ม");return;}
  if(pair==null||android.os.SystemClock.elapsedRealtime()-pairedAt>=240000){notice="สแกน QR ใหม่";return;}
  String input=pair.secret;
  try{if(!CellularPeriodicService.prepare(pair.host,input)){notice=("ตรวจสอบ URL และรหัส 64 ตัว");return;}}catch(IllegalArgumentException e){notice=("ใช้ HTTPS Tunnel ที่ได้รับเท่านั้น");return;}
  launching=true;pair=null;pairing.setText("ใช้รหัสรอบนี้แล้ว");notice="";consent.setChecked(false);
  try{startForegroundService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.START));}
  catch(RuntimeException e){CellularPeriodicService.abortPending();}
  finally{launching=false;}
 }
 private void scan(){
  if(CellularPeriodicService.busy)return;pair=null;pairing.setText("ยังไม่ได้จับคู่");notice="";
  if(checkSelfPermission(android.Manifest.permission.CAMERA)!=android.content.pm.PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{android.Manifest.permission.CAMERA},43);return;}
  startActivityForResult(new Intent(this,PilotQrActivity.class),51);
 }
 @Override public void onRequestPermissionsResult(int r,String[] p,int[] g){super.onRequestPermissionsResult(r,p,g);if(r==43&&g.length==1&&g[0]==android.content.pm.PackageManager.PERMISSION_GRANTED)scan();}
 @Override protected void onActivityResult(int r,int c,Intent data){super.onActivityResult(r,c,data);if(r!=51||c!=RESULT_OK||data==null)return;String raw=data.getStringExtra("pair");data.removeExtra("pair");pair=PilotPair.parse(raw);pairedAt=android.os.SystemClock.elapsedRealtime();pairing.setText(pair==null?"QR ไม่ถูกต้อง":"จับคู่แล้ว — ยืนยันและกด START");consent.setChecked(false);}
 @Override protected void onDestroy(){pair=null;super.onDestroy();}
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
