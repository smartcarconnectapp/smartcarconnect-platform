package app.smartcarconnect.b09stagingdevice;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import org.json.JSONObject;
import java.time.Instant;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** Attended Staging only. No boot start, no disk location queue, no OS background permission. */
public final class VigoGpsService extends Service {
    private static final String STOP="app.smartcarconnect.b09stagingdevice.VIGO_STOP";
    private static final String CHANNEL="scc_vigo_gps";
    private static final int NOTE=940;
    private static final long INTERVAL=300_000L,MAX=1_200_000L;
    static volatile String message="ยังไม่ได้แชร์ · รอบทดสอบ Vigo ไม่เกิน 20 นาที";
    private static volatile boolean running;
    private volatile boolean cancelled;
    private volatile ProtectedTransport transport;
    private volatile Thread worker;
    static boolean active(){return running;}
    @Override public IBinder onBind(Intent i){return null;}
    @Override public int onStartCommand(Intent i,int flags,int startId){
        if(i==null||STOP.equals(i.getAction())){cancel();stopSelf();return START_NOT_STICKY;}
        if(running)return START_NOT_STICKY;
        if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){stopSelf();return START_NOT_STICKY;}
        NotificationManager manager=getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel(CHANNEL,"แชร์ตำแหน่ง Vigo (ทดสอบ)",NotificationManager.IMPORTANCE_LOW));
        NotificationChannel channel=manager.getNotificationChannel(CHANNEL);
        if(!manager.areNotificationsEnabled()||channel==null||channel.getImportance()==NotificationManager.IMPORTANCE_NONE){
            message="เปิดช่องแจ้งเตือนแชร์ตำแหน่งก่อนเริ่ม";stopSelf();return START_NOT_STICKY;
        }
        try{startForeground(NOTE,notice("กำลังตรวจสิทธิ์รอบทดสอบ"),ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException e){message="ยังเริ่มแชร์ไม่ได้";stopSelf();return START_NOT_STICKY;}
        running=true;message="กำลังตรวจสิทธิ์รอบทดสอบ";
        worker=new Thread(this::run,"scc-vigo-attended-gps");worker.start();
        return START_NOT_STICKY;
    }
    private Notification notice(String detail){
        PendingIntent stop=PendingIntent.getService(this,941,new Intent(this,VigoGpsService.class).setAction(STOP),PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,CHANNEL).setContentTitle("SmartCarConnect · Vigo Staging").setContentText(detail)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(new Notification.Action.Builder(null,"หยุดแชร์",stop).build()).build();
    }
    private void status(String detail){
        message=detail;
        if(!cancelled)getSystemService(NotificationManager.class).notify(NOTE,notice(detail));
    }
    private void cancel(){
        cancelled=true;
        ProtectedTransport t=transport;if(t!=null)t.close();
        Thread w=worker;if(w!=null)w.interrupt();
    }
    @Override public void onDestroy(){cancel();super.onDestroy();}
    private static long remaining(ProtectedTransport.Reply reply)throws Exception{
        if(reply.code!=200||!"sharing".equals(reply.data.optString("status")))return 0;
        long end=Instant.parse(reply.data.getString("endsAt")).toEpochMilli();
        long now=Instant.parse(reply.data.getString("serverNow")).toEpochMilli();
        return Math.min(MAX,Math.max(0,end-now));
    }
    private void run(){
        ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
        String credential=null;
        boolean mightBeOpen=false,confirmedStop=false;
        PowerManager.WakeLock wake=null;
        ProtectedTransport http=new ProtectedTransport();
        transport=http;
        try{
            synchronized(ProtectedDeviceVault.ACCESS_LOCK){credential=vault.readDurable();}
            if(DurableDeviceRenewal.prefix(credential)==null){status("ยังไม่ยืนยันโทรศัพท์ กรุณาเชื่อมจากหน้ารถก่อน");return;}
            // On uncertain previous Stop, reconcile before allowing any new capture.
            var prefs=getSharedPreferences("scc_vigo_pilot_control",MODE_PRIVATE);
            if(prefs.getBoolean("stopPending",false)){
                ProtectedTransport.Reply old=http.vigoGps(credential,new JSONObject().put("action","stop"));
                if(old.code==200&&"stopped".equals(old.data.optString("status")))prefs.edit().remove("stopPending").commit();
                else if(old.code==403&&"denied".equals(old.data.optString("status")))prefs.edit().remove("stopPending").commit();
                status("กลับไปตรวจสถานะรอบทดสอบจากหน้ารถก่อนเริ่มใหม่");return;
            }
            if(cancelled||!prefs.edit().putBoolean("stopPending",true).commit())return;
            mightBeOpen=true;
            long localStart=SystemClock.elapsedRealtime();
            long left=remaining(http.vigoGps(credential,new JSONObject().put("action","start").put("consent",true)));
            if(left==0){status("ยังไม่เปิดรอบแชร์ Vigo สำหรับโทรศัพท์เครื่องนี้");return;}
            long deadline=localStart+left,slot=SystemClock.elapsedRealtime();
            wake=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"SCC:VigoStagingPilot");
            wake.setReferenceCounted(false);
            boolean received=false;
            while(!cancelled&&SystemClock.elapsedRealtime()<deadline){
                long elapsed=SystemClock.elapsedRealtime();
                if(wake.isHeld())wake.release();
                wake.acquire(Math.min(360_000L,Math.max(1,deadline-elapsed)));
                while(!cancelled&&SystemClock.elapsedRealtime()<Math.min(slot,deadline))
                    Thread.sleep(Math.min(1000L,Math.max(1L,Math.min(slot,deadline)-SystemClock.elapsedRealtime())));
                if(cancelled||SystemClock.elapsedRealtime()>=deadline)break;
                long requested=SystemClock.elapsedRealtime();
                ProtectedTransport.Reply permit;
                try{permit=http.vigoGps(credential,new JSONObject().put("action","permit"));}
                catch(java.io.IOException offline){
                    if(cancelled)break;status("ยังไม่ได้รับตำแหน่งจากโทรศัพท์ · ตรวจอินเทอร์เน็ต");slot+=INTERVAL;continue;
                }
                long permitLeft=remaining(permit);
                if(permitLeft==0){if(permit.retry()){slot+=INTERVAL;continue;}status("สิทธิ์หรือรอบทดสอบสิ้นสุด");break;}
                deadline=Math.min(deadline,requested+permitLeft);
                if(cancelled||SystemClock.elapsedRealtime()>=deadline)break;
                Location fix=freshFix(Math.min(30_000L,deadline-SystemClock.elapsedRealtime()));
                if(!cancelled&&fix!=null&&SystemClock.elapsedRealtime()<deadline){
                    JSONObject point=new JSONObject().put("action","ingest").put("eventId",UUID.randomUUID().toString())
                      .put("occurredAt",Instant.ofEpochMilli(fix.getTime()).toString()).put("latitude",fix.getLatitude())
                      .put("longitude",fix.getLongitude()).put("accuracyMeters",fix.getAccuracy());
                    try{
                        ProtectedTransport.Reply ack=http.vigoGps(credential,point);
                        String state=ack.data.optString("status");
                        received=ack.code==200&&("accepted".equals(state)||"duplicate".equals(state));
                        if(ack.code==401||ack.code==403)break;
                    }catch(java.io.IOException offline){received=false;}
                }else received=false;
                if(!cancelled)status(received?"เซิร์ฟเวอร์ได้รับพิกัดแล้ว":"ยังไม่ได้รับตำแหน่งจากโทรศัพท์");
                slot=Math.max(slot+INTERVAL,SystemClock.elapsedRealtime()+270_000L);
            }
        }catch(InterruptedException ignored){}
        catch(Exception e){if(!cancelled)status("ยังยืนยันการส่งตำแหน่งไม่ได้");}
        finally{
            http.close();transport=null;
            if(wake!=null&&wake.isHeld())wake.release();
            Thread.interrupted();
            if(mightBeOpen&&credential!=null){
                ProtectedTransport stop=new ProtectedTransport();
                try{
                    ProtectedTransport.Reply r=stop.vigoGps(credential,new JSONObject().put("action","stop"));
                    confirmedStop=r.code==200&&"stopped".equals(r.data.optString("status"));
                    if(confirmedStop||(r.code==403&&"denied".equals(r.data.optString("status"))))
                        getSharedPreferences("scc_vigo_pilot_control",MODE_PRIVATE).edit().remove("stopPending").commit();
                }catch(Exception ignored){}finally{stop.close();}
            }
            if(mightBeOpen)message=confirmedStop?"หยุดแชร์แล้ว":"หยุดเก็บพิกัดบนเครื่องแล้ว · ยังไม่ยืนยันการหยุดจากเซิร์ฟเวอร์";
            running=false;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
        }
    }
    private Location freshFix(long wait)throws InterruptedException{
        if(wait<=0||cancelled)return null;
        LocationManager lm=getSystemService(LocationManager.class);
        if(lm==null||!lm.isProviderEnabled(LocationManager.GPS_PROVIDER))return null;
        CountDownLatch latch=new CountDownLatch(1);
        AtomicReference<Location> out=new AtomicReference<>();
        long beginning=SystemClock.elapsedRealtimeNanos();
        LocationListener listener=new LocationListener(){
            @Override public void onLocationChanged(Location x){
                if(!cancelled&&x.getElapsedRealtimeNanos()>=beginning&&x.hasAccuracy()&&out.compareAndSet(null,x))latch.countDown();
            }
            @Override public void onStatusChanged(String provider,int status,android.os.Bundle extras){}
            @Override public void onProviderEnabled(String provider){}
            @Override public void onProviderDisabled(String provider){latch.countDown();}
        };
        try{
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,Looper.getMainLooper());
            latch.await(wait,TimeUnit.MILLISECONDS);return cancelled?null:out.get();
        }catch(SecurityException ignored){return null;}
        finally{lm.removeUpdates(listener);}
    }
}
