package app.smartcarconnect.releasebridge;

import android.Manifest;
import android.app.Activity;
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
import android.os.Build;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import org.json.JSONObject;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** Host app calls begin only from an explicit on-screen consent action. No boot/background restart. */
public final class PersonalLocationService extends Service {
    private static final String CHANNEL="scc_personal_location", STOP="app.smartcarconnect.releasebridge.STOP_PERSONAL";
    private static final String PREFS="scc_personal_stop_v1", PENDING="pendingStop";
    private static final int NOTE=945;
    private static final long INTERVAL=300_000L;
    private static volatile boolean active;
    private static volatile String activeScope;
    private volatile boolean cancelled;
    private volatile Thread worker;
    private volatile ProtectedTransport wire;
    private static final String[] SCOPE={"shareId","vehicleId","periodId","scopeId"};

    public static boolean beginAfterUserConsent(Activity a,String vehicleId,String periodId,String scopeId){
        if(a.isFinishing()||!PersonalLocationLease.uuid(vehicleId)||!PersonalLocationLease.uuid(periodId)||!PersonalLocationLease.uuid(scopeId)||
           !a.hasWindowFocus()||a.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED||
           (Build.VERSION.SDK_INT>=33&&a.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED))
           return false;
        try {
            a.startForegroundService(new Intent(a,PersonalLocationService.class).putExtra("shareId",UUID.randomUUID().toString())
                .putExtra("vehicleId",vehicleId).putExtra("periodId",periodId).putExtra("scopeId",scopeId));
            return true;
        }catch(RuntimeException e){return false;}
    }
    public static boolean isSharing(){return active;}
    public static boolean isSharingFor(String vehicle,String period,String garage){return active&&(vehicle+":"+period+":"+garage).equals(activeScope);}
    public static void stopFromApp(Activity a){a.stopService(new Intent(a,PersonalLocationService.class));}
    @Override public IBinder onBind(Intent i){return null;}
    @Override public int onStartCommand(Intent i,int flags,int startId){
        if(i==null||STOP.equals(i.getAction())){cancel();stopSelf();return START_NOT_STICKY;}
        if(active)return START_NOT_STICKY;
        JSONObject selection=new JSONObject();
        try{
            for(String key:SCOPE){String v=i.getStringExtra(key);if(!PersonalLocationLease.uuid(v)){stopSelf();return START_NOT_STICKY;}selection.put(key,v);}
        }catch(Exception bad){stopSelf();return START_NOT_STICKY;}
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL,"แชร์ตำแหน่งรถส่วนตัว",NotificationManager.IMPORTANCE_LOW));
        NotificationChannel channel=nm.getNotificationChannel(CHANNEL);
        if(!nm.areNotificationsEnabled()||channel==null||channel.getImportance()==NotificationManager.IMPORTANCE_NONE||!permission()){stopSelf();return START_NOT_STICKY;}
        try{startForeground(NOTE,notice("กำลังตรวจสิทธิ์ก่อนแชร์ตำแหน่ง"),ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException bad){stopSelf();return START_NOT_STICKY;}
        activeScope=selection.optString("vehicleId")+":"+selection.optString("periodId")+":"+selection.optString("scopeId");
        active=true;
        worker=new Thread(()->run(selection),"scc-personal-location");worker.start();
        return START_NOT_STICKY;
    }
    private boolean permission(){return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private Notification notice(String msg){
        PendingIntent stop=PendingIntent.getService(this,946,new Intent(this,PersonalLocationService.class).setAction(STOP),PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,CHANNEL).setContentTitle("SmartCarConnect").setContentText(msg)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(new Notification.Action.Builder(null,"หยุดแชร์",stop).build()).build();
    }
    private void status(String msg){if(!cancelled)getSystemService(NotificationManager.class).notify(NOTE,notice(msg));}
    private void cancel(){cancelled=true;ProtectedTransport t=wire;if(t!=null)t.close();Thread w=worker;if(w!=null)w.interrupt();}
    @Override public void onDestroy(){cancel();super.onDestroy();}
    private static JSONObject action(JSONObject s,String a)throws Exception{
        JSONObject p=new JSONObject();for(String k:SCOPE){String value=s.getString(k);if(!PersonalLocationLease.uuid(value))throw new IllegalArgumentException("Invalid scope");p.put(k,value);}return p.put("action",a);
    }
    private String credential()throws Exception{
        synchronized(ProtectedDeviceVault.ACCESS_LOCK){String c=new ProtectedDeviceVault(this).readDurable();return DurableDeviceRenewal.prefix(c)!=null?c:null;}
    }
    private boolean reconcile(ProtectedTransport t,String token,JSONObject s)throws Exception{
        if(!s.optString("devicePrefix").equals(DurableDeviceRenewal.prefix(token)))return false;
        ProtectedTransport.Reply r=t.personalGps(token,action(s,"stop"));
        // Valid handset credential was attached; server denies a no-longer-authorized share, or confirms Stop.
        return (r.ok()&&"stopped".equals(r.data.optString("sharingState")))||(r.code==403&&"denied".equals(r.data.optString("status")));
    }
    private static long left(ProtectedTransport.Reply r){
        return PersonalLocationLease.remaining(r.code,r.data.optString("sharingState"),r.data.optString("endsAt"),r.data.optString("serverNow"));
    }
    private void run(JSONObject selected){
        var prefs=getSharedPreferences(PREFS,MODE_PRIVATE);
        boolean pendingThisRun=false;
        PowerManager.WakeLock wake=null;
        ProtectedTransport http=new ProtectedTransport();wire=http;
        try{
            String token;
            synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
                if(!vault.maintainDurable(http,System.currentTimeMillis()))return;
                token=vault.readDurable();
            }
            if(token==null){status("ยังไม่ได้เชื่อมโทรศัพท์");return;}
            String prior=prefs.getString(PENDING,null);
            if(prior!=null){
                if(!reconcile(http,token,new JSONObject(prior))||!prefs.edit().remove(PENDING).commit()){status("ยังยืนยันการหยุดรอบเดิมไม่ได้");return;}
            }
            selected.put("devicePrefix",DurableDeviceRenewal.prefix(token));
            if(cancelled||!permission()||!prefs.edit().putString(PENDING,selected.toString()).commit())return;
            pendingThisRun=true;
            long sent=SystemClock.elapsedRealtime();
            long remaining=left(http.personalGps(token,action(selected,"start").put("consent",true).put("permission",true)));
            if(remaining<=0)return;
            long deadline=sent+remaining,next=SystemClock.elapsedRealtime();
            wake=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"SCC:PersonalLocation");
            wake.setReferenceCounted(false);
            while(!cancelled&&permission()&&SystemClock.elapsedRealtime()<deadline){
                if(wake.isHeld())wake.release();
                wake.acquire(Math.min(330_000L,Math.max(1,deadline-SystemClock.elapsedRealtime())));
                while(!cancelled&&SystemClock.elapsedRealtime()<Math.min(deadline,next))
                    Thread.sleep(Math.min(1000L,Math.max(1L,Math.min(deadline,next)-SystemClock.elapsedRealtime())));
                if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)break;
                boolean accepted=false; long began=SystemClock.elapsedRealtime(); token=credential(); if(token==null)break;
                try{
                    ProtectedTransport.Reply permit=http.personalGps(token,action(selected,"permit"));
                    if(left(permit)==0){
                        if(permit.retry()){status("ยังไม่ได้รับตำแหน่งใหม่");next=Math.max(next+INTERVAL,began+INTERVAL);continue;}
                        break;
                    }
                    deadline=Math.min(deadline,began+left(permit));
                    long fixBudget=Math.min(27_000L,deadline-SystemClock.elapsedRealtime());
                    Location fix=freshFix(fixBudget);
                    if(!cancelled&&permission()&&fix!=null&&SystemClock.elapsedRealtime()<deadline){
                        JSONObject packet=action(selected,"ingest").put("eventId",UUID.randomUUID().toString())
                            .put("occurredAt",PersonalLocationLease.timestamp(fix.getTime())).put("latitude",fix.getLatitude())
                            .put("longitude",fix.getLongitude()).put("accuracyMeters",fix.getAccuracy());
                        ProtectedTransport.Reply receipt=http.personalGps(token,packet);
                        if(receipt.code==401||receipt.code==403)break;
                        accepted=receipt.ok();
                    }
                }catch(java.io.IOException noNetwork){if(cancelled)break;}
                if(!cancelled)status(accepted?"ระบบได้รับตำแหน่งแล้ว":"ยังไม่ได้รับตำแหน่งใหม่");
                next=Math.max(next+INTERVAL,began+INTERVAL);
            }
        }catch(InterruptedException ignored){}
        catch(Exception failed){if(!cancelled)status("ยังไม่สามารถแชร์ตำแหน่งได้");}
        finally{
            http.close();wire=null;
            if(wake!=null&&wake.isHeld())wake.release();
            Thread.interrupted();
            if(pendingThisRun){
                ProtectedTransport closer=new ProtectedTransport();
                try{String token=credential();if(token!=null&&reconcile(closer,token,selected))prefs.edit().remove(PENDING).commit();}
                catch(Exception ignored){}finally{closer.close();}
            }
            activeScope=null;active=false;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
        }
    }
    private Location freshFix(long wait)throws InterruptedException{
        if(wait<=0||cancelled||!permission())return null;
        LocationManager lm=getSystemService(LocationManager.class);
        if(lm==null||!lm.isProviderEnabled(LocationManager.GPS_PROVIDER))return null;
        CountDownLatch latch=new CountDownLatch(1);
        AtomicReference<Location> fix=new AtomicReference<>();
        long begin=SystemClock.elapsedRealtimeNanos();
        LocationListener listener=new LocationListener(){
            @Override public void onLocationChanged(Location l){
                if(!cancelled&&l.getElapsedRealtimeNanos()>=begin&&l.hasAccuracy()&&fix.compareAndSet(null,l))latch.countDown();
            }
            @Override public void onStatusChanged(String provider,int status,android.os.Bundle extras){}
            @Override public void onProviderEnabled(String provider){}
            @Override public void onProviderDisabled(String provider){latch.countDown();}
        };
        try{lm.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,Looper.getMainLooper());latch.await(wait,TimeUnit.MILLISECONDS);return cancelled?null:fix.get();}
        catch(SecurityException refused){return null;}
        finally{lm.removeUpdates(listener);}
    }
}
