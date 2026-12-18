package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.widget.*;
import android.text.InputType;
public final class CellularPeriodicActivity extends Activity {
 private final Handler ui=new Handler();
 private EditText code,host;
 private CheckBox consent;
 private Button start,stop;
 
 
 private TextView report;
 private boolean launching;
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=CellularPeriodicService.busy;start.setEnabled(!active&&!launching);stop.setEnabled(active);
  code.setEnabled(!active);host.setEnabled(!active);consent.setEnabled(!active);report.setText(CellularPeriodicService.status);
  ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle state){
  super.onCreate(state);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Cellular GPS 0.2");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("โทรศัพท์ของคุณเองเท่านั้น • GPS 3 จุด ทุก 5 นาที / สูงสุด 12 นาที • พักหน้าจอได้ • เข้ารหัสก่อนส่ง HTTPS ไปฐานข้อมูลทดลอง • ปิด Wi-Fi/VPN • ถอด USB และสายชาร์จ • STOP ได้ทุกเวลา");l.addView(note);
  host=new EditText(this);host.setSingleLine(true);host.setHint("https://...trycloudflare.com");host.setSaveEnabled(false);l.addView(host);
  code=new EditText(this);code.setSingleLine(true);code.setHint("รหัสทดลอง 64 ตัวอักษร");code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);l.addView(code);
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
  if(!consent.isChecked()){report.setText("โปรดยืนยันการทดสอบก่อน");return;}
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);consent.setChecked(false);return;
  }
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);consent.setChecked(false);return;
  }
  if(!LanFixSource.permitted(this)||!CellularPeriodicService.visiblePermission(this)){report.setText("ต้องเปิด GPS และอนุญาตการแจ้งเตือนก่อนเริ่ม");return;}
  if(!CellularPeriodicService.unplugged(this)||CellularPeriodicService.cellular(this)==null){report.setText("ถอดสายชาร์จและเปิดเครือข่ายมือถือก่อนเริ่ม");return;}
  String input=code.getText().toString().trim();
  try{if(!CellularPeriodicService.prepare(host.getText().toString().trim(),input)){report.setText("ตรวจสอบ URL และรหัส 64 ตัว");return;}}catch(IllegalArgumentException e){report.setText("ใช้ HTTPS Tunnel ที่ได้รับเท่านั้น");return;}
  launching=true;code.setText("");consent.setChecked(false);
  try{startForegroundService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.START));}
  catch(RuntimeException e){CellularPeriodicService.abortPending();}
  finally{launching=false;}
 }
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
