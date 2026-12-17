package app.smartcarconnect.b00syntheticpair;

import android.app.Service;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.*;
import android.text.InputType;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.PeriodicPlan;
import app.smartcarconnect.b00qualification.PeriodicPairWindow;
import app.smartcarconnect.b00qualification.PrivateEndpoint;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.*;

/** Bounded foreground trial: three slots, explicit consent and Stop. */
public final class LanPeriodicService extends Service {
    private volatile boolean cancelled=true;
    private volatile Thread worker;
    private volatile EphemeralFixQueue queue;
    private volatile LanFixSource source;
    private final Object lock=new Object();
    private HttpsURLConnection active;
    private static final class Response {
        final int status; final JSONObject body; final String nonce;
        Response(int status,JSONObject body,String nonce){this.status=status;this.body=body;this.nonce=nonce;}
    }
    private static final String CHANNEL="b00_visible_location";
    private static final int NOTICE=803;
    static final String START="app.smartcarconnect.b00lantrial.START", STOP="app.smartcarconnect.b00lantrial.STOP";
    static volatile boolean busy;
    static volatile String status="พร้อมเมื่อ Windows เปิด Fixture";
    private static String pending,pendingHost;
    private String host;
    private android.net.Network trialNetwork;
    private static long pendingAt;
    private volatile String stopReason="NONE";
    static synchronized boolean prepare(String host,String code){
        if(busy||code==null||!code.matches("[A-Za-z0-9_-]{43}"))return false;
        pendingHost=PrivateEndpoint.validate(host);pending=code;pendingAt=SystemClock.elapsedRealtime();busy=true;status="กำลังเริ่ม Session";return true;
    }
    static synchronized void abortPending(){pending=null;pendingHost=null;busy=false;status="ไม่สามารถเริ่มบริการได้";}
    private static synchronized String[] take(){
        String[] v=SystemClock.elapsedRealtime()-pendingAt<=10000L&&pending!=null&&pendingHost!=null?new String[]{pendingHost,pending}:null;pending=null;pendingHost=null;return v;
    }
    static boolean visiblePermission(android.content.Context c){
        android.app.NotificationManager nm=c.getSystemService(android.app.NotificationManager.class);
        if(nm==null||!nm.areNotificationsEnabled())return false;
        if(android.os.Build.VERSION.SDK_INT>=33&&c.checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED)return false;
        android.app.NotificationChannel ch=nm.getNotificationChannel(CHANNEL);
        return ch==null||ch.getImportance()!=android.app.NotificationManager.IMPORTANCE_NONE;
    }
    private android.app.Notification notification(){
        android.app.PendingIntent open=android.app.PendingIntent.getActivity(this,0,new android.content.Intent(this,LanTrialActivity.class),android.app.PendingIntent.FLAG_IMMUTABLE|android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        android.app.PendingIntent stop=android.app.PendingIntent.getService(this,1,new android.content.Intent(this,LanPeriodicService.class).setAction(STOP),android.app.PendingIntent.FLAG_IMMUTABLE|android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        return new android.app.Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("SmartCarConnect — ทดสอบตำแหน่ง")
          .setContentText("สูงสุด 3 ตำแหน่ง / 12 นาที • กด Stop เพื่อหยุด").setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open)
          .addAction(new android.app.Notification.Action.Builder(null,"STOP",stop).build()).build();
    }
    @Override public int onStartCommand(android.content.Intent intent,int flags,int startId){
        String action=intent==null?null:intent.getAction();
        if(STOP.equals(action)){cancel("USER_STOP");if(worker==null){abortPending();stopSelf();}return START_NOT_STICKY;}
        if(worker!=null)return START_NOT_STICKY;
        String[] input=START.equals(action)?take():null;
        if(input!=null){host=input[0];trialNetwork=wifi(this);}
        if(input==null||!busy||!permitted()){abortPending();stopSelf();return START_NOT_STICKY;}
        try{
            android.app.NotificationManager nm=getSystemService(android.app.NotificationManager.class);
            nm.createNotificationChannel(new android.app.NotificationChannel(CHANNEL,"B00 location trial",android.app.NotificationManager.IMPORTANCE_LOW));
            if(!visiblePermission(this))throw new SecurityException();
            startForeground(NOTICE,notification(),android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            cancelled=false;worker=new Thread(()->trial(input[1]),"b00-lan-periodic-service");worker.start();
        }catch(RuntimeException e){abortPending();stopSelf();}
        return START_NOT_STICKY;
    }
    @Override public android.os.IBinder onBind(android.content.Intent intent){return null;}
    static android.net.Network wifi(android.content.Context c){
        android.net.ConnectivityManager cm=c.getSystemService(android.net.ConnectivityManager.class);
        if(cm==null)return null;android.net.Network n=cm.getActiveNetwork();android.net.NetworkCapabilities caps=n==null?null:cm.getNetworkCapabilities(n);
        return caps!=null&&caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI)&&!caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN)&&!caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR)?n:null;
    }
    static boolean unplugged(android.content.Context c){android.content.Intent b=c.registerReceiver(null,new android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED));return b!=null&&b.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED,-1)==0;}
    private boolean sameWifi(){return trialNetwork!=null&&trialNetwork.equals(wifi(this));}
    private String unavailable(){
        if(cancelled)return "STOPPED";
        if(!LanFixSource.permitted(this))return "LOCATION_PERMISSION_OR_GPS";
        if(!visiblePermission(this))return "NOTIFICATION_PERMISSION";
        if(!sameWifi())return "WIFI_CHANGED_OR_UNAVAILABLE";
        if(!unplugged(this))return "POWER_CONNECTED";
        return null;
    }
    private boolean permitted(){return LanFixSource.permitted(this)&&visiblePermission(this)&&sameWifi()&&unplugged(this);}
    private void checkWait(long endMono)throws IOException{
        String reason=unavailable();
        if(reason!=null)throw new IOException(reason);
        if(SystemClock.elapsedRealtime()>=endMono)throw new IOException("SESSION_DEADLINE");
    }
    private void cancel(String reason){
        synchronized(lock){if(!cancelled)stopReason=reason;cancelled=true;if(queue!=null)queue.stop();if(source!=null)source.close();if(active!=null)active.disconnect();}
        Thread t=worker;if(t!=null)t.interrupt();
        status="หยุดรับข้อมูลใหม่แล้ว — กำลังปิด Session";
    }
    @Override public void onTaskRemoved(android.content.Intent root){cancel("TASK_REMOVED");super.onTaskRemoved(root);}
    @Override public void onDestroy(){if(worker!=null)cancel("SERVICE_DESTROYED");super.onDestroy();}
    private void display(String s){if(!cancelled)status=s;}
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
                    checkWait(endMono);
                    display("รอรอบ "+(plan.index()+1)+"/3 | ส่งสำเร็จ "+delivered+"\n"+history);
                    Thread.sleep(Math.min(1000,plan.waitMs(SystemClock.elapsedRealtime())));
                }
                checkWait(endMono);
                long requestAt=SystemClock.elapsedRealtime();
                if(plan.missedWindow(requestAt)){skipped++;history.append("รอบ ").append(plan.index()+1).append(": SKIPPED\n");plan.advance();continue;}
                stage="GPS";attempts++;
                synchronized(lock){if(cancelled)throw new IOException("stopped");source=new LanFixSource(this,queue,()->cancelled||!permitted());}
                display("กำลังรับ GPS รอบ "+(plan.index()+1)+"/3\n"+history);
                boolean fixed=source.acquire(Math.min(plan.requestBudget(requestAt),endMono-requestAt));
                boolean requestScreenOn=source.requestScreenOn,fixScreenOn=source.fixScreenOn;
                String fixResult=source.result;
                synchronized(lock){source=null;}
                if(cancelled||!permitted())throw new IOException("stopped");
                if(!fixed){missed++;history.append("รอบ ").append(plan.index()+1).append(": MISSED (").append(fixResult).append(")\n");plan.advance();continue;}
                accepted++;
                EphemeralFixQueue.Event e=queue.next();if(e==null)throw new IOException("expired event");
                double accuracy=new JSONObject(e.body).getJSONArray("events").getJSONObject(0).getDouble("accuracyMeters");
                long acquisitionMs=SystemClock.elapsedRealtime()-requestAt;
                stage="SEND";Response r=null;
                try{r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);}catch(IOException lost){if(cancelled)throw lost;}
                if(r==null){Thread.sleep(500);if(cancelled||!permitted()||queue.next()!=e)throw new IOException("expired or stopped");stage="RETRY";r=exchange("/api/telemetry/observations/batch",e.body,pair,tls,false);}
                stage="RECEIPT";String status=r.body.optString("status");
                if(r.status!=200||r.body.length()!=2||!e.id.toString().equals(r.body.getString("eventId"))||(!"duplicate".equals(status)&&!"accepted".equals(status))||r.nonce==null||!r.nonce.matches("[0-9a-f]{32}"))throw new IOException("invalid receipt");
                synchronized(lock){if(cancelled||!permitted()||!queue.acknowledge(e.id,status)||queue.size()!=0)throw new IOException("queue not acknowledged");}
                stage="ACK";JSONObject proof=new JSONObject();proof.put("sessionId",sid.toString());proof.put("eventId",e.id.toString());proof.put("nonce",r.nonce);proof.put("queueSize",0);proof.put("requestScreenOn",requestScreenOn);proof.put("fixScreenOn",fixScreenOn);proof.put("unplugged",unplugged(this));proof.put("wifi",sameWifi());
                Response confirm=exchange("/fixture/receipt",proof.toString(),pair,tls,false);
                if(confirm.status!=200||!confirm.body.optBoolean("confirmed"))throw new IOException("ack rejected");
                delivered++;
                history.append("รอบ ").append(plan.index()+1).append(": ACK | accuracy ").append(accuracy).append(" m | GPS ").append(acquisitionMs).append(" ms | late ").append(requestAt-due).append(" ms | screen request/fix=").append(requestScreenOn?"ON":"OFF").append("/").append(fixScreenOn?"ON":"OFF").append("\n");
                display(history.toString());plan.advance();
            }
            stage="FINISH";JSONObject totals=new JSONObject();totals.put("attempts",attempts);totals.put("accepted",accepted);totals.put("delivered",delivered);totals.put("missed",missed);totals.put("skipped",skipped);totals.put("unplugged",unplugged(this));totals.put("wifi",sameWifi());
            Response finalReceipt=exchange("/fixture/finish",totals.toString(),pair,tls,false);
            if(finalReceipt.status!=200||!finalReceipt.body.optBoolean("confirmed"))throw new IOException("finish rejected");
            complete=true;outcome=delivered==3?"สำเร็จ 3/3 — คิวว่าง":"จบรอบ — ผลบางส่วน "+delivered+"/3";
        }catch(Exception e){failure=e.getClass().getSimpleName();if(e instanceof IllegalArgumentException&&("PAIR_CONTRACT".equals(e.getMessage())||"CLOCK_SKEW".equals(e.getMessage())||"PAIR_BUDGET".equals(e.getMessage())))failure=e.getMessage();outcome=cancelled?"หยุดแล้ว — ไม่ส่งข้อมูลใหม่":"ไม่สำเร็จ ["+stage+"] — "+failure;
            if("WAIT".equals(stage)&&e instanceof IOException){String reason=e.getMessage();if(java.util.Arrays.asList("STOPPED","LOCATION_PERMISSION_OR_GPS","NOTIFICATION_PERMISSION","WIFI_CHANGED_OR_UNAVAILABLE","POWER_CONNECTED","SESSION_DEADLINE").contains(reason))outcome+=" ("+reason+")";}}
        finally{
            synchronized(lock){if(source!=null)source.close();source=null;if(queue!=null)queue.stop();queue=null;}
            if(!complete&&pair!=null&&tls!=null){try{Thread.interrupted();JSONObject diagnostic=new JSONObject();diagnostic.put("stage",stage);diagnostic.put("failure",failure);diagnostic.put("stopReason",stopReason);Response r=exchange("/fixture/stop",diagnostic.toString(),pair,tls,true);revoked=r.status==200&&r.body.optBoolean("stopped");}catch(Exception ignored){}}
            if(!complete)outcome+=revoked?" — Server ยืนยัน Stop":" — ตรวจสอบการปิด Session บน Windows";
            synchronized(lock){cancelled=true;active=null;}
            final String result=outcome+"\nAttempts="+attempts+" Fixes="+accepted+" ACK="+delivered+" Missed="+missed+" Skipped="+skipped+"\nBattery "+initialBattery+"→"+battery()+"% (whole device; unplugged required at checks)\n"+history;
            new android.os.Handler(getMainLooper()).post(()->{status=result;worker=null;busy=false;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();});
        }
    }
    private Response exchange(String path,String body,Pairing pair,SSLContext tls,boolean stopOnly)throws Exception{
        if(!path.equals("/fixture/pair")&&!path.equals("/api/telemetry/observations/batch")&&!path.equals("/fixture/receipt")&&!path.equals("/fixture/stop")&&!path.equals("/fixture/finish"))throw new IOException("invalid path");
        if(stopOnly!=path.equals("/fixture/stop"))throw new IOException("invalid stop route");
        if(!sameWifi())throw new IOException("private Wi-Fi unavailable");
        HttpsURLConnection c=(HttpsURLConnection)trialNetwork.openConnection(new URL("https://"+PrivateEndpoint.validate(host)+":"+PrivateEndpoint.PORT+path),java.net.Proxy.NO_PROXY);
        synchronized(lock){if(!stopOnly&&(cancelled||!permitted())){c.disconnect();throw new IOException("stopped or permission unavailable");}active=c;}
        try{
            c.setSSLSocketFactory(tls.getSocketFactory());c.setInstanceFollowRedirects(false);c.setConnectTimeout(4000);c.setReadTimeout(4000);c.setRequestMethod(body==null?"GET":"POST");
            c.setRequestProperty("Authorization","Bearer "+pair.token);
            if(body!=null){if(!stopOnly&&(cancelled||!permitted()))throw new IOException("stopped or permission unavailable");c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json");byte[] bytes=body.getBytes(StandardCharsets.UTF_8);c.setFixedLengthStreamingMode(bytes.length);try(OutputStream o=c.getOutputStream()){o.write(bytes);}}
            int status=c.getResponseCode();String nonce=c.getHeaderField("X-B00-Receipt");ByteArrayOutputStream b=new ByteArrayOutputStream();InputStream in=status>=400?c.getErrorStream():c.getInputStream();
            if(in!=null)try(InputStream i=in){byte[] buf=new byte[1024];int n;while((n=i.read(buf))!=-1){if(b.size()+n>8192)throw new IOException("oversize");b.write(buf,0,n);}}
            if(!stopOnly&&(cancelled||!permitted()))throw new IOException("stopped or permission unavailable");
            return new Response(status,new JSONObject(new String(b.toByteArray(),StandardCharsets.UTF_8)),nonce);
        }finally{synchronized(lock){c.disconnect();if(active==c)active=null;}}
    }
}
