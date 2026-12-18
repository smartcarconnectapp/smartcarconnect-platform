package app.smartcarconnect.b00syntheticpair;

import android.Manifest;
import android.app.*;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.*;
import java.time.Instant;
import java.util.UUID;
import org.json.JSONObject;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.PeriodicPlan;

/** Only a visible, user-started location foreground service. No automatic restart, job, or durable GPS queue. */
public final class ProtectedTrackingService extends Service {
    static final String START="app.smartcarconnect.b01.START",STOP="app.smartcarconnect.b01.STOP";
    private static final String CHANNEL="b01_work_location";
    static volatile String status="หยุดงาน",lastConfirmed="";
    static volatile boolean working;
    static final ProtectedControlPresentation controlUi=new ProtectedControlPresentation();
    private final Handler main=new Handler(Looper.getMainLooper());
    private volatile boolean cancelled;
    private volatile LanFixSource location;
    private volatile EphemeralFixQueue queue;
    private volatile ProtectedTransport wire;
    private volatile Thread worker;
    @Override public IBinder onBind(Intent intent){return null;}
    static boolean permitted(ProtectedTrackingService s){
        NotificationManager manager=s.getSystemService(NotificationManager.class);
        if(manager==null||!manager.areNotificationsEnabled()||!LanFixSource.permitted(s))return false;
        if(Build.VERSION.SDK_INT>=33&&s.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)return false;
        NotificationChannel channel=manager.getNotificationChannel(CHANNEL);
        return channel==null||channel.getImportance()!=NotificationManager.IMPORTANCE_NONE;
    }
    private Notification notice(){
        Intent view=new Intent(this,ProtectedTrackingActivity.class);
        Intent stop=new Intent(this,ProtectedTrackingService.class).setAction(STOP);
        PendingIntent content=PendingIntent.getActivity(this,91,view,PendingIntent.FLAG_IMMUTABLE);
        PendingIntent cancel=PendingIntent.getService(this,92,stop,PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("SmartCarConnect: GPS เวลางาน").setContentText(status).setContentIntent(content)
            .setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(new Notification.Action.Builder(null,"หยุดงาน",cancel).build()).build();
    }
    private void show(String s){status=s;if(!cancelled)main.post(()->{
        if(working&&!cancelled)getSystemService(NotificationManager.class).notify(891,notice());
    });}
    @Override public int onStartCommand(Intent intent,int flags,int id){
        if(intent==null||STOP.equals(intent.getAction())){cancelNow();if(worker==null)stopSelf();return START_NOT_STICKY;}
        if(!START.equals(intent.getAction())||working)return START_NOT_STICKY;
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL,"ตำแหน่งเฉพาะเวลางาน",NotificationManager.IMPORTANCE_LOW));
        if(!permitted(this)){status="ไม่ได้เริ่มงาน: ตรวจสิทธิ์ตำแหน่งและการแจ้งเตือน";stopSelf();return START_NOT_STICKY;}
        controlUi.beginWork();
        cancelled=false;working=true;status="กำลังขออนุญาตเริ่มงาน";
        try{startForeground(891,notice(),android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException e){working=false;status="ไม่ได้เริ่มงาน: เปิดบริการ GPS ไม่สำเร็จ";stopSelf();return START_NOT_STICKY;}
        worker=new Thread(this::run,"scc-b01-location");worker.start();
        return START_NOT_STICKY;
    }
    private void cancelNow(){
        cancelled=true;
        if(working)status="หยุดเก็บตำแหน่งบนเครื่องแล้ว";
        LanFixSource source=location;if(source!=null)source.close();
        EphemeralFixQueue q=queue;if(q!=null)q.stop();
        ProtectedTransport w=wire;if(w!=null)w.close();
        Thread thread=worker;if(thread!=null)thread.interrupt();
    }
    @Override public void onDestroy(){if(working)cancelNow();super.onDestroy();}
    private static long now(){return SystemClock.elapsedRealtime();}
    private boolean allowed(){return !cancelled&&permitted(this);}
    private static ProtectedWorkAuthority authority(ProtectedTransport.Reply r,long began){
        if(!r.ok())throw new IllegalArgumentException("Work not authorized");
        return new ProtectedWorkAuthority(began,now(),Instant.parse(r.data.optString("serverNow")).toEpochMilli(),
            Instant.parse(r.data.optString("validUntil")).toEpochMilli(),r.data.optLong("maxDelaySeconds",0));
    }
    /** One candidate payload, retried unchanged and only within both clocks and server work authority. */
    private boolean deliver(ProtectedTransport http,String token,EphemeralFixQueue q,ProtectedWorkAuthority lease)throws Exception{
        EphemeralFixQueue.Event e=q.next();if(e==null)return false;
        JSONObject original=new JSONObject(e.body).getJSONArray("events").getJSONObject(0);
        String json=new JSONObject().put("sessionId",new JSONObject(e.body).getString("sessionId")).put("eventId",e.id.toString())
            .put("occurredAt",original.getString("occurredAt")).put("latitude",original.get("latitude"))
            .put("longitude",original.get("longitude")).put("accuracyMeters",original.get("accuracyMeters")).toString();
        long began=now();
        for(long delay=500;allowed()&&lease.canRetry(now(),began)&&q.next()!=null;delay=Math.min(delay*2,3000)){
            try{
                ProtectedTransport.Reply r=http.post("ingest",token,json);
                if(r.ok()){
                    if(!e.id.toString().equals(r.data.optString("eventId"))||!allowed()||!lease.canRetry(now(),began)||!q.acknowledge(e.id,r.data.optBoolean("replayed")?"duplicate":"accepted"))return false;
                    lastConfirmed=r.data.optString("receivedAt","");
                    return true;
                }
                if(!r.retry())return false;
            }catch(java.io.IOException e1){if(!allowed())return false;}
            if(lease.remaining(now())<=delay)return false;
            Thread.sleep(delay);
        }
        return false;
    }
    private void run(){
        PowerManager.WakeLock wake=null;
        String token=null;
        boolean startAttempted=false,stopConfirmed=false;
        ProtectedLifecycle lifecycle=new ProtectedLifecycle(this);
        ProtectedTransport http=new ProtectedTransport();
        wire=http;
        try{
            ProtectedLifecycle.Access access=lifecycle.access(http,true);
            token=access.token;
            if(token==null||!allowed()){show("ไม่ได้เริ่มงาน: ยังยืนยันสิทธิ์โทรศัพท์ไม่ได้");return;}
            wake=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"SCC:B01Work");
            wake.setReferenceCounted(false);wake.acquire(60000L);
            if(!allowed())return;
            ProtectedControlState control=lifecycle.begin(access.revision);
            startAttempted=true; // The journal exists even if Stop wins before the HTTP request.
            String sid=control.session.toString();
            JSONObject session=new JSONObject().put("sessionId",sid);
            long started=now();
            if(!allowed())return;
            ProtectedTransport.Reply startedReply=http.post("start",token,new JSONObject().put("sessionId",sid)
                .put("controlRevision",control.rev).put("permission",true).put("consent",true).toString());
            ProtectedWorkAuthority lease=authority(startedReply,started);
            PeriodicPlan plan=new PeriodicPlan(now());
            while(allowed()&&lease.remaining(now())>0){
                // Renew B00's bounded per-slot wake lease, not an arbitrary shift or sample cap.
                if(wake.isHeld())wake.release();wake.acquire(420000L);
                while(allowed()&&plan.waitMs(now())>0&&lease.remaining(now())>0)
                    Thread.sleep(Math.max(1,Math.min(1000,Math.min(plan.waitMs(now()),lease.remaining(now())))));
                if(!allowed()||lease.remaining(now())==0)break;
                if(plan.missedWindow(now())){show("ข้ามรอบนี้: เลยเวลารับตำแหน่ง");plan.skipMissed(now());continue;}
                long checked=now();
                ProtectedTransport.Reply admitted;
                try{admitted=http.post("permit",token,session.toString());}
                catch(java.io.IOException e){show("ข้ามรอบนี้: เชื่อมต่อไม่ได้ จึงไม่ได้เก็บตำแหน่ง");plan.advance();continue;}
                if(!admitted.ok()){
                    if(admitted.retry()){show("ข้ามรอบนี้: ยังยืนยันเวลางานไม่ได้");plan.advance();continue;}
                    show("หยุดเก็บตำแหน่ง: สิทธิ์หรือช่วงเวลางานสิ้นสุด");break;
                }
                ProtectedWorkAuthority slotLease=authority(admitted,checked);lease=slotLease;
                long budget=Math.min(Math.min(plan.requestBudget(now()),slotLease.remaining(now())),slotLease.maxDelayMs);
                if(budget<=0){plan.advance();continue;}
                EphemeralFixQueue q=new EphemeralFixQueue(UUID.fromString(sid),new EphemeralFixQueue.Clock(){
                    public long utcMillis(){return System.currentTimeMillis();}
                    public long elapsedMillis(){return now();}
                },Math.min(60000,slotLease.remaining(now())),true);
                queue=q;
                LanFixSource fix=new LanFixSource(this,q,()->!allowed()||slotLease.remaining(now())==0);
                location=fix;
                try{
                    show("กำลังรับตำแหน่งในช่วงเวลางาน");
                    boolean fixed;
                    try{fixed=fix.acquire(budget);}catch(java.io.IOException e){fixed=false;}
                    if(fixed&&allowed()&&slotLease.remaining(now())>0)
                        show(deliver(http,token,q,slotLease)?"เซิร์ฟเวอร์ยืนยันตำแหน่งแล้ว":"รอบนี้ยังไม่ได้รับการยืนยันจากเซิร์ฟเวอร์");
                    else show("ข้ามรอบนี้: ไม่พบตำแหน่งที่ใช้ได้");
                }finally{fix.close();location=null;q.stop();queue=null;}
                plan.advance();
            }
        }catch(InterruptedException e){/* Explicit Stop; local collection already cancelled. */}
        catch(Exception e){if(!cancelled)show("หยุดเก็บตำแหน่ง: ยืนยันสถานะงานไม่ได้");}
        finally{
            http.close();wire=null;
            if(wake!=null&&wake.isHeld())wake.release();
            // Persist and reconcile Stop even after a lost Start/Stop response. No GPS leaves the RAM queue.
            if(startAttempted&&token!=null){
                Thread.interrupted();
                ProtectedTransport stop=new ProtectedTransport();
                try{stopConfirmed="confirmed".equals(lifecycle.reconcile(stop,true).status);}
                catch(Exception ignored){}finally{stop.close();}
            }
            boolean confirmed=stopConfirmed,startWasAttempted=startAttempted;
            main.post(()->{worker=null;working=false;
                if(startWasAttempted)controlUi.finishStop(confirmed);
                stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
            });
        }
    }
}
