package app.smartcarconnect.b00syntheticpair;

import android.app.Activity;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.*;
import android.text.InputType;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.*;

/** Only hardcoded synthetic values. No location permission or Location API. */
public final class PayloadActivity extends Activity {
    private TextView report;
    private EditText code;
    private Button start,stop;
    private CheckBox consent;
    private volatile boolean cancelled=true;
    private volatile Thread worker;
    private volatile EphemeralFixQueue queue;
    private final Object lock=new Object();
    private HttpsURLConnection active;
    private static final class Response {
        final int status; final JSONObject body; final String nonce;
        Response(int status,JSONObject body,String nonce){this.status=status;this.body=body;this.nonce=nonce;}
    }
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        LinearLayout layout=new LinearLayout(this);layout.setOrientation(1);layout.setPadding(24,24,24,24);
        TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Synthetic Payload");title.setTextSize(22);layout.addView(title);
        TextView note=new TextView(this);note.setText("ทดสอบข้อมูลจำลองรูปแบบพิกัดผ่าน USB + HTTPS ไปยังฐานข้อมูลแยก ไม่มีการอ่าน GPS จริง ไม่บันทึกพิกัดลงเครื่อง กดหยุดได้ทุกเวลา");layout.addView(note);
        code=new EditText(this);code.setSingleLine(true);code.setHint("PAIR CODE (43 characters)");code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);layout.addView(code);
        consent=new CheckBox(this);consent.setText("ยินยอมทดสอบข้อมูลจำลองเท่านั้น");layout.addView(consent);
        start=new Button(this);start.setText("START SYNTHETIC");layout.addView(start);
        stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);layout.addView(stop);
        report=new TextView(this);report.setText("พร้อมเมื่อ Windows เปิด Fixture");report.setTextSize(16);layout.addView(report);setContentView(layout);
        start.setOnClickListener(v->begin());stop.setOnClickListener(v->cancel());
    }
    private void begin(){
        if(worker!=null)return;
        if(!consent.isChecked()){report.setText("โปรดยืนยันการทดสอบข้อมูลจำลองก่อน");return;}
        String input=code.getText().toString().trim();code.setText("");
        cancelled=false;start.setEnabled(false);stop.setEnabled(true);code.setEnabled(false);consent.setEnabled(false);
        worker=new Thread(()->trial(input),"b00-real-shaped-synthetic");worker.start();
    }
    private void cancel(){
        synchronized(lock){cancelled=true;if(queue!=null)queue.stop();if(active!=null)active.disconnect();}
        Thread t=worker;if(t!=null)t.interrupt();
        stop.setEnabled(false);report.setText("หยุดรับข้อมูลใหม่แล้ว — กำลังปิด Session");
    }
    @Override protected void onStop(){if(worker!=null)cancel();super.onStop();}
    @Override protected void onDestroy(){if(worker!=null)cancel();super.onDestroy();}
    private void display(String s){runOnUiThread(()->{if(!isDestroyed()&&!cancelled)report.setText(s);});}
    private void trial(String input){
        Pairing pair=null;SSLContext tls=null;boolean ack=false,revoked=false;
        String stage="PAIR",outcome="ไม่สำเร็จ";
        try{
            pair=Pairing.parse(input);tls=pair.tls();
            Response paired=exchange("/fixture/pair",null,pair,tls,false);
            if(paired.status!=200)throw new IOException("pair rejected");
            UUID sid=UUID.fromString(paired.body.getString("session"));
            long remaining=paired.body.getLong("expires")-System.currentTimeMillis();
            if(remaining<=0||remaining>300000||cancelled)throw new IOException("invalid deadline");
            stage="QUEUE";
            EphemeralFixQueue.Clock clock=new EphemeralFixQueue.Clock(){public long utcMillis(){return System.currentTimeMillis();}public long elapsedMillis(){return SystemClock.elapsedRealtime();}};
            synchronized(lock){
                if(cancelled)throw new IOException("stopped");
                queue=new EphemeralFixQueue(sid,clock,remaining,true);
                // Deliberately constant, never obtained from the device.
                if(!queue.offer(true,false,clock.utcMillis(),clock.elapsedMillis(),12.3456789,45.1234567,3.145))throw new IOException("synthetic offer rejected");
            }
            EphemeralFixQueue.Event e=queue.next();if(e==null)throw new IOException("empty");
            stage="SEND";
            Response r=null;
            try{r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);}catch(IOException lost){
                if(cancelled)throw lost;
            }
            if(r==null){
                display("กำลังส่ง Event เดิมซ้ำ");Thread.sleep(500);
                if(cancelled||queue.next()!=e)throw new IOException("expired or stopped");
                stage="RETRY";r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);
            }
            stage="RECEIPT";
            if(r.status!=200||r.body.length()!=2||!e.id.toString().equals(r.body.getString("eventId"))||!"duplicate".equals(r.body.getString("status"))||r.nonce==null||!r.nonce.matches("[0-9a-f]{32}"))throw new IOException("invalid event receipt");
            synchronized(lock){if(cancelled||!queue.acknowledge(e.id,"duplicate")||queue.size()!=0)throw new IOException("queue not acknowledged");}
            stage="ACK";
            JSONObject proof=new JSONObject();proof.put("sessionId",sid.toString());proof.put("eventId",e.id.toString());proof.put("nonce",r.nonce);proof.put("queueSize",0);
            Response confirm=exchange("/fixture/receipt",proof.toString(),pair,tls,false);
            if(confirm.status!=200||!confirm.body.optBoolean("confirmed"))throw new IOException("ack rejected");
            ack=true;outcome="สำเร็จ — Event ID ตรงกัน, Duplicate Receipt, คิวว่าง (0), Windows ACK";
        }catch(Exception e){outcome=cancelled?"หยุดแล้ว — ไม่ส่งข้อมูลใหม่":"ไม่สำเร็จ ["+stage+"] — "+e.getClass().getSimpleName();}
        finally{
            synchronized(lock){if(queue!=null)queue.stop();queue=null;}
            // Server also enforces a bounded lifetime and always revokes on fixture cleanup.
            // On cancellation, attempt authenticated stop without re-opening observation admission.
            if(!ack&&pair!=null&&tls!=null){try{Thread.interrupted();Response r=exchange("/fixture/stop","{}",pair,tls,true);revoked=r.status==200&&r.body.optBoolean("stopped");}catch(Exception ignored){}}
            if(!ack)outcome+=revoked?" — Server ยืนยัน Stop":" — ตรวจสอบการปิด Session บน Windows";
            synchronized(lock){cancelled=true;active=null;}
            worker=null;final String result=outcome;runOnUiThread(()->{if(!isDestroyed()){report.setText(result);start.setEnabled(true);stop.setEnabled(false);code.setEnabled(true);consent.setEnabled(true);consent.setChecked(false);}});
        }
    }
    private Response exchange(String path,String body,Pairing pair,SSLContext tls,boolean stopOnly)throws Exception{
        if(!path.equals("/fixture/pair")&&!path.equals("/api/telemetry/observations/batch")&&!path.equals("/fixture/receipt")&&!path.equals("/fixture/stop"))throw new IOException("invalid path");
        if(stopOnly!=path.equals("/fixture/stop"))throw new IOException("invalid stop route");
        HttpsURLConnection c=(HttpsURLConnection)new URL("https://127.0.0.1:55433"+path).openConnection(java.net.Proxy.NO_PROXY);
        synchronized(lock){if(cancelled&&!stopOnly){c.disconnect();throw new IOException("stopped");}active=c;}
        try{
            c.setSSLSocketFactory(tls.getSocketFactory());c.setInstanceFollowRedirects(false);c.setConnectTimeout(4000);c.setReadTimeout(4000);c.setRequestMethod(body==null?"GET":"POST");
            c.setRequestProperty("Authorization","Bearer "+pair.token);
            if(body!=null){if(cancelled&&!stopOnly)throw new IOException("stopped");c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json");byte[] bytes=body.getBytes(StandardCharsets.UTF_8);c.setFixedLengthStreamingMode(bytes.length);try(OutputStream o=c.getOutputStream()){o.write(bytes);}}
            int status=c.getResponseCode();String nonce=c.getHeaderField("X-B00-Receipt");ByteArrayOutputStream b=new ByteArrayOutputStream();InputStream in=status>=400?c.getErrorStream():c.getInputStream();
            if(in!=null)try(InputStream i=in){byte[] buf=new byte[1024];int n;while((n=i.read(buf))!=-1){if(b.size()+n>8192)throw new IOException("oversize");b.write(buf,0,n);}}
            if(cancelled&&!stopOnly)throw new IOException("stopped");
            return new Response(status,new JSONObject(new String(b.toByteArray(),StandardCharsets.UTF_8)),nonce);
        }finally{synchronized(lock){c.disconnect();if(active==c)active=null;}}
    }
}
