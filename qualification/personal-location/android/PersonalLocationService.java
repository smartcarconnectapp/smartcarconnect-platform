package app.smartcarconnect.releasebridge;

import android.Manifest;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.Context;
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
    private static final String COMPANY_CHANNEL="scc_company_location",GUEST_CHANNEL="scc_guest_location";
    private static final String PREFS="scc_personal_stop_v1", PENDING="pendingStop";
    private static final int NOTE=945, DELIVERY_NOTE=947;
    private static final String DELIVERY_CHANNEL="scc_personal_delivery_health";
    private static final long INTERVAL=300_000L;
    private static volatile boolean active;
    private static volatile String activeScope,confirmedScope;
    private static volatile PersonalStopReceipt lastStop;
    private volatile boolean cancelled;
    private String workChannel=CHANNEL;
    private volatile Thread worker;
    private volatile ProtectedTransport wire;
    private static final String[] SCOPE={"shareId","vehicleId","periodId","scopeId"};

    static boolean beginAfterUserConsent(Activity a,PhoneLocationKind kind,String vehicleId,String periodId,String scopeId,GuestLocationAudience guest,boolean routeWatch){
        if(kind==null||active||a.isFinishing()||!PersonalLocationLease.uuid(vehicleId)||!PersonalLocationLease.uuid(periodId)||!PersonalLocationLease.uuid(scopeId)||
           !a.hasWindowFocus()||a.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED||
           (Build.VERSION.SDK_INT>=33&&a.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED))
           return false;
        if(kind==PhoneLocationKind.PERSONAL_GUEST?(guest==null||!guest.availableFor(vehicleId,periodId,scopeId,SystemClock.elapsedRealtime())):guest!=null)
            return false;
        try {
            Intent start=new Intent(a,PersonalLocationService.class).putExtra("shareId",UUID.randomUUID().toString())
                .putExtra("vehicleId",vehicleId).putExtra("periodId",periodId).putExtra("scopeId",scopeId);
            if(kind!=PhoneLocationKind.PERSONAL)start.putExtra(PhoneLocationKind.JOURNAL_FIELD,kind.name());
            if(guest!=null)start.putExtra("audienceOwnerId",guest.ownerId).putExtra("audienceCheckedElapsed",guest.checkedElapsed());
            if(routeWatch)start.putExtra("routeWatch",true);
            a.startForegroundService(start);
            return true;
        }catch(RuntimeException e){return false;}
    }
    public static boolean isSharing(){return active;}
    static boolean isSharingFor(PhoneLocationKind kind,String vehicle,String period,String scope){return active&&kind.scopeKey(vehicle,period,scope).equals(activeScope);}
    static boolean confirmedFor(PhoneLocationKind kind,String vehicle,String period,String scope){return active&&kind.scopeKey(vehicle,period,scope).equals(confirmedScope);}
    static boolean stopFromApp(Activity a,PhoneLocationKind kind,String vehicle,String period,String scope){
        if(!isSharingFor(kind,vehicle,period,scope))return false;
        return a.stopService(new Intent(a,PersonalLocationService.class));
    }
    static boolean hasRecentConfirmedStop(PhoneLocationKind kind,String vehicle,String period,String scope){
        PersonalStopReceipt receipt=lastStop;
        return receipt!=null&&!isSharingFor(kind,vehicle,period,scope)&&
            receipt.matches(kind.scopeKey(vehicle,period,scope),SystemClock.elapsedRealtime());
    }
    private static boolean rememberStop(PhoneLocationKind kind,JSONObject selection,ProtectedTransport.Reply reply){
        lastStop=PersonalStopReceipt.accept(kind.scopeKey(selection.optString("vehicleId"),selection.optString("periodId"),
            selection.optString("scopeId")),reply.code,reply.data.optString("status"),reply.data.optString("sharingState"),
            SystemClock.elapsedRealtime());
        return lastStop!=null;
    }
    /** Read-only disclosure, on the caller's worker. No location service or permission starts here. */
    static GuestLocationAudience queryGuestAudience(Context context,String vehicle,String period,String invitation){
        if(!PersonalLocationLease.uuid(vehicle)||!PersonalLocationLease.uuid(period)||!PersonalLocationLease.uuid(invitation))return null;
        ProtectedTransport http=new ProtectedTransport();
        try{
            String token;
            synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                token=new ProtectedDeviceVault(context).readDurable();
            }
            if(DurableDeviceRenewal.prefix(token)==null)return null;
            JSONObject request=new JSONObject().put("shareId",UUID.randomUUID().toString()).put("vehicleId",vehicle)
                .put("periodId",period).put("scopeId",invitation).put("action","audience");
            ProtectedTransport.Reply receipt=http.phoneGps(PhoneLocationKind.PERSONAL_GUEST,token,request);
            return GuestLocationAudience.parse(receipt.code,receipt.data.optString("status"),
                receipt.data.opt("ownerLabel"),receipt.data.opt("audienceOwnerId"),vehicle,period,invitation,SystemClock.elapsedRealtime());
        }catch(Exception unavailable){return null;}
        finally{http.close();}
    }
    enum StopRecovery { NO_MATCH, PENDING, CONFIRMED }
    private static boolean matchesPendingStop(JSONObject journal,PhoneLocationKind kind,String vehicle,String period,String scope){
        return PhoneLocationKind.matchesStopJournal(kind,journal.has(PhoneLocationKind.JOURNAL_FIELD),
            journal.opt(PhoneLocationKind.JOURNAL_FIELD),journal.optString("shareId"),vehicle,period,scope,
            journal.optString("vehicleId"),journal.optString("periodId"),journal.optString("scopeId"));
    }
    static boolean hasPendingStopFor(Context context,PhoneLocationKind kind,String vehicle,String period,String scope){
        try{
            String raw=context.getSharedPreferences(PREFS,MODE_PRIVATE).getString(PENDING,null);
            return raw!=null&&matchesPendingStop(new JSONObject(raw),kind,vehicle,period,scope);
        }catch(Exception malformed){return false;}
    }
    /** Only called from an explicit Stop confirmation. No foreground service, GPS, Start, or permit. */
    static StopRecovery recoverPendingStop(Context context,PhoneLocationKind kind,String vehicle,String period,String scope){
        synchronized(ProtectedDeviceVault.ACCESS_LOCK){
            if(active)return StopRecovery.PENDING;
            var prefs=context.getSharedPreferences(PREFS,MODE_PRIVATE);
            ProtectedTransport http=new ProtectedTransport();
            try{
                String saved=prefs.getString(PENDING,null);
                if(saved==null)return StopRecovery.NO_MATCH;
                JSONObject journal=new JSONObject(saved);
                if(!matchesPendingStop(journal,kind,vehicle,period,scope))return StopRecovery.NO_MATCH;
                String token=new ProtectedDeviceVault(context).readDurable(),prefix=DurableDeviceRenewal.prefix(token);
                if(prefix==null||!prefix.equals(journal.optString("devicePrefix")))return StopRecovery.PENDING;
                ProtectedTransport.Reply reply=http.phoneGps(kind,token,action(journal,"stop"));
                if(!PhoneLocationKind.confirmedStop(reply.code,reply.data.optString("status"),reply.data.optString("sharingState")))
                    return StopRecovery.PENDING; // denial or no network isn't an acknowledgement
                if(!saved.equals(prefs.getString(PENDING,null))||!prefs.edit().remove(PENDING).commit())return StopRecovery.PENDING;
                rememberStop(kind,journal,reply);
                return StopRecovery.CONFIRMED;
            }catch(Exception unavailable){return StopRecovery.PENDING;}
            finally{http.close();}
        }
    }
    @Override public IBinder onBind(Intent i){return null;}
    @Override public int onStartCommand(Intent i,int flags,int startId){
        if(i==null||STOP.equals(i.getAction())){cancel();stopSelf();return START_NOT_STICKY;}
        if(active)return START_NOT_STICKY;
        JSONObject selection=new JSONObject();
        final PhoneLocationKind kind;
        final String audienceOwnerId;
        final boolean routeWatch=i.getBooleanExtra("routeWatch",false);
        try{
            kind=PhoneLocationKind.fromJournal(i.hasExtra(PhoneLocationKind.JOURNAL_FIELD),i.getStringExtra(PhoneLocationKind.JOURNAL_FIELD));
            audienceOwnerId=i.getStringExtra("audienceOwnerId");
            if(kind==PhoneLocationKind.PERSONAL_GUEST){
                if(!PersonalLocationLease.uuid(audienceOwnerId)||!GuestLocationAudience.fresh(i.getLongExtra("audienceCheckedElapsed",-1L),SystemClock.elapsedRealtime())){
                    stopSelf();return START_NOT_STICKY;
                }
            }else if(i.hasExtra("audienceOwnerId")||i.hasExtra("audienceCheckedElapsed")){stopSelf();return START_NOT_STICKY;}
            if(kind!=PhoneLocationKind.PERSONAL)selection.put(PhoneLocationKind.JOURNAL_FIELD,kind.name());
            for(String key:SCOPE){String v=i.getStringExtra(key);if(!PersonalLocationLease.uuid(v)){stopSelf();return START_NOT_STICKY;}selection.put(key,v);}
        }catch(Exception bad){stopSelf();return START_NOT_STICKY;}
        NotificationManager nm=getSystemService(NotificationManager.class);
        workChannel=kind==PhoneLocationKind.COMPANY?COMPANY_CHANNEL:kind==PhoneLocationKind.PERSONAL_GUEST?GUEST_CHANNEL:CHANNEL;
        String channelLabel=kind==PhoneLocationKind.COMPANY?"แชร์ตำแหน่งรถบริษัท":
            kind==PhoneLocationKind.PERSONAL_GUEST?"แชร์ตำแหน่งรถที่ได้รับอนุญาต":"แชร์ตำแหน่งรถส่วนตัว";
        nm.createNotificationChannel(new NotificationChannel(workChannel,channelLabel,NotificationManager.IMPORTANCE_LOW));
        NotificationChannel channel=nm.getNotificationChannel(workChannel);
        if(!nm.areNotificationsEnabled()||channel==null||channel.getImportance()==NotificationManager.IMPORTANCE_NONE||!permission()){stopSelf();return START_NOT_STICKY;}
        try{startForeground(NOTE,notice("กำลังตรวจสิทธิ์ก่อนแชร์ตำแหน่ง"),ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException bad){stopSelf();return START_NOT_STICKY;}
        lastStop=null;
        activeScope=kind.scopeKey(selection.optString("vehicleId"),selection.optString("periodId"),selection.optString("scopeId"));
        active=true;
        worker=new Thread(()->run(kind,selection,audienceOwnerId,routeWatch),"scc-phone-location");worker.start();
        return START_NOT_STICKY;
    }
    private boolean permission(){return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private Notification notice(String msg){
        PendingIntent stop=PendingIntent.getService(this,946,new Intent(this,PersonalLocationService.class).setAction(STOP),PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,workChannel).setContentTitle("SmartCarConnect").setContentText(msg)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(new Notification.Action.Builder(null,"หยุดแชร์",stop).build()).build();
    }
    private void status(String msg){if(!cancelled)getSystemService(NotificationManager.class).notify(NOTE,notice(msg));}
    private void deliveryWarning(DeliveryHealth health){
        if(cancelled||!health.warnOnce(SystemClock.elapsedRealtime()))return;
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(DELIVERY_CHANNEL,"การแจ้งเตือนส่งตำแหน่ง",NotificationManager.IMPORTANCE_HIGH));
        nm.notify(DELIVERY_NOTE,new Notification.Builder(this,DELIVERY_CHANNEL).setContentTitle("SmartCarConnect")
            .setContentText("ยังไม่ได้รับตำแหน่งจากโทรศัพท์").setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setOnlyAlertOnce(true).build());
    }
    private void clearDeliveryWarning(){getSystemService(NotificationManager.class).cancel(DELIVERY_NOTE);}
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
        PhoneLocationKind priorKind=PhoneLocationKind.fromJournal(s.has(PhoneLocationKind.JOURNAL_FIELD),s.opt(PhoneLocationKind.JOURNAL_FIELD));
        ProtectedTransport.Reply r=t.phoneGps(priorKind,token,action(s,"stop"));
        // Valid handset credential was attached; server denies a no-longer-authorized share, or confirms Stop.
        return rememberStop(priorKind,s,r)||(r.code==403&&"denied".equals(r.data.optString("status")));
    }
    private static long left(ProtectedTransport.Reply r){
        return PersonalLocationLease.remaining(r.code,r.data.optString("sharingState"),r.data.optString("endsAt"),r.data.optString("serverNow"));
    }
    private void run(PhoneLocationKind kind,JSONObject selected,String audienceOwnerId,boolean routeWatch){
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
            JSONObject start=action(selected,"start").put("consent",true).put("permission",true);
            if(kind==PhoneLocationKind.PERSONAL_GUEST)start.put("audienceOwnerId",audienceOwnerId);
            if(routeWatch)start.put("watchPolicy","OWNER_WATCH_V1");
            long remaining=left(http.phoneGps(kind,token,start));
            if(remaining<=0)return;
            confirmedScope=activeScope;
            long deadline=sent+remaining,next=SystemClock.elapsedRealtime();
            DeliveryHealth health=new DeliveryHealth(next);
            boolean motionPaused=false;
            wake=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"SCC:PersonalLocation");
            wake.setReferenceCounted(false);
            while(!cancelled&&permission()&&SystemClock.elapsedRealtime()<deadline){
                if(wake.isHeld())wake.release();
                wake.acquire(Math.min(330_000L,Math.max(1,deadline-SystemClock.elapsedRealtime())));
                while(!cancelled&&SystemClock.elapsedRealtime()<Math.min(deadline,next))
                    { if(!motionPaused)deliveryWarning(health); Thread.sleep(Math.min(1000L,Math.max(1L,Math.min(deadline,next)-SystemClock.elapsedRealtime()))); }
                if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)break;
                boolean accepted=false; long began=SystemClock.elapsedRealtime(); token=credential(); if(token==null)break;
                try{
                    ProtectedTransport.Reply permit=http.phoneGps(kind,token,action(selected,"permit"));
                    if(left(permit)==0){
                        if(permit.retry()){if(!motionPaused)deliveryWarning(health);next=Math.max(next+INTERVAL,began+INTERVAL);continue;}
                        break;
                    }
                    deadline=Math.min(deadline,began+left(permit));
                    long fixBudget=Math.min(27_000L,deadline-SystemClock.elapsedRealtime());
                    Location fix=freshFix(fixBudget);
                    // One existing GNSS sample. Use speed locally only, never retain or transmit it.
                    RouteWatchMotion.Decision motion=RouteWatchMotion.Decision.UNKNOWN;
                    if(routeWatch&&fix!=null){
                        boolean mock=Build.VERSION.SDK_INT>=31?fix.isMock():fix.isFromMockProvider();
                        motion=RouteWatchMotion.assess(mock,fix.hasSpeed(),fix.hasSpeedAccuracy(),
                            fix.getSpeed(),fix.getSpeedAccuracyMetersPerSecond());
                    }
                    if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)break;
                    if(routeWatch&&motion==RouteWatchMotion.Decision.STATIONARY){
                        motionPaused=true;
                        health.pauseForStationary(SystemClock.elapsedRealtime());
                        clearDeliveryWarning();
                        status("พักการส่งตำแหน่งขณะรถหยุด");
                    }else if(motionPaused){
                        motionPaused=false;
                        health.pauseForStationary(SystemClock.elapsedRealtime());
                    }
                    if(fix!=null&&RouteWatchMotion.maySend(routeWatch,motion)){
                        JSONObject packet=action(selected,"ingest").put("eventId",UUID.randomUUID().toString())
                            .put("occurredAt",PersonalLocationLease.timestamp(fix.getTime())).put("latitude",fix.getLatitude())
                            .put("longitude",fix.getLongitude()).put("accuracyMeters",fix.getAccuracy());
                        ProtectedTransport.Reply receipt=http.phoneGps(kind,token,packet);
                        if(receipt.code==401||receipt.code==403)break;
                        accepted=receipt.ok()&&"ready".equals(receipt.data.optString("status"))&&receipt.data.opt("replayed") instanceof Boolean;
                    }
                }catch(java.io.IOException noNetwork){if(cancelled)break;}
                if(!cancelled&&accepted){health.acknowledge(SystemClock.elapsedRealtime()); clearDeliveryWarning(); status("ระบบได้รับตำแหน่งแล้ว");}
                else if(!cancelled&&!motionPaused)deliveryWarning(health);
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
            clearDeliveryWarning();confirmedScope=null;activeScope=null;active=false;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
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
