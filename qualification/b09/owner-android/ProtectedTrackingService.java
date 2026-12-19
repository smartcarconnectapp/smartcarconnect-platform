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
    private long deliveryAnchor=-1L;
    private boolean deliveryMissing;
    private final Runnable healthCheck=new Runnable(){public void run(){
        if(!working||cancelled||deliveryAnchor<0)return;
        boolean missing=now()-deliveryAnchor>=300_000L;
        if(missing!=deliveryMissing){
            deliveryMissing=missing;
            getSystemService(NotificationManager.class).notify(891,notice());
            if(missing)postDeliveryAlert();else clearDeliveryAlert();
        }
        main.postDelayed(this,1000L);
    }};
    private static final String CHANNEL="b01_work_location",HEALTH_CHANNEL="b09_location_delivery";
    private static final int DELIVERY_ALERT=892;
    private void postDeliveryAlert(){
        NotificationManager manager=getSystemService(NotificationManager.class);
        if(manager==null||!manager.areNotificationsEnabled()||!working||cancelled)return;
        manager.createNotificationChannel(new NotificationChannel(HEALTH_CHANNEL,"ปัญหาการส่งตำแหน่ง",NotificationManager.IMPORTANCE_DEFAULT));
        Intent stop=new Intent(this,ProtectedTrackingService.class).setAction(STOP);
        PendingIntent cancel=PendingIntent.getService(this,92,stop,PendingIntent.FLAG_IMMUTABLE);
        manager.notify(DELIVERY_ALERT,new Notification.Builder(this,HEALTH_CHANNEL)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("SmartCarConnect")
            .setContentText("ยังไม่ได้รับตำแหน่งจากโทรศัพท์").setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(false)
            .addAction(new Notification.Action.Builder(null,"หยุดแชร์",cancel).build()).build());
    }
    private void clearDeliveryAlert(){
        NotificationManager manager=getSystemService(NotificationManager.class);
        if(manager!=null)manager.cancel(DELIVERY_ALERT);
    }
    static volatile String status="หยุดงาน",lastConfirmed="";
    static volatile boolean working;
    static volatile String acknowledgedOwnerStart="";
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
            .setContentTitle("SmartCarConnect: GPS เวลางาน").setContentText(deliveryMissing?"ยังไม่ได้รับตำแหน่งจากโทรศัพท์":status).setContentIntent(content)
            .setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(new Notification.Action.Builder(null,"หยุดงาน",cancel).build()).build();
    }
    private void show(String s){status=s;if(!cancelled)main.post(()->{
        if(working&&!cancelled)getSystemService(NotificationManager.class).notify(891,notice());
    });}
    @Override public int onStartCommand(Intent intent,int flags,int id){
        if(intent==null||STOP.equals(intent.getAction())){cancelNow();if(worker==null)stopSelf();return START_NOT_STICKY;}
        if(!START.equals(intent.getAction())||working)return START_NOT_STICKY;
        final String request=intent.getStringExtra("ownerSwitchRequest");
        if(!AccountPhoneHandoff.isTrial(request)){stopSelf();return START_NOT_STICKY;}
        deliveryAnchor=-1L;deliveryMissing=false;
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL,"ตำแหน่งเฉพาะเวลางาน",NotificationManager.IMPORTANCE_LOW));
        if(!permitted(this)){status="ไม่ได้เริ่มงาน: ตรวจสิทธิ์ตำแหน่งและการแจ้งเตือน";stopSelf();return START_NOT_STICKY;}
        controlUi.beginWork();
        acknowledgedOwnerStart="";
        cancelled=false;working=true;status="กำลังขออนุญาตเริ่มงาน";
        try{startForeground(891,notice(),android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException e){working=false;status="ไม่ได้เริ่มงาน: เปิดบริการ GPS ไม่สำเร็จ";stopSelf();return START_NOT_STICKY;}
        worker=new Thread(()->run(request),"scc-b09-owner-location");worker.start();
        return START_NOT_STICKY;
    }
    private void cancelNow(){
        cancelled=true;
        main.removeCallbacks(healthCheck);deliveryMissing=false;clearDeliveryAlert();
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
                    if(!r.data.optBoolean("replayed")){
                        try {
                            long age=Instant.parse(lastConfirmed).toEpochMilli()-Instant.parse(original.getString("occurredAt")).toEpochMilli();
                            if(age>=0&&age<=30_000){
                                final long captureEstimate=began-age;
                                main.post(()->{if(working&&!cancelled)deliveryAnchor=Math.max(deliveryAnchor,captureEstimate);});
                            }
                        }catch(Exception ignored){}
                    }
                    return true;
                }
                if(!r.retry())return false;
            }catch(java.io.IOException e1){if(!allowed())return false;}
            if(lease.remaining(now())<=delay)return false;
            Thread.sleep(delay);
        }
        return false;
    }
    private void run(String request){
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
                .put("controlRevision",control.rev).put("permission",true).put("consent",true).put("requestId",request).toString());
            ProtectedWorkAuthority lease=authority(startedReply,started);
            main.post(()->{
                if(!working||cancelled)return;
                if(AccountPhoneHandoff.isTrial(request))acknowledgedOwnerStart=request;
                deliveryAnchor=started;main.removeCallbacks(healthCheck);healthCheck.run();
            });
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
            main.post(()->{worker=null;working=false;main.removeCallbacks(healthCheck);deliveryMissing=false;clearDeliveryAlert();
                if(startWasAttempted)controlUi.finishStop(confirmed);
                stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
            });
        }
    }
}
