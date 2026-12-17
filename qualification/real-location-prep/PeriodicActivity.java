package app.smartcarconnect.b00syntheticpair;

import android.app.Activity;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.*;
import android.text.InputType;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.PeriodicPlan;
import app.smartcarconnect.b00qualification.PeriodicPairWindow;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.*;

/** Bounded foreground trial: three slots, explicit consent and Stop. */
public final class PeriodicActivity extends Activity {
    private TextView report;
    private EditText code;
    private Button start,stop;
    private CheckBox consent;
    private volatile boolean cancelled=true;
    private volatile Thread worker;
    private volatile EphemeralFixQueue queue;
    private volatile V1SingleFixSource source;
    private final Object lock=new Object();
    private HttpsURLConnection active;
    private static final class Response {
        final int status; final JSONObject body; final String nonce;
        Response(int status,JSONObject body,String nonce){this.status=status;this.body=body;this.nonce=nonce;}
    }
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        LinearLayout layout=new LinearLayout(this);layout.setOrientation(1);layout.setPadding(24,24,24,24);
        TextView title=new TextView(this);title.setText("SmartCarConnect | B00 Periodic Trial");title.setTextSize(22);layout.addView(title);
        TextView note=new TextView(this);note.setText("ทดลองพิกัดจริงสูงสุด 3 รายการ (นาที 0, 5, 10) เฉพาะเครื่องของคุณ ผ่าน USB + HTTPS ไปฐานข้อมูลชั่วคราวบน Windows ไม่ส่งไป DEV ไม่เก็บพิกัดลงไฟล์หรือแสดงใน Log หยุดได้ทุกเวลา รอบนี้เปิดแอปไว้ขณะอยู่กับที่ ไม่ติดตามเบื้องหลัง ไม่ปลุกหน้าจอ");layout.addView(note);
        code=new EditText(this);code.setSingleLine(true);code.setHint("PAIR CODE (43 characters)");code.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);code.setSaveEnabled(false);code.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);code.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);layout.addView(code);
        consent=new CheckBox(this);consent.setText("ยินยอมทดลองพิกัดจริงสูงสุด 3 รายการในเวลาไม่เกิน 12 นาที");layout.addView(consent);
        start=new Button(this);start.setText("START PERIODIC TRIAL");layout.addView(start);
        stop=new Button(this);stop.setText("STOP");stop.setEnabled(false);layout.addView(stop);
        report=new TextView(this);report.setText("พร้อมเมื่อ Windows เปิด Fixture");report.setTextSize(16);layout.addView(report);setContentView(layout);
        start.setOnClickListener(v->begin());stop.setOnClickListener(v->cancel());
    }
    private void begin(){
        if(worker!=null)return;
        if(!consent.isChecked()){report.setText("โปรดยืนยันการทดสอบพิกัดจริงก่อน");return;}
        if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION,android.Manifest.permission.ACCESS_COARSE_LOCATION},41);
            consent.setChecked(false);report.setText("หลังอนุญาต ให้ยืนยันและกด START อีกครั้ง");return;
        }
        if(!V1SingleFixSource.permitted(this)){report.setText("GPS หรือสิทธิ์ตำแหน่งไม่พร้อม");return;}
        String input=code.getText().toString().trim();code.setText("");
        cancelled=false;start.setEnabled(false);stop.setEnabled(true);code.setEnabled(false);consent.setEnabled(false);
        worker=new Thread(()->trial(input),"b00-periodic");worker.start();
    }
    private void cancel(){
        synchronized(lock){cancelled=true;if(queue!=null)queue.stop();if(source!=null)source.close();if(active!=null)active.disconnect();}
        Thread t=worker;if(t!=null)t.interrupt();
        stop.setEnabled(false);report.setText("หยุดรับข้อมูลใหม่แล้ว — กำลังปิด Session");
    }
    @Override protected void onStop(){if(worker!=null)cancel();super.onStop();}
    @Override protected void onDestroy(){if(worker!=null)cancel();super.onDestroy();}
    private void display(String s){runOnUiThread(()->{if(!isDestroyed()&&!cancelled)report.setText(s);});}
    private int battery(){
        android.os.BatteryManager b=getSystemService(android.os.BatteryManager.class);
        return b==null?-1:b.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY);
    }
    private void trial(String input){
        Pairing pair=null;SSLContext tls=null;boolean complete=false,revoked=false;
        String stage="PAIR_CODE",outcome="ไม่สำเร็จ",failure="NONE";
        int accepted=0,delivered=0,missed=0,skipped=0,attempts=0,initialBattery=battery();
        StringBuilder history=new StringBuilder();
        try{
            pair=Pairing.parse(input);tls=pair.tls();
            stage="PAIR_HTTP";long pairBegin=SystemClock.elapsedRealtime();
            Response paired=exchange("/fixture/pair",null,pair,tls,false);
            long pairRtt=SystemClock.elapsedRealtime()-pairBegin;stage="PAIR_CONTRACT";
            if(paired.status!=200)throw new IOException("pair rejected");
            UUID sid=UUID.fromString(paired.body.getString("session"));
            long remaining=PeriodicPairWindow.remaining(paired.body.getLong("issuedAt"),paired.body.getLong("expires"),paired.body.getLong("durationMs"),System.currentTimeMillis(),pairRtt);
            if(cancelled)throw new IOException("stopped");
            stage="QUEUE_INIT";
            long startMono=SystemClock.elapsedRealtime(),endMono=startMono+remaining;
            EphemeralFixQueue.Clock clock=new EphemeralFixQueue.Clock(){public long utcMillis(){return System.currentTimeMillis();}public long elapsedMillis(){return SystemClock.elapsedRealtime();}};
            synchronized(lock){if(cancelled)throw new IOException("stopped");queue=new EphemeralFixQueue(sid,clock,remaining,true);}
            PeriodicPlan plan=new PeriodicPlan(startMono);
            while(!plan.finished()){
                stage="WAIT";
                long due=plan.due();
                while(plan.waitMs(SystemClock.elapsedRealtime())>0){
                    if(cancelled||!V1SingleFixSource.permitted(this)||SystemClock.elapsedRealtime()>=endMono)throw new IOException("stopped");
                    display("รอรอบ "+(plan.index()+1)+"/3 | ส่งสำเร็จ "+delivered+"\n"+history);
                    Thread.sleep(Math.min(1000,plan.waitMs(SystemClock.elapsedRealtime())));
                }
                if(cancelled||!V1SingleFixSource.permitted(this)||SystemClock.elapsedRealtime()>=endMono)throw new IOException("stopped");
                long requestAt=SystemClock.elapsedRealtime();
                if(plan.missedWindow(requestAt)){skipped++;history.append("รอบ ").append(plan.index()+1).append(": SKIPPED\n");plan.advance();continue;}
                stage="GPS";attempts++;
                synchronized(lock){if(cancelled)throw new IOException("stopped");source=new V1SingleFixSource(this,queue,()->cancelled);}
                display("กำลังรับ GPS รอบ "+(plan.index()+1)+"/3\n"+history);
                boolean fixed=source.acquire(Math.min(plan.requestBudget(requestAt),endMono-requestAt));
                synchronized(lock){source=null;}
                if(cancelled||!V1SingleFixSource.permitted(this))throw new IOException("stopped");
                if(!fixed){missed++;history.append("รอบ ").append(plan.index()+1).append(": MISSED\n");plan.advance();continue;}
                accepted++;
                EphemeralFixQueue.Event e=queue.next();if(e==null)throw new IOException("expired event");
                double accuracy=new JSONObject(e.body).getJSONArray("events").getJSONObject(0).getDouble("accuracyMeters");
                long acquisitionMs=SystemClock.elapsedRealtime()-requestAt;
                stage="SEND";Response r=null;
                try{r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);}catch(IOException lost){if(cancelled)throw lost;}
                if(r==null){Thread.sleep(500);if(cancelled||!V1SingleFixSource.permitted(this)||queue.next()!=e)throw new IOException("expired or stopped");stage="RETRY";r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);}
                stage="RECEIPT";String status=r.body.optString("status");
                if(r.status!=200||r.body.length()!=2||!e.id.toString().equals(r.body.getString("eventId"))||(!"duplicate".equals(status)&&!"accepted".equals(status))||r.nonce==null||!r.nonce.matches("[0-9a-f]{32}"))throw new IOException("invalid receipt");
                synchronized(lock){if(cancelled||!V1SingleFixSource.permitted(this)||!queue.acknowledge(e.id,status)||queue.size()!=0)throw new IOException("queue not acknowledged");}
                stage="ACK";JSONObject proof=new JSONObject();proof.put("sessionId",sid.toString());proof.put("eventId",e.id.toString());proof.put("nonce",r.nonce);proof.put("queueSize",0);
                Response confirm=exchange("/fixture/receipt",proof.toString(),pair,tls,false);
                if(confirm.status!=200||!confirm.body.optBoolean("confirmed"))throw new IOException("ack rejected");
                delivered++;
                history.append("รอบ ").append(plan.index()+1).append(": ACK | accuracy ").append(accuracy).append(" m | GPS ").append(acquisitionMs).append(" ms | late ").append(requestAt-due).append(" ms\n");
                display(history.toString());plan.advance();
            }
            stage="FINISH";JSONObject totals=new JSONObject();totals.put("attempts",attempts);totals.put("accepted",accepted);totals.put("delivered",delivered);totals.put("missed",missed);totals.put("skipped",skipped);
            Response finalReceipt=exchange("/fixture/finish",totals.toString(),pair,tls,false);
            if(finalReceipt.status!=200||!finalReceipt.body.optBoolean("confirmed"))throw new IOException("finish rejected");
            complete=true;outcome=delivered==3?"สำเร็จ 3/3 — คิวว่าง":"จบรอบ — ผลบางส่วน "+delivered+"/3";
        }catch(Exception e){failure=e.getClass().getSimpleName();if(e instanceof IllegalArgumentException&&("PAIR_CONTRACT".equals(e.getMessage())||"CLOCK_SKEW".equals(e.getMessage())||"PAIR_BUDGET".equals(e.getMessage())))failure=e.getMessage();outcome=cancelled?"หยุดแล้ว — ไม่ส่งข้อมูลใหม่":"ไม่สำเร็จ ["+stage+"] — "+failure;}
        finally{
            synchronized(lock){if(source!=null)source.close();source=null;if(queue!=null)queue.stop();queue=null;}
            if(!complete&&pair!=null&&tls!=null){try{Thread.interrupted();JSONObject diagnostic=new JSONObject();diagnostic.put("stage",stage);diagnostic.put("failure",failure);Response r=exchange("/fixture/stop",diagnostic.toString(),pair,tls,true);revoked=r.status==200&&r.body.optBoolean("stopped");}catch(Exception ignored){}}
            if(!complete)outcome+=revoked?" — Server ยืนยัน Stop":" — ตรวจสอบการปิด Session บน Windows";
            synchronized(lock){cancelled=true;active=null;}
            worker=null;
            final String result=outcome+"\nAttempts="+attempts+" Fixes="+accepted+" ACK="+delivered+" Missed="+missed+" Skipped="+skipped+"\nBattery "+initialBattery+"→"+battery()+"% (whole device)\n"+history;
            runOnUiThread(()->{if(!isDestroyed()){report.setText(result);start.setEnabled(true);stop.setEnabled(false);code.setEnabled(true);consent.setEnabled(true);consent.setChecked(false);}});
        }
    }
    private Response exchange(String path,String body,Pairing pair,SSLContext tls,boolean stopOnly)throws Exception{
        if(!path.equals("/fixture/pair")&&!path.equals("/api/telemetry/observations/batch")&&!path.equals("/fixture/receipt")&&!path.equals("/fixture/stop")&&!path.equals("/fixture/finish"))throw new IOException("invalid path");
        if(stopOnly!=path.equals("/fixture/stop"))throw new IOException("invalid stop route");
        HttpsURLConnection c=(HttpsURLConnection)new URL("https://127.0.0.1:55433"+path).openConnection(java.net.Proxy.NO_PROXY);
        synchronized(lock){if(!stopOnly&&(cancelled||!V1SingleFixSource.permitted(this))){c.disconnect();throw new IOException("stopped or permission unavailable");}active=c;}
        try{
            c.setSSLSocketFactory(tls.getSocketFactory());c.setInstanceFollowRedirects(false);c.setConnectTimeout(4000);c.setReadTimeout(4000);c.setRequestMethod(body==null?"GET":"POST");
            c.setRequestProperty("Authorization","Bearer "+pair.token);
            if(body!=null){if(!stopOnly&&(cancelled||!V1SingleFixSource.permitted(this)))throw new IOException("stopped or permission unavailable");c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json");byte[] bytes=body.getBytes(StandardCharsets.UTF_8);c.setFixedLengthStreamingMode(bytes.length);try(OutputStream o=c.getOutputStream()){o.write(bytes);}}
            int status=c.getResponseCode();String nonce=c.getHeaderField("X-B00-Receipt");ByteArrayOutputStream b=new ByteArrayOutputStream();InputStream in=status>=400?c.getErrorStream():c.getInputStream();
            if(in!=null)try(InputStream i=in){byte[] buf=new byte[1024];int n;while((n=i.read(buf))!=-1){if(b.size()+n>8192)throw new IOException("oversize");b.write(buf,0,n);}}
            if(!stopOnly&&(cancelled||!V1SingleFixSource.permitted(this)))throw new IOException("stopped or permission unavailable");
            return new Response(status,new JSONObject(new String(b.toByteArray(),StandardCharsets.UTF_8)),nonce);
        }finally{synchronized(lock){c.disconnect();if(active==c)active=null;}}
    }
}
