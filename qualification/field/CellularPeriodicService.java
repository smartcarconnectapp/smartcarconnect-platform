package app.smartcarconnect.b00syntheticpair;

import android.app.Service;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.*;
import android.text.InputType;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.PeriodicPlan;
import app.smartcarconnect.b00qualification.ResilientDelivery;
import android.net.*;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.*;

/** Bounded foreground trial: three slots, explicit consent and Stop. */
public final class CellularPeriodicService extends Service {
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
    static final String START="app.smartcarconnect.b00cellularfield.START", STOP="app.smartcarconnect.b00cellularfield.STOP";
    static volatile boolean busy;
    static volatile String status="พร้อมเริ่มงาน";
    static volatile String phase="IDLE";
    static volatile long workSince=0, lastAckAt=0, workElapsed=0;
    static volatile int ackCount=0, missedCount=0;
    static volatile boolean serverStopConfirmed=false,enrollmentStarted=false;
    private void state(String p){if(!cancelled)phase=p;}
    private void miss(String reason){missedCount++;state(reason);}
    static long elapsedWork(){return busy&&workSince>0?SystemClock.elapsedRealtime()-workSince:workElapsed;}
    private static String pending,pendingHost;
    private String host;
    private android.net.Network trialNetwork;
    private static long pendingAt;
    private volatile String stopReason="NONE";
    static synchronized boolean prepare(String host,String code){
        if(busy||code==null||!code.matches("[0-9a-f]{64}"))return false;
        if(host==null||!host.matches("https://[a-z0-9-]{1,63}\\.trycloudflare\\.com"))return false;pendingHost=host;pending=code;pendingAt=SystemClock.elapsedRealtime();busy=true;phase="STARTING";workSince=SystemClock.elapsedRealtime();workElapsed=0;lastAckAt=0;ackCount=0;missedCount=0;serverStopConfirmed=false;status="กำลังเริ่มงาน";return true;
    }
    static synchronized void abortPending(){pending=null;pendingHost=null;busy=false;phase="ERROR";workElapsed=0;status="ไม่สามารถเริ่มบริการได้";}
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
        android.app.PendingIntent open=android.app.PendingIntent.getActivity(this,0,new android.content.Intent(this,CellularPilotActivity.class),android.app.PendingIntent.FLAG_IMMUTABLE|android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        android.app.PendingIntent stop=android.app.PendingIntent.getService(this,1,new android.content.Intent(this,CellularPeriodicService.class).setAction(STOP),android.app.PendingIntent.FLAG_IMMUTABLE|android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        return new android.app.Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("SmartCarConnect — ทดสอบตำแหน่ง")
          .setContentText("กำลังบันทึกตำแหน่ง • กดสิ้นสุดงานเพื่อหยุด").setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open)
          .addAction(new android.app.Notification.Action.Builder(null,"สิ้นสุดงาน",stop).build()).build();
    }
    @Override public int onStartCommand(android.content.Intent intent,int flags,int startId){
        String action=intent==null?null:intent.getAction();
        if(STOP.equals(action)){cancel("USER_STOP");if(worker==null){abortPending();stopSelf();}return START_NOT_STICKY;}
        if(worker!=null)return START_NOT_STICKY;
        String[] input=START.equals(action)?take():null;
        if(input!=null){host=input[0];trialNetwork=cellular(this);}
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
    static android.net.Network cellular(android.content.Context c){
        android.net.ConnectivityManager cm=c.getSystemService(android.net.ConnectivityManager.class);
        if(cm==null)return null;android.net.Network n=cm.getActiveNetwork();android.net.NetworkCapabilities caps=n==null?null:cm.getNetworkCapabilities(n);
        return caps!=null&&caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)&&!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)&&!caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)&&!caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)&&caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)&&caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)?n:null;
    }
    static boolean unplugged(android.content.Context c){android.content.Intent b=c.registerReceiver(null,new android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED));return b!=null&&b.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED,-1)==0;}
    private boolean sameCellular(){return trialNetwork!=null&&trialNetwork.equals(cellular(this));}
    private String unavailable(){
        if(cancelled)return "STOPPED";
        if(!LanFixSource.permitted(this))return "LOCATION_PERMISSION_OR_GPS";
        if(!visiblePermission(this))return "NOTIFICATION_PERMISSION";
        
        return null;
    }
    private boolean permitted(){return LanFixSource.permitted(this)&&visiblePermission(this)&&sameCellular();}
    private void checkWait(long endMono)throws IOException{
        String reason=unavailable();
        if(reason!=null)throw new IOException(reason);
        if(SystemClock.elapsedRealtime()>=endMono)throw new IOException("SESSION_DEADLINE");
    }
    private void cancel(String reason){
        synchronized(lock){if(!cancelled)stopReason=reason;cancelled=true;if(queue!=null)queue.stop();if(source!=null)source.close();if(active!=null)active.disconnect();}
        Thread t=worker;if(t!=null)t.interrupt();
        phase="STOPPING";status="หยุดเก็บตำแหน่งแล้ว";
    }
    @Override public void onTaskRemoved(android.content.Intent root){cancel("TASK_REMOVED");super.onTaskRemoved(root);}
    @Override public void onDestroy(){if(worker!=null)cancel("SERVICE_DESTROYED");super.onDestroy();}
    private void display(String s){if(!cancelled)status=s;}
    private int battery(){
        android.os.BatteryManager b=getSystemService(android.os.BatteryManager.class);
        return b==null?-1:b.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY);
    }

    private volatile long endMono;
    private boolean allowed(Network n){return !cancelled&&permitted()&&n.equals(trialNetwork)&&SystemClock.elapsedRealtime()<endMono;}
    private void trial(String input){
        CellularGpsCrypto keys=null;boolean complete=false,revoked=false;int[] attempts={0};int delivered=0;
        String stage="PAIR",outcome="ไม่สำเร็จ",history="";
        final String requestId=UUID.randomUUID().toString();
        final String pairBody="{\"intent\":\"owner-field-work\",\"requestId\":\""+requestId+"\"}";
        final String stopBody="{\"requestId\":\""+requestId+"\"}";
        android.os.PowerManager.WakeLock wake=null;
        try{
            android.os.PowerManager pm=getSystemService(android.os.PowerManager.class);
            wake=pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK,"SCC:B00CellularPeriodic");wake.setReferenceCounted(false);wake.acquire(60000L);
            // Only bootstrap request is bounded locally; actual work duration follows server authorization.
            endMono=SystemClock.elapsedRealtime()+60000;
            CellularGpsCrypto.selfTest();keys=new CellularGpsCrypto(input);final CellularGpsCrypto cipher=keys;
            Network n=trialNetwork;
            R p=null;for(int retry=0;retry<3&&!cancelled;retry++){try{p=exchange(n,host,cipher,"/fixture/pair",pairBody,15000);if(p.http==200||p.http<500)break;}catch(SSLException security){throw security;}catch(IOException transientFailure){if(retry==2)throw transientFailure;}Thread.sleep(1000L<<retry);}
            if(p==null)throw new IOException("pair unavailable");
            if(p.http!=200||p.json==null||p.json.getLong("periodMs")!=300000)throw new IOException("pair");
            UUID sid=UUID.fromString(p.json.getString("session"));enrollmentStarted=true;
            long now=SystemClock.elapsedRealtime(),serverTime=p.json.getLong("serverTime"),serverStart=p.json.getLong("startAt");
            long duration=p.json.getLong("expires")-serverTime;
            if(serverStart>serverTime||serverStart<=0)throw new IOException("invalid authorization");
            if(duration<=0)throw new IOException("expired authorization");
            long startMono=Math.subtractExact(now,serverTime-serverStart);endMono=Math.addExact(now,duration);workSince=startMono;state("WORKING");
            EphemeralFixQueue.Clock clock=new EphemeralFixQueue.Clock(){public long utcMillis(){return System.currentTimeMillis();}public long elapsedMillis(){return SystemClock.elapsedRealtime();}};
            PeriodicPlan plan=new PeriodicPlan(startMono);
            while(!cancelled&&SystemClock.elapsedRealtime()<endMono){
                // Renew a short partial wake-lock around the next scheduled interval instead of setting an overall shift cap.
                if(wake.isHeld())wake.release();wake.acquire(420000L);
                stage="WAIT";
                while(plan.waitMs(SystemClock.elapsedRealtime())>0&&SystemClock.elapsedRealtime()<endMono){checkWait(endMono);Thread.sleep(Math.min(1000,Math.min(plan.waitMs(SystemClock.elapsedRealtime()),Math.max(1,endMono-SystemClock.elapsedRealtime()))));}
                if(cancelled||SystemClock.elapsedRealtime()>=endMono)break;
                checkWait(endMono);long requested=SystemClock.elapsedRealtime();
                if(plan.missedWindow(requested)){long before=plan.index();plan.skipMissed(requested);missedCount+=(int)Math.min(Integer.MAX_VALUE-missedCount,plan.index()-before);state("GPS_WAIT");continue;}
                trialNetwork=cellular(this);final Network slotNetwork=trialNetwork;
                if(slotNetwork==null){state("NETWORK_WAIT");while(!cancelled&&cellular(this)==null&&SystemClock.elapsedRealtime()<Math.min(plan.due()+45000,endMono)){checkWait(endMono);Thread.sleep(1000);}trialNetwork=cellular(this);}
                final Network deliveryNetwork=trialNetwork;
                if(deliveryNetwork==null){miss("NETWORK_WAIT");plan.advance();continue;}
                requested=SystemClock.elapsedRealtime();if(plan.missedWindow(requested)){miss("NETWORK_WAIT");plan.advance();continue;}
                state("GPS_WAIT");
                synchronized(lock){if(cancelled)throw new IOException("stopped");if(queue!=null)queue.stop();queue=new EphemeralFixQueue(sid,clock,endMono-requested,true);}
                stage="GPS";
                LanFixSource fix=new LanFixSource(this,queue,()->!allowed(deliveryNetwork));
                synchronized(lock){if(cancelled)throw new IOException("stopped");source=fix;}
                display("กำลังรับ GPS รอบ "+(plan.index()+1)+"\n"+history);
                boolean fixed;try{fixed=fix.acquire(Math.min(plan.requestBudget(requested),endMono-requested));}catch(IOException unavailable){fixed=false;}finally{fix.close();synchronized(lock){source=null;}}
                if(!fixed||!allowed(deliveryNetwork)||queue.next()==null){checkWait(endMono);miss(cellular(this)==null?"NETWORK_WAIT":"GPS_WAIT");plan.advance();continue;}
                UUID event=queue.next().id;String[] nonce={null};
                stage="SEND";state("SYNCING");
                ResilientDelivery.Time time=new ResilientDelivery.Time(){public long elapsed(){return SystemClock.elapsedRealtime();}public void sleep(long ms)throws InterruptedException{Thread.sleep(ms);}};
                ResilientDelivery.Result r=ResilientDelivery.deliver(queue,time,()->allowed(deliveryNetwork),(body,budget)->{
                    attempts[0]++;R x=exchange(deliveryNetwork,host,cipher,"/api/telemetry/observations/batch",body,budget);
                    if(x.http!=200)return new ResilientDelivery.Receipt(x.http==520?502:x.http,null,null);
                    if(x.json==null||x.nonce==null||!x.nonce.matches("[0-9a-f]{32}"))return new ResilientDelivery.Receipt(200,null,null);
                    nonce[0]=x.nonce;try{return new ResilientDelivery.Receipt(200,UUID.fromString(x.json.getString("eventId")),x.json.getString("status"));}catch(Exception invalid){return new ResilientDelivery.Receipt(200,null,null);}
                });
                if(r==ResilientDelivery.Result.DENIED||r==ResilientDelivery.Result.INVALID_RECEIPT)throw new IOException("admission denied");
                if(r!=ResilientDelivery.Result.DELIVERED||queue.size()!=0||!allowed(deliveryNetwork)){miss("NETWORK_WAIT");plan.advance();continue;}
                stage="RECEIPT";
                JSONObject proof=new JSONObject();proof.put("sessionId",sid.toString());proof.put("eventId",event.toString());proof.put("nonce",nonce[0]);proof.put("queueSize",0);proof.put("cellular",true);proof.put("requestScreenOn",fix.requestScreenOn);proof.put("fixScreenOn",fix.fixScreenOn);
                R ack=null;for(int retry=0;retry<3&&allowed(deliveryNetwork);retry++){try{ack=exchange(deliveryNetwork,host,cipher,"/fixture/receipt",proof.toString(),5000);if(ack.http==200||ack.http<500)break;}catch(SSLException security){throw security;}catch(IOException transientFailure){/* same authenticated immutable receipt may be retried */}Thread.sleep(1000L<<retry);}
                if(ack==null){miss("NETWORK_WAIT");plan.advance();continue;}
                if(!allowed(deliveryNetwork)){miss("NETWORK_WAIT");plan.advance();continue;}
                if(ack.http>=500){miss("NETWORK_WAIT");plan.advance();continue;}
                if(ack.http!=200||ack.json==null||!ack.json.optBoolean("confirmed"))throw new IOException("receipt");
                delivered++;ackCount=delivered;lastAckAt=System.currentTimeMillis();state("WORKING");plan.advance();
            }
            complete=!cancelled;outcome=cancelled?"หยุดเก็บตำแหน่งแล้ว":"สิทธิ์ทำงานสิ้นสุด";
        }catch(Exception e){complete=!cancelled&&!"PAIR".equals(stage)&&SystemClock.elapsedRealtime()>=endMono;outcome=cancelled?"หยุดเก็บตำแหน่งแล้ว":complete?"สิทธิ์ทำงานสิ้นสุด":"ตรวจสอบการเชื่อมต่อ";}
        finally{
            synchronized(lock){if(source!=null)source.close();source=null;if(queue!=null)queue.stop();queue=null;}
            if(keys!=null){trialNetwork=cellular(this);if(sameCellular()){Thread.interrupted();for(int retry=0;retry<3&&!revoked;retry++){try{R x=exchange(trialNetwork,host,keys,"/fixture/stop",stopBody,5000);revoked=x.http==200&&x.json!=null&&x.json.optBoolean("stopped");if(revoked){ackCount=Math.max(ackCount,x.json.optInt("committed",ackCount));if(ackCount>0)lastAckAt=x.json.optLong("lastCommittedAt",lastAckAt);}}catch(Exception ignored){}}}keys.close();}
            if(wake!=null&&wake.isHeld())wake.release();
            outcome+=revoked?" — Server ยืนยัน Stop":" — ตรวจสอบ Session บน Windows";
            final String result=outcome;final boolean stoppedOnServer=revoked;final boolean userStopped=cancelled;final boolean ended=complete;
            workElapsed=workSince>0?Math.max(0,SystemClock.elapsedRealtime()-workSince):0;serverStopConfirmed=stoppedOnServer;
            new android.os.Handler(getMainLooper()).post(()->{status=result;phase=userStopped?"STOPPED":ended?"AUTH_ENDED":"ERROR";worker=null;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();busy=false;});
        }
    }
 private static final class R{int http;JSONObject json;String nonce;R(int h,JSONObject j,String n){http=h;json=j;nonce=n;}}
 private R exchange(Network n,String host,CellularGpsCrypto keys,String path,String body,long budget)throws IOException{
  boolean stopOnly=path.equals("/fixture/stop");
  if((stopOnly?!sameCellular():!allowed(n))||budget<=0)throw new IOException("not permitted");
  HttpsURLConnection c=(HttpsURLConnection)n.openConnection(new URL(host+path),java.net.Proxy.NO_PROXY);synchronized(lock){if(!stopOnly&&!allowed(n)){c.disconnect();throw new IOException();}active=c;}
  try{
   c.setInstanceFollowRedirects(false);c.setUseCaches(false);int t=(int)Math.max(1,Math.min(12000,budget));c.setConnectTimeout(t);c.setReadTimeout(t);
   c.setRequestMethod("POST");c.setRequestProperty("Authorization","Bearer "+keys.bearer);c.setRequestProperty("Accept","application/json");
   {c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json");byte[] bytes;try{JSONObject envelope=new JSONObject();envelope.put("sealed",keys.request(path,body));bytes=envelope.toString().getBytes(StandardCharsets.UTF_8);}catch(Exception e){throw new SSLException("encryption");}c.setFixedLengthStreamingMode(bytes.length);if(stopOnly?!sameCellular():!allowed(n))throw new IOException();try(OutputStream out=c.getOutputStream()){out.write(bytes);}}
   int h=c.getResponseCode();
   if(h!=200)return new R(h,null,null);
   ByteArrayOutputStream out=new ByteArrayOutputStream();try(InputStream in=c.getInputStream()){byte[] buf=new byte[512];int k;while((k=in.read(buf))!=-1){if((stopOnly?!sameCellular():!allowed(n))||out.size()+k>8192)throw new IOException();out.write(buf,0,k);}}
   try{JSONObject env=new JSONObject(new String(out.toByteArray(),StandardCharsets.UTF_8));if(env.length()!=1)throw new Exception();JSONObject clear=new JSONObject(keys.response(path,env.getString("sealed")));return new R(h,clear,clear.optString("nonce",null));}catch(Exception bad){throw new SSLException("invalid authenticated response");}
  }finally{synchronized(lock){c.disconnect();if(active==c)active=null;}}
 }
}
