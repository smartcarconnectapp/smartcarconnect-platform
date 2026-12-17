package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.os.SystemClock;
import android.net.*;
import android.widget.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

/** Read-only cellular transport qualification. No location permission, identity, credentials or payload. */
public final class CellularProbeActivity extends Activity {
 private static final String ENDPOINT="https://smartcarconnect-platform.onrender.com/api/health/live";
 private Button test;
 private TextView result;
 private volatile boolean closed;
 private volatile HttpsURLConnection active;
 private Network cellular(){
   ConnectivityManager cm=getSystemService(ConnectivityManager.class);
   Network n=cm==null?null:cm.getActiveNetwork();
   NetworkCapabilities c=n==null?null:cm.getNetworkCapabilities(n);
   return c!=null&&c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
      &&!c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)&&!c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
      &&!c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
      &&c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
      &&c.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)?n:null;
 }
 @Override public void onCreate(Bundle b){
   super.onCreate(b);
   LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
   TextView t=new TextView(this);t.setText("SmartCarConnect | B00 Mobile Internet Probe 0.1");t.setTextSize(22);l.addView(t);
   TextView note=new TextView(this);note.setText("ปิด Wi-Fi แล้วเปิดอินเทอร์เน็ตมือถือ ทดสอบ HTTPS ไปยัง health endpoint เดิมของ SmartCarConnect DEV เท่านั้น ไม่มี GPS ไม่มีบัญชีผู้ใช้ ไม่ส่งพิกัด ไม่สร้างหรือแก้ไขข้อมูล");l.addView(note);
   test=new Button(this);test.setText("TEST MOBILE INTERNET — NO GPS");l.addView(test);
   result=new TextView(this);result.setText("พร้อมทดสอบเมื่อใช้เครือข่ายมือถือ");l.addView(result);setContentView(l);
   test.setOnClickListener(v->{
     Network n=cellular();
     if(n==null){result.setText("ต้องใช้เครือข่ายมือถือที่เชื่อมต่ออินเทอร์เน็ตจริง ไม่ใช้ Wi-Fi หรือ VPN");return;}
     test.setEnabled(false);result.setText("กำลังทดสอบ HTTPS");
     new Thread(()->{
       String status=check(n);
       runOnUiThread(()->{if(!closed){result.setText(status);test.setEnabled(true);}});
     },"b00-mobile-health").start();
   });
 }
 private String check(Network n){
   HttpsURLConnection c=null;
   long start=SystemClock.elapsedRealtime();
   try{
     if(closed||!n.equals(cellular()))return "เครือข่ายเปลี่ยนก่อนเริ่ม";
     c=(HttpsURLConnection)n.openConnection(new URL(ENDPOINT),java.net.Proxy.NO_PROXY);active=c;
     if(closed)return "ยกเลิก";
     c.setInstanceFollowRedirects(false);c.setConnectTimeout(15000);c.setReadTimeout(60000);
     c.setRequestMethod("GET");c.setUseCaches(false);
     c.setRequestProperty("Accept","application/json");
     if(c.getResponseCode()!=200)return "HTTPS ตอบกลับ แต่ health endpoint ไม่ผ่าน";
     ByteArrayOutputStream out=new ByteArrayOutputStream();
     try(InputStream in=c.getInputStream()){byte[] buf=new byte[512];int k;while((k=in.read(buf))!=-1){if(closed||SystemClock.elapsedRealtime()-start>75000||out.size()+k>2048)throw new IOException();out.write(buf,0,k);}}
     JSONObject j=new JSONObject(new String(out.toByteArray(),StandardCharsets.UTF_8));
     if(!"live".equals(j.optString("status"))||!"smartcarconnect-api".equals(j.optString("service")))return "Health contract ไม่ตรง";
     if(closed||!n.equals(cellular()))return "เครือข่ายเปลี่ยนระหว่างทดสอบ";
     return "MOBILE INTERNET / HTTPS / HEALTH สำเร็จ — NO GPS\nNetwork=CELLULAR (ก่อนและหลังคำขอ)\nElapsed="+(SystemClock.elapsedRealtime()-start)+" ms";
   }catch(Exception e){return "ไม่สำเร็จ: "+e.getClass().getSimpleName();}
   finally{if(c!=null)c.disconnect();active=null;}
 }
 @Override protected void onDestroy(){closed=true;HttpsURLConnection c=active;if(c!=null)c.disconnect();super.onDestroy();}
}
