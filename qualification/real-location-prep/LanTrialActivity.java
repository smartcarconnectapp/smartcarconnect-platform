package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.widget.*;
import android.text.InputType;
public final class LanTrialActivity extends Activity {
 private final Handler ui=new Handler();
 private EditText code,host;
 private CheckBox consent;
 private Button start,stop,probe;
 private volatile boolean probing;
 private String probeResult;
 private TextView report;
 private boolean launching;
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=LanPeriodicService.busy;start.setEnabled(!active&&!launching&&!probing);stop.setEnabled(active);probe.setEnabled(!active&&!probing&&!launching);
  code.setEnabled(!active&&!probing);host.setEnabled(!active&&!probing);consent.setEnabled(!active&&!probing);report.setText(probeResult!=null&&!active?probeResult:LanPeriodicService.status);
  ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle state){
  super.onCreate(state);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Private Wi-Fi Trial 0.5");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("ทดสอบโทรศัพท์ของคุณ สูงสุด 3 ตำแหน่ง / 12 นาที ผ่าน Wi-Fi ส่วนตัว + HTTPS ไป Windows เท่านั้น ถอดสายชาร์จและ USB ก่อนเริ่ม พักหน้าจอได้ มี Notification และ STOP ไม่ส่งผ่านมือถือหรือ VPN ไม่ส่งไป DEV ไม่เก็บพิกัดลงไฟล์หรือ Log");l.addView(note);
  host=new EditText(this);host.setSingleLine(true);host.setHint("Private Windows IPv4");host.setSaveEnabled(false);l.addView(host);
  code=new EditText(this);code.setSingleLine(true);code.setHint("PAIR CODE (43 characters)");code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);l.addView(code);
  consent=new CheckBox(this);consent.setText("ยินยอมทดสอบพิกัดจริงขณะพักหน้าจอ สูงสุด 3 รายการ / 12 นาที");l.addView(consent);
  probe=new Button(this);probe.setText("TEST WI-FI (NO GPS) — ใช้รหัส Probe เท่านั้น");l.addView(probe);
  start=new Button(this);start.setText("START PRIVATE WI-FI TRIAL — GPS");l.addView(start);
  stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);l.addView(stop);
  report=new TextView(this);report.setTextSize(16);l.addView(report);setContentView(l);
  probe.setOnClickListener(v->testWifi());start.setOnClickListener(v->begin());stop.setOnClickListener(v->{
    if(LanPeriodicService.busy)startService(new Intent(this,LanPeriodicService.class).setAction(LanPeriodicService.STOP));
  });
 }
 private void testWifi(){
  if(probing||LanPeriodicService.busy)return;
  String h=host.getText().toString().trim(),c=code.getText().toString().trim();
  probing=true;probeResult="กำลังทดสอบเครือข่ายโดยไม่ใช้ GPS";code.setText("");
  new Thread(()->{String result=LanConnectivityProbe.check(getApplicationContext(),h,c);runOnUiThread(()->{probing=false;probeResult=result;});},"b00-lan-probe").start();
 }
 private void begin(){
  if(LanPeriodicService.busy||launching||probing)return;
  probeResult=null;
  if(!consent.isChecked()){report.setText("โปรดยืนยันการทดสอบก่อน");return;}
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);consent.setChecked(false);return;
  }
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);consent.setChecked(false);return;
  }
  if(!LifecycleFixSource.permitted(this)||!LanPeriodicService.visiblePermission(this)){report.setText("ต้องเปิด GPS และอนุญาตการแจ้งเตือนก่อนเริ่ม");return;}
  if(!LanPeriodicService.unplugged(this)||LanPeriodicService.wifi(this)==null){report.setText("ถอดสายชาร์จและเชื่อม Wi-Fi ส่วนตัวก่อนเริ่ม");return;}
  String input=code.getText().toString().trim();
  try{if(!LanPeriodicService.prepare(host.getText().toString().trim(),input)){report.setText("ตรวจสอบรหัสจับคู่ 43 ตัว");return;}}catch(IllegalArgumentException e){report.setText("กรอก IPv4 ส่วนตัวของ Windows เท่านั้น");return;}
  launching=true;code.setText("");consent.setChecked(false);
  try{startForegroundService(new Intent(this,LanPeriodicService.class).setAction(LanPeriodicService.START));}
  catch(RuntimeException e){LanPeriodicService.abortPending();}
  finally{launching=false;}
 }
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
