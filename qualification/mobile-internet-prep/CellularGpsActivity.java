package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.Manifest;
import android.content.pm.PackageManager;
import javax.net.ssl.SSLException;
import android.os.Bundle;
import android.os.SystemClock;
import android.net.*;
import android.widget.*;
import android.text.InputType;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.ResilientDelivery;
public final class CellularGpsActivity extends Activity {
 private volatile boolean closed,stopped,foreground;
 private volatile LanFixSource fixSource;
 private volatile HttpsURLConnection active;
 private TextView result;
 private Button start,stop;
 private EditText endpoint,code;
 private Network cellular(){
  ConnectivityManager cm=getSystemService(ConnectivityManager.class);
  Network n=cm==null?null:cm.getActiveNetwork();NetworkCapabilities c=n==null?null:cm.getNetworkCapabilities(n);
  return c!=null&&c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)&&!c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)&&!c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)&&!c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)&&c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)&&c.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)?n:null;
 }
 @Override public void onCreate(Bundle b){
  super.onCreate(b);LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(24,24,24,24);
  TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Cellular GPS 0.1");title.setTextSize(22);l.addView(title);
  TextView note=new TextView(this);note.setText("ทดสอบ GPS จริง 1 จุดของคุณเอง เข้ารหัสในโทรศัพท์ก่อนส่งผ่าน HTTPS ไปยังฐานข้อมูลทดลองแยก ไม่มีบัญชีจริง ข้อมูลถูกลบหลังทดสอบ ปิด Wi-Fi/VPN และอยู่ในหน้าแอปจนจบ");l.addView(note);
  endpoint=new EditText(this);endpoint.setHint("https://...trycloudflare.com");endpoint.setSingleLine();endpoint.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);l.addView(endpoint);
  code=new EditText(this);code.setHint("รหัสทดลอง 64 ตัวอักษร");code.setSingleLine();code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);l.addView(code);
  start=new Button(this);start.setText("START GPS — 1 FIX");l.addView(start);stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);l.addView(stop);
  result=new TextView(this);result.setText("พร้อมเมื่อเปิด Session ทดลอง");l.addView(result);setContentView(l);
  start.setOnClickListener(v->{String host=endpoint.getText().toString().trim(),token=code.getText().toString().trim();Network n=cellular();
   if(n==null||!host.matches("https://[a-z0-9-]{1,63}\\.trycloudflare\\.com")||!token.matches("[0-9a-f]{64}")){result.setText("ตรวจสอบเครือข่ายมือถือ URL และรหัส");return;}
   if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},42);result.setText("อนุญาตตำแหน่งแบบแม่นยำ แล้วกด START อีกครั้ง");return;}
   if(!LanFixSource.permitted(this)){result.setText("เปิด GPS ก่อนเริ่ม");return;}
   code.setText("");stopped=false;start.setEnabled(false);stop.setEnabled(true);result.setText("กำลังขอ GPS จริง 1 จุด");
   new Thread(()->{String outcome=trial(n,host,token);runOnUiThread(()->{if(!closed){result.setText(outcome);start.setEnabled(true);stop.setEnabled(false);}});},"scc-cellular-gps").start();
  });
  stop.setOnClickListener(v->{cancel();result.setText("หยุดการส่งข้อมูลใหม่");});
 }
 private boolean allowed(Network n){return !closed&&!stopped&&foreground&&LanFixSource.permitted(this)&&n.equals(cellular());}
 private static final class R{int http;JSONObject json;String nonce;R(int h,JSONObject j,String n){http=h;json=j;nonce=n;}}
 private R exchange(Network n,String host,CellularGpsCrypto keys,String path,String body,long budget)throws IOException{
  if(!allowed(n)||budget<=0)throw new IOException("not permitted");
  HttpsURLConnection c=(HttpsURLConnection)n.openConnection(new URL(host+path),java.net.Proxy.NO_PROXY);active=c;
  try{
   c.setInstanceFollowRedirects(false);c.setUseCaches(false);int t=(int)Math.max(1,Math.min(12000,budget));c.setConnectTimeout(t);c.setReadTimeout(t);
   c.setRequestMethod("POST");c.setRequestProperty("Authorization","Bearer "+keys.bearer);c.setRequestProperty("Accept","application/json");
   {c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json");byte[] bytes;try{JSONObject envelope=new JSONObject();envelope.put("sealed",keys.request(path,body));bytes=envelope.toString().getBytes(StandardCharsets.UTF_8);}catch(Exception e){throw new SSLException("encryption");}c.setFixedLengthStreamingMode(bytes.length);if(!allowed(n))throw new IOException();try(OutputStream out=c.getOutputStream()){out.write(bytes);}}
   int h=c.getResponseCode();
   if(h!=200)return new R(h,null,null);
   ByteArrayOutputStream out=new ByteArrayOutputStream();try(InputStream in=c.getInputStream()){byte[] buf=new byte[512];int k;while((k=in.read(buf))!=-1){if(!allowed(n)||out.size()+k>8192)throw new IOException();out.write(buf,0,k);}}
   try{JSONObject env=new JSONObject(new String(out.toByteArray(),StandardCharsets.UTF_8));if(env.length()!=1)throw new Exception();JSONObject clear=new JSONObject(keys.response(path,env.getString("sealed")));return new R(h,clear,clear.optString("nonce",null));}catch(Exception bad){throw new SSLException("invalid authenticated response");}
  }finally{c.disconnect();active=null;}
 }
 private String trial(Network n,String host,String token){
  EphemeralFixQueue q=null;boolean complete=false;long began=SystemClock.elapsedRealtime();int[] attempts={0};String[] nonce={null};
  CellularGpsCrypto keys=null;
  try{
   CellularGpsCrypto.selfTest();keys=new CellularGpsCrypto(token);final CellularGpsCrypto cipher=keys;
   R p=exchange(n,host,cipher,"/fixture/pair","{\"intent\":\"one-owner-gps-fix\"}",25000);
   if(p.http!=200||p.json==null)throw new IOException("pair");
   UUID sid=UUID.fromString(p.json.getString("session"));long duration=Math.min(160000,p.json.getLong("expires")-System.currentTimeMillis());
   if(duration<100000)throw new IOException("short session");
   EphemeralFixQueue.Clock clock=new EphemeralFixQueue.Clock(){public long utcMillis(){return System.currentTimeMillis();}public long elapsedMillis(){return SystemClock.elapsedRealtime();}};
   q=new EphemeralFixQueue(sid,clock,duration,true);
   LanFixSource source=new LanFixSource(this,q,()->!allowed(n));fixSource=source;
   try{if(!source.acquire(Math.min(60000,duration-60000)))throw new IOException("GPS unavailable");}finally{fixSource=null;source.close();}
   if(!allowed(n)||q.next()==null)throw new IOException("GPS unavailable");
   UUID event=q.next().id;
   ResilientDelivery.Time time=new ResilientDelivery.Time(){public long elapsed(){return SystemClock.elapsedRealtime();}public void sleep(long ms)throws InterruptedException{Thread.sleep(ms);}};
   ResilientDelivery.Result r=ResilientDelivery.deliver(q,time,()->allowed(n),(body,budget)->{
    attempts[0]++;R x=exchange(n,host,cipher,"/api/telemetry/observations/batch",body,budget);
    if(x.http!=200)return new ResilientDelivery.Receipt(x.http==520?502:x.http,null,null); // Cloudflare empty-origin response is transient in this trial only.
    if(x.json==null||x.nonce==null||!x.nonce.matches("[0-9a-f]{32}"))return new ResilientDelivery.Receipt(200,null,null);
    nonce[0]=x.nonce;try{return new ResilientDelivery.Receipt(200,UUID.fromString(x.json.getString("eventId")),x.json.getString("status"));}catch(Exception invalid){return new ResilientDelivery.Receipt(200,null,null);}
   });
   if(r!=ResilientDelivery.Result.DELIVERED||q.size()!=0||!allowed(n))return "ไม่สำเร็จ: "+r+" / Attempts="+attempts[0];
   JSONObject proof=new JSONObject();proof.put("sessionId",sid.toString());proof.put("eventId",event.toString());proof.put("nonce",nonce[0]);proof.put("queueSize",0);proof.put("cellular",true);
   R ack=exchange(n,host,cipher,"/fixture/receipt",proof.toString(),15000);
   if(ack.http!=200||ack.json==null||!ack.json.optBoolean("confirmed")||!allowed(n))throw new IOException("receipt");
   complete=true;return "CELLULAR GPS SUCCESS — ENCRYPTED 1 FIX\nAttempts="+attempts[0]+" ACK=1 Queue=0\nElapsed="+(SystemClock.elapsedRealtime()-began)+" ms";
  }catch(Exception e){return "ไม่สำเร็จ: "+e.getClass().getSimpleName()+" / Attempts="+attempts[0];}
  finally{if(q!=null)q.stop();if(keys!=null){if(!complete&&allowed(n)){try{exchange(n,host,keys,"/fixture/stop","{}",5000);}catch(Exception ignored){}}keys.close();}}
 }
 private void cancel(){stopped=true;LanFixSource f=fixSource;if(f!=null)f.close();HttpsURLConnection c=active;if(c!=null)c.disconnect();}
 @Override protected void onStart(){super.onStart();foreground=true;}
 @Override protected void onStop(){foreground=false;cancel();super.onStop();}
 @Override protected void onDestroy(){closed=true;cancel();super.onDestroy();}
}
