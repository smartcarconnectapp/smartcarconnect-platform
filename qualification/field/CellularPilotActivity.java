package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.widget.*;
import java.net.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;
public final class CellularPilotActivity extends Activity {
 private final Handler ui=new Handler();
 private static volatile String host,secret;
 private static volatile long expiry;
 private static volatile boolean provisioning;
 private Button start,stop;
 private TextView report;
 private String notice="";
 private final Runnable refresh=new Runnable(){public void run(){
  boolean active=CellularPeriodicService.busy;
  if(System.currentTimeMillis()>=expiry){host=null;secret=null;}
  start.setEnabled(!active&&secret!=null);stop.setEnabled(active);
  report.setText((active?CellularPeriodicService.status:secret!=null?"พร้อมเริ่มงาน — "+notice:provisioning?"กำลังตั้งค่าอัตโนมัติ":CellularPeriodicService.status));
  ui.postDelayed(this,500);
 }};
 @Override public void onCreate(Bundle state){
  super.onCreate(state);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Field GPS 0.4");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("กดเริ่มงานเพื่อยินยอมส่ง GPS จริงของคุณทุก 5 นาที ผ่านอินเทอร์เน็ตมือถือแบบเข้ารหัส สูงสุด 4 ชั่วโมง • พักหน้าจอได้ • กดหยุดได้ทุกเวลา • ปิด Wi-Fi/VPN • ใช้เฉพาะโทรศัพท์ของคุณ");l.addView(note);
  start=new Button(this);start.setText("เริ่มงาน");l.addView(start);
  stop=new Button(this);stop.setText("หยุดงาน");l.addView(stop);
  report=new TextView(this);report.setTextSize(16);l.addView(report);setContentView(l);
  start.setOnClickListener(v->begin());stop.setOnClickListener(v->{if(CellularPeriodicService.busy)startService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.STOP));});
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
   String h=j.getString("host"),k=j.getString("secret");long e=j.getLong("expiry");
   if(!h.matches("https://[a-z0-9-]{1,63}\\.trycloudflare\\.com")||!k.matches("[0-9a-f]{64}")||e<=System.currentTimeMillis())throw new IOException();
   host=h;expiry=e;secret=k;
   out.write("READY\n".getBytes(StandardCharsets.UTF_8));out.flush();
  }catch(Exception ex){host=null;secret=null;CellularPeriodicService.status="ตั้งค่าไม่สำเร็จ";}finally{provisioning=false;}},"owner-usb-provision").start();
 }
 private void begin(){
  if(CellularPeriodicService.busy||secret==null||System.currentTimeMillis()>=expiry)return;
  if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);return;}
  if(android.os.Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},42);return;}
  if(!LanFixSource.permitted(this)||!CellularPeriodicService.visiblePermission(this)||CellularPeriodicService.cellular(this)==null){notice="เปิด GPS / การแจ้งเตือน / อินเทอร์เน็ตมือถือก่อนเริ่ม";return;}
  if(!CellularPeriodicService.prepare(host,secret))return;host=null;secret=null;expiry=0;notice="";
  try{startForegroundService(new Intent(this,CellularPeriodicService.class).setAction(CellularPeriodicService.START));}catch(RuntimeException e){CellularPeriodicService.abortPending();}
 }
 @Override protected void onResume(){super.onResume();ui.removeCallbacks(refresh);refresh.run();}
 @Override protected void onPause(){ui.removeCallbacks(refresh);super.onPause();}
}
