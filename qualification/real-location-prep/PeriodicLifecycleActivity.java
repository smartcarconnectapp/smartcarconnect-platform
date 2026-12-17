package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.widget.*;
import android.text.InputType;
public final class PeriodicLifecycleActivity extends Activity {
 private final Handler ui=new Handler();
 private EditText code;
 private CheckBox consent;
 private Button start,stop;
 private TextView report;
 private boolean launching;
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=PeriodicService.busy;start.setEnabled(!active&&!launching);stop.setEnabled(active);
  code.setEnabled(!active);consent.setEnabled(!active);report.setText(PeriodicService.status);
  ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle state){
  super.onCreate(state);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Screen-off Trial 0.3");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("ทดสอบเฉพาะโทรศัพท์ของคุณ สูงสุด 3 ตำแหน่ง / 12 นาที ผ่าน USB + HTTPS สู่ฐานข้อมูลชั่วคราวบน Windows เท่านั้น เมื่อกดเริ่ม บริการจะทำงานต่อแม้พักหน้าจอ มีการแจ้งเตือนตลอดและปุ่ม STOP หยุดได้ทันที ไม่ปลุกหน้าจอ ไม่ส่งไป DEV ไม่เก็บพิกัดลงไฟล์หรือ Log");l.addView(note);
  code=new EditText(this);code.setSingleLine(true);code.setHint("PAIR CODE (43 characters)");code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);l.addView(code);
  consent=new CheckBox(this);consent.setText("ยินยอมทดสอบพิกัดจริงขณะพักหน้าจอ สูงสุด 3 รายการ / 12 นาที");l.addView(consent);
  start=new Button(this);start.setText("START SCREEN-OFF TRIAL");l.addView(start);
  stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);l.addView(stop);
  report=new TextView(this);report.setTextSize(16);l.addView(report);setContentView(l);
  start.setOnClickListener(v->begin());stop.setOnClickListener(v->{
    if(PeriodicService.busy)startService(new Intent(this,PeriodicService.class).setAction(PeriodicService.STOP));
  });
 }
 private void begin(){
  if(PeriodicService.busy||launching)return;
  if(!consent.isChecked()){report.setText("โปรดยืนยันการทดสอบก่อน");return;}
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);consent.setChecked(false);return;
  }
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){
   requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);consent.setChecked(false);return;
  }
  if(!LifecycleFixSource.permitted(this)||!PeriodicService.visiblePermission(this)){report.setText("ต้องเปิด GPS และอนุญาตการแจ้งเตือนก่อนเริ่ม");return;}
  String input=code.getText().toString().trim();
  if(!PeriodicService.prepare(input)){report.setText("ตรวจสอบรหัสจับคู่ 43 ตัว");return;}
  launching=true;code.setText("");consent.setChecked(false);
  try{startForegroundService(new Intent(this,PeriodicService.class).setAction(PeriodicService.START));}
  catch(RuntimeException e){PeriodicService.abortPending();}
  finally{launching=false;}
 }
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
