package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.net.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import org.json.JSONObject;
public final class CellularPilotActivity extends Activity {
 private static final int INK=0xff0f172a,MUTED=0xff475569,MINT=0xff19c39a,DEEP=0xff06634f,BG=0xfff6fffc,WHITE=0xffffffff,LINE=0xffc5e5da,AMBER=0xff92400e;
 private final Handler ui=new Handler();
 private static volatile String host,secret;
 private static volatile long expiry,initialExpiry;
 private static volatile boolean provisioning;
 private Button action;
 private TextView state,elapsed,latest,gps,network,summary,note;
 private String notice="";
 private int dp(float n){return Math.round(n*getResources().getDisplayMetrics().density);}
 private GradientDrawable box(int color,int border,int radius){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));if(border!=0)d.setStroke(dp(1),border);return d;}
 private TextView label(String s,int size,int color,boolean bold){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);if(bold)t.setTypeface(Typeface.DEFAULT,Typeface.BOLD);return t;}
 private void space(LinearLayout l,int h){View v=new View(this);l.addView(v,new LinearLayout.LayoutParams(-1,dp(h)));}
 private LinearLayout card(LinearLayout l){LinearLayout c=new LinearLayout(this);c.setOrientation(1);c.setPadding(dp(20),dp(18),dp(20),dp(18));c.setBackground(box(WHITE,LINE,20));l.addView(c,new LinearLayout.LayoutParams(-1,-2));return c;}
 private String duration(long ms){long sec=ms/1000;return String.format(Locale.US,"%02d:%02d:%02d",sec/3600,sec%3600/60,sec%60);}
 private String last(long ms){return ms==0?"ยังไม่มีข้อมูลที่ยืนยัน":new SimpleDateFormat("HH:mm:ss",new Locale("th","TH")).format(new Date(ms))+" น.";}
 private String phase(String p){switch(p){case "STARTING":return "กำลังเริ่มงาน";case "WORKING":return "กำลังทำงาน";case "GPS_WAIT":return "กำลังค้นหาตำแหน่ง";case "NETWORK_WAIT":return "รอสัญญาณมือถือ";case "SYNCING":return "กำลังส่งข้อมูล";case "STOPPING":return "กำลังสิ้นสุดงาน";case "STOPPED":return "สิ้นสุดงานแล้ว";case "AUTH_ENDED":return "สิทธิ์ทำงานสิ้นสุด";case "ERROR":return "ต้องตรวจสอบการเชื่อมต่อ";default:return "พร้อมเริ่มงาน";}}
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=CellularPeriodicService.busy;
  if(secret!=null&&System.currentTimeMillis()>=(CellularPeriodicService.enrollmentStarted?expiry:initialExpiry)){host=null;secret=null;}
  String p=CellularPeriodicService.phase;boolean ready=secret!=null;
  state.setText(active?phase(p):ready?"พร้อมเริ่มงาน":provisioning?"กำลังตั้งค่าอัตโนมัติ":p.equals("IDLE")?"ยังไม่ได้เชื่อมต่อระบบ":phase(p));
  state.setTextColor((active&&("NETWORK_WAIT".equals(p)||"GPS_WAIT".equals(p)))?AMBER:DEEP);
  elapsed.setText(duration(CellularPeriodicService.elapsedWork()));latest.setText(last(CellularPeriodicService.lastAckAt));
  gps.setText("ตำแหน่ง  •  "+(LanFixSource.permitted(CellularPilotActivity.this)?"พร้อม":"ต้องอนุญาต GPS"));
  network.setText("เครือข่าย  •  "+(CellularPeriodicService.cellular(CellularPilotActivity.this)!=null?"มือถือเชื่อมต่อแล้ว":"รอเครือข่ายมือถือ"));
  summary.setText("บันทึกยืนยันแล้ว "+CellularPeriodicService.ackCount+" จุด  ·  ขาดช่วง "+CellularPeriodicService.missedCount+" รอบ");
  action.setText(active?"สิ้นสุดงาน":"เริ่มงาน");action.setEnabled(active?!p.equals("STOPPING"):ready);action.setTextColor(active?0xff991b1b:INK);
  action.setBackground(box(active?0xfffee2e2:ready?MINT:0xffdbe7e3,0,16));
  String info=active?"ติดตามเฉพาะช่วงทำงาน • ปิดหน้าจอได้ • สิ้นสุดงานได้ทุกเวลา":ready?"เริ่มงานเพื่ออนุญาตการบันทึกตำแหน่งของคุณทุก 5 นาที":
    p.equals("STOPPED")?(CellularPeriodicService.serverStopConfirmed?"หยุดเก็บตำแหน่งและเซิร์ฟเวอร์ยืนยันแล้ว":"หยุดเก็บตำแหน่งบนเครื่องแล้ว · รอเซิร์ฟเวอร์หมดสิทธิ์"):
    p.equals("AUTH_ENDED")?"ระบบปลายทางสิ้นสุดสิทธิ์รับข้อมูลแล้ว":p.equals("ERROR")?"ตรวจสอบเครือข่ายหรือการอนุญาตก่อนเริ่มครั้งถัดไป":"รอระบบตั้งค่าการเชื่อมต่อ";
  note.setText(notice.isEmpty()?info:notice);ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle stateBundle){
  super.onCreate(stateBundle);getWindow().setStatusBarColor(BG);getWindow().setNavigationBarColor(BG);getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
  ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setBackgroundColor(BG);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(dp(24),dp(36),dp(24),dp(28));scroll.addView(l);setContentView(scroll);
  l.addView(label("SmartCarConnect",26,INK,true));space(l,4);l.addView(label("การทำงานของคนขับ",15,MUTED,false));space(l,28);
  LinearLayout c=card(l);
  state=label("พร้อมเริ่มงาน",21,DEEP,true);c.addView(state);space(c,20);
  c.addView(label("ระยะเวลาทำงาน",14,MUTED,false));elapsed=label("00:00:00",40,INK,true);c.addView(elapsed);space(c,18);
  c.addView(label("เวลาที่บันทึกตำแหน่งล่าสุด",14,MUTED,false));latest=label("ยังไม่มีข้อมูลที่ยืนยัน",17,INK,true);c.addView(latest);space(c,8);
  summary=label("",14,MUTED,false);c.addView(summary);space(l,16);
  action=new Button(this);action.setAllCaps(false);action.setTextSize(22);action.setTypeface(Typeface.DEFAULT,Typeface.BOLD);action.setGravity(Gravity.CENTER);action.setMinHeight(dp(68));l.addView(action,new LinearLayout.LayoutParams(-1,dp(68)));space(l,20);
  LinearLayout conditions=card(l);gps=label("",16,INK,false);conditions.addView(gps);space(conditions,12);network=label("",16,INK,false);conditions.addView(network);space(l,16);
  note=label("",14,MUTED,false);l.addView(note);
  action.setOnClickListener(v->{notice="";if(CellularPeriodicService.busy)startService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.STOP));else begin();});
  provision(getIntent());
 }
 @Override protected void onNewIntent(Intent i){super.onNewIntent(i);provision(i);}
 private void provision(Intent i){
  final String nonce=i.getStringExtra("provisionNonce");i.removeExtra("provisionNonce");
  if(nonce==null||!nonce.matches("[0-9a-f]{64}")||CellularPeriodicService.busy||provisioning)return;
  provisioning=true;
  new Thread(()->{try(Socket s=new Socket()){
   s.connect(new InetSocketAddress("127.0.0.1",51996),5000);s.setSoTimeout(8000);
   OutputStream out=s.getOutputStream();out.write((nonce+"\n").getBytes(StandardCharsets.UTF_8));out.flush();
   ByteArrayOutputStream b=new ByteArrayOutputStream();int ch;InputStream in=s.getInputStream();
   while((ch=in.read())!=-1&&ch!=10){if(b.size()>=1024)throw new IOException();b.write(ch);}
   JSONObject j=new JSONObject(b.toString("UTF-8"));
   String h=j.getString("host"),k=j.getString("secret");long e=j.getLong("expiry"),first=j.getLong("startBy");
   if(!h.matches("https://[a-z0-9-]{1,63}\\.trycloudflare\\.com")||!k.matches("[0-9a-f]{64}")||e<=System.currentTimeMillis())throw new IOException();
   host=h;initialExpiry=first;expiry=e;CellularPeriodicService.enrollmentStarted=false;secret=k;
   out.write("READY\n".getBytes(StandardCharsets.UTF_8));out.flush();
  }catch(Exception ex){host=null;secret=null;CellularPeriodicService.status="ตั้งค่าไม่สำเร็จ";}finally{provisioning=false;}},"owner-usb-provision").start();
 }

 private void begin(){
  if(CellularPeriodicService.busy||secret==null||System.currentTimeMillis()>=(CellularPeriodicService.enrollmentStarted?expiry:initialExpiry))return;
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);return;}
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);return;}
  if(!LanFixSource.permitted(this)||!CellularPeriodicService.visiblePermission(this)||CellularPeriodicService.cellular(this)==null){notice="กรุณาเปิด GPS การแจ้งเตือน และอินเทอร์เน็ตมือถือก่อนเริ่มงาน";return;}
  if(!CellularPeriodicService.prepare(host,secret))return;notice="";
  try{startForegroundService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.START));}catch(RuntimeException e){CellularPeriodicService.abortPending();}
 }
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
