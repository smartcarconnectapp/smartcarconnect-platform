package app.smartcarconnect.b00syntheticpair;
import android.content.Context;
import android.net.Network;
import app.smartcarconnect.b00qualification.PrivateEndpoint;
import java.net.URL;
import java.net.Proxy;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;
import java.io.*;
import java.nio.charset.StandardCharsets;

/** Connectivity-only probe. Does not request GPS, pair a tracking session or write data. */
final class LanConnectivityProbe {
 static String check(Context context,String host,String code) {
  HttpsURLConnection c=null;
  try {
   host=PrivateEndpoint.validate(host);
   Network n=LanPeriodicService.wifi(context);
   if(n==null||!LanPeriodicService.unplugged(context))return "ต้องเชื่อม Wi-Fi และถอดสายก่อน";
   Pairing pair=Pairing.parse(code);
   c=(HttpsURLConnection)n.openConnection(new URL("https://"+host+":"+PrivateEndpoint.PORT+"/fixture/preflight"),Proxy.NO_PROXY);
   c.setSSLSocketFactory(pair.tls().getSocketFactory());
   c.setInstanceFollowRedirects(false);c.setConnectTimeout(4000);c.setReadTimeout(4000);
   c.setRequestProperty("Authorization","Bearer "+pair.token);
   if(c.getResponseCode()!=200)return "การทดสอบเครือข่ายถูกปฏิเสธ";
   ByteArrayOutputStream b=new ByteArrayOutputStream();
   try(InputStream in=c.getInputStream()){byte[] buf=new byte[128];int k;while((k=in.read(buf))!=-1){if(b.size()+k>512)throw new IOException();b.write(buf,0,k);}}
   JSONObject r=new JSONObject(new String(b.toByteArray(),StandardCharsets.UTF_8));
   if(r.length()!=2||!r.optBoolean("confirmed")||!"connectivity-only".equals(r.optString("scope"))||!n.equals(LanPeriodicService.wifi(context))||!LanPeriodicService.unplugged(context))return "เงื่อนไขเครือข่ายไม่ครบ";
   return "Wi-Fi / TLS / Auth สำเร็จ — ไม่มีการอ่านหรือส่งพิกัด";
  }catch(Exception e){return "ทดสอบเครือข่ายไม่สำเร็จ: "+e.getClass().getSimpleName();}
  finally{if(c!=null)c.disconnect();}
 }
}
