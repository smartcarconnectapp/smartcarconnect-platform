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
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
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
    private static final String DELIVERY_CHANNEL="scc_personal_delivery_health_safe";
    private static final class ConnectivityWake extends ConnectivityManager.NetworkCallback {
        long generation;
        private Network validated;
        synchronized boolean online(){return validated!=null;}
        @Override public synchronized void onCapabilitiesChanged(Network net,NetworkCapabilities caps){
            if(caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)){
                if(!net.equals(validated)){validated=net;generation++;notifyAll();}
            }else if(net.equals(validated))validated=null;
        }
        @Override public synchronized void onLost(Network net){if(net.equals(validated))validated=null;}
    }
    private static volatile boolean active;
    private static volatile String activeScope,confirmedScope,activeShareId;
    private static volatile boolean waitingForNetwork;
    private static final String RESUME="confirmedResume", EXPLICIT_STOP="explicitStopShare";
    private static final Object RESUME_LOCK=new Object();
    private static long stopEpoch;

    private static int boot(Context context){
        try{return android.provider.Settings.Global.getInt(context.getContentResolver(),android.provider.Settings.Global.BOOT_COUNT,-1);}
        catch(RuntimeException unavailable){return -1;}
    }
    private static boolean invalidateResume(Context context){
        synchronized(RESUME_LOCK){
            stopEpoch++;
            return context.getSharedPreferences(PREFS,MODE_PRIVATE).edit().remove(RESUME).commit();
        }
    }
    private boolean saveResume(android.content.SharedPreferences prefs,JSONObject selected,boolean watch,long deadline,long epoch,long nextFixDue)throws Exception{
        int boot=boot(this);
        synchronized(RESUME_LOCK){
            return boot>=0&&!cancelled&&epoch==stopEpoch&&prefs.edit().putString(RESUME,new JSONObject()
                .put("shareId",selected.getString("shareId")).put("boot",boot).put("deadline",deadline)
                .put("watch",watch).put("nextFixDue",nextFixDue).toString()).commit();
        }
    }
    static boolean waitingForNetworkFor(PhoneLocationKind kind,String vehicle,String period,String scope){
        return waitingForNetwork&&isSharingFor(kind,vehicle,period,scope)&&!confirmedFor(kind,vehicle,period,scope);
    }
    static boolean cancelStartFromApp(Activity a,PhoneLocationKind kind,String vehicle,String period,String scope){
        if(active&&!isSharingFor(kind,vehicle,period,scope))return false;
        if(active)return requestExplicitStop(a,kind,vehicle,period,scope);
        invalidateResume(a);
        return a.stopService(new Intent(a,PersonalLocationService.class));
    }
    private static volatile PersonalStopReceipt lastStop;
    private volatile boolean cancelled;
    private volatile boolean speedMonitoring;
    private String workChannel=CHANNEL;
    // Bound to this notification, even if the process later dies.
    private String notificationShareId;
    private volatile Thread worker;
    private volatile ProtectedTransport wire;
    private static final String[] SCOPE={"shareId","vehicleId","periodId","scopeId"};

    static boolean beginAfterUserConsent(Activity a,PhoneLocationKind kind,String vehicleId,String periodId,String scopeId,GuestLocationAudience guest,boolean routeWatch){
        return beginAfterUserConsent(a,kind,vehicleId,periodId,scopeId,guest,routeWatch,false);
    }
    static boolean beginAfterUserConsent(Activity a,PhoneLocationKind kind,String vehicleId,String periodId,String scopeId,GuestLocationAudience guest,boolean routeWatch,boolean edgeArchiveConsent){
        return beginAfterUserConsent(a,kind,vehicleId,periodId,scopeId,guest,routeWatch,edgeArchiveConsent,false);
    }
    static boolean beginAfterUserConsent(Activity a,PhoneLocationKind kind,String vehicleId,String periodId,String scopeId,GuestLocationAudience guest,boolean routeWatch,boolean edgeArchiveConsent,boolean routineConsent){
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
            if(edgeArchiveConsent&&!routeWatch)start.putExtra("edgeArchiveConsent",true);
            if(edgeArchiveConsent&&!routeWatch&&routineConsent)start.putExtra("routineConsent",true);
            a.startForegroundService(start);
            return true;
        }catch(RuntimeException e){return false;}
    }
    public static boolean isSharing(){return active;}
    static boolean isSharingFor(PhoneLocationKind kind,String vehicle,String period,String scope){return active&&kind.scopeKey(vehicle,period,scope).equals(activeScope);}
    static boolean confirmedFor(PhoneLocationKind kind,String vehicle,String period,String scope){return active&&kind.scopeKey(vehicle,period,scope).equals(confirmedScope);}
    static boolean stopFromApp(Activity a,PhoneLocationKind kind,String vehicle,String period,String scope){
        return requestExplicitStop(a,kind,vehicle,period,scope);
    }
    /** Persist the user's stop against one exact share before cancelling the sender. */
    static boolean requestExplicitStop(Context context,PhoneLocationKind kind,String vehicle,String period,String scope){
        if(active&&!isSharingFor(kind,vehicle,period,scope))return false;
        String shareId=active?activeShareId:null;
        var prefs=context.getSharedPreferences(PREFS,MODE_PRIVATE);
        if(shareId==null)try{
            JSONObject journal=new JSONObject(prefs.getString(PENDING,"{}"));
            if(matchesPendingStop(journal,kind,vehicle,period,scope))shareId=journal.optString("shareId");
        }catch(Exception malformed){return false;}
        if(!PersonalLocationLease.uuid(shareId))return false;
        boolean saved=recordExplicitStop(context,shareId);
        if(active&&isSharingFor(kind,vehicle,period,scope))context.stopService(new Intent(context,PersonalLocationService.class));
        return saved;
    }
    private static boolean recordExplicitStop(Context context,String shareId){
        if(!PersonalLocationLease.uuid(shareId))return false;
        boolean saved;
        synchronized(RESUME_LOCK){
            stopEpoch++;
            saved=context.getSharedPreferences(PREFS,MODE_PRIVATE).edit()
                .remove(RESUME).putString(EXPLICIT_STOP,shareId).commit();
        }
        if(saved)ExplicitStopJob.ensureScheduled(context);
        return saved;
    }
    static boolean hasExplicitStop(Context context){
        return PersonalLocationLease.uuid(context.getSharedPreferences(PREFS,MODE_PRIVATE).getString(EXPLICIT_STOP,null));
    }
    private static void clearExplicitStop(Context context,String shareId){
        synchronized(RESUME_LOCK){
            var prefs=context.getSharedPreferences(PREFS,MODE_PRIVATE);
            if(ExplicitStopIntent.matches(shareId,prefs.getString(EXPLICIT_STOP,null)))prefs.edit().remove(EXPLICIT_STOP).commit();
        }
    }
    /** Stop-only recovery; no location service, Start, permit or GPS. */
    static StopRecovery recoverExplicitStop(Context context){
        synchronized(ProtectedDeviceVault.ACCESS_LOCK){
            var prefs=context.getSharedPreferences(PREFS,MODE_PRIVATE);
            String requested=prefs.getString(EXPLICIT_STOP,null);
            if(!PersonalLocationLease.uuid(requested))return StopRecovery.NO_MATCH;
            if(active)return StopRecovery.PENDING;
            try{
                JSONObject journal=new JSONObject(prefs.getString(PENDING,"{}"));
                if(!ExplicitStopIntent.matches(requested,journal.optString("shareId"))){
                    clearExplicitStop(context,requested);return StopRecovery.NO_MATCH;
                }
                PhoneLocationKind kind=PhoneLocationKind.fromJournal(journal.has(PhoneLocationKind.JOURNAL_FIELD),journal.opt(PhoneLocationKind.JOURNAL_FIELD));
                StopRecovery result=recoverPendingStop(context,kind,journal.optString("vehicleId"),journal.optString("periodId"),journal.optString("scopeId"),requested);
                if(result==StopRecovery.CONFIRMED||result==StopRecovery.NO_MATCH)clearExplicitStop(context,requested);
                return result;
            }catch(Exception unavailable){return StopRecovery.PENDING;}
        }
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
        return recoverPendingStop(context,kind,vehicle,period,scope,null);
    }
    private static StopRecovery recoverPendingStop(Context context,PhoneLocationKind kind,String vehicle,String period,String scope,String expectedShare){
        synchronized(ProtectedDeviceVault.ACCESS_LOCK){
            if(active)return StopRecovery.PENDING;
            var prefs=context.getSharedPreferences(PREFS,MODE_PRIVATE);
            ProtectedTransport http=new ProtectedTransport();
            try{
                String saved=prefs.getString(PENDING,null);
                if(saved==null)return StopRecovery.NO_MATCH;
                JSONObject journal=new JSONObject(saved);
                if(!matchesPendingStop(journal,kind,vehicle,period,scope)||(expectedShare!=null&&!ExplicitStopIntent.matches(expectedShare,journal.optString("shareId"))))return StopRecovery.NO_MATCH;
                invalidateResume(context);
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
        if(i!=null&&STOP.equals(i.getAction())){
            String requested=i.getStringExtra("shareId");
            String journalId=null;
            try{journalId=new JSONObject(getSharedPreferences(PREFS,MODE_PRIVATE).getString(PENDING,"{}")).optString("shareId");}
            catch(Exception malformed){/* no exact journal; never stop a different share */}
            if(NotificationStopScope.matches(requested,activeShareId,journalId)){
                recordExplicitStop(this,requested);
                cancel();stopSelf();return START_NOT_STICKY;
            }
            // A stale notification must not revoke a newer active share.
            if(active)return START_STICKY;
            stopSelf();return START_NOT_STICKY;
        }
        if(active)return START_STICKY;
        final JSONObject selection;
        final PhoneLocationKind kind;
        final String audienceOwnerId;
        final boolean routeWatch;
        final long resumeDeadline,resumeFixDue,epoch;
        try{
            synchronized(RESUME_LOCK){epoch=stopEpoch;}
            if(i==null){
                var prefs=getSharedPreferences(PREFS,MODE_PRIVATE);
                String marker=prefs.getString(RESUME,null), journal=prefs.getString(PENDING,null);
                if(marker==null||journal==null){stopSelf();return START_NOT_STICKY;}
                JSONObject saved=new JSONObject(marker);
                selection=new JSONObject(journal);
                resumeDeadline=saved.getLong("deadline");
                resumeFixDue=LocationIngestDecision.restoreDue(SystemClock.elapsedRealtime(),saved.optLong("nextFixDue",0));
                if(!ExplicitStopIntent.mayResume(prefs.getString(EXPLICIT_STOP,null),selection.optString("shareId"))||!ConfirmedShareResume.usable(selection.optString("shareId"),saved.optString("shareId"),boot(this),
                    saved.optInt("boot",-1),SystemClock.elapsedRealtime(),resumeDeadline)){
                    invalidateResume(this);stopSelf();return START_NOT_STICKY;
                }
                for(String key:SCOPE)if(!PersonalLocationLease.uuid(selection.optString(key))){
                    invalidateResume(this);stopSelf();return START_NOT_STICKY;
                }
                kind=PhoneLocationKind.fromJournal(selection.has(PhoneLocationKind.JOURNAL_FIELD),selection.opt(PhoneLocationKind.JOURNAL_FIELD));
                routeWatch=saved.optBoolean("watch",false);
                audienceOwnerId=null; // Resume uses only the existing share's permit, never a new consent grant.
            }else{
                // Explicit starts must reconcile any previous stop journal before issuing a fresh consent.
                selection=new JSONObject();resumeDeadline=0;resumeFixDue=0;
                kind=PhoneLocationKind.fromJournal(i.hasExtra(PhoneLocationKind.JOURNAL_FIELD),i.getStringExtra(PhoneLocationKind.JOURNAL_FIELD));
                audienceOwnerId=i.getStringExtra("audienceOwnerId");
                routeWatch=i.getBooleanExtra("routeWatch",false);
                if(!routeWatch&&i.getBooleanExtra("edgeArchiveConsent",false))selection.put("edgeArchiveConsent",true);
                if(!routeWatch&&selection.optBoolean("edgeArchiveConsent",false)&&i.getBooleanExtra("routineConsent",false))selection.put("routineConsent",true);
                if(kind==PhoneLocationKind.PERSONAL_GUEST){
                    if(!PersonalLocationLease.uuid(audienceOwnerId)||!GuestLocationAudience.fresh(i.getLongExtra("audienceCheckedElapsed",-1L),SystemClock.elapsedRealtime())){
                        stopSelf();return START_NOT_STICKY;
                    }
                }else if(i.hasExtra("audienceOwnerId")||i.hasExtra("audienceCheckedElapsed")){stopSelf();return START_NOT_STICKY;}
                if(kind!=PhoneLocationKind.PERSONAL)selection.put(PhoneLocationKind.JOURNAL_FIELD,kind.name());
                for(String key:SCOPE){
                    String v=i.getStringExtra(key);if(!PersonalLocationLease.uuid(v)){stopSelf();return START_NOT_STICKY;}
                    selection.put(key,v);
                }
            }
        }catch(Exception bad){invalidateResume(this);stopSelf();return START_NOT_STICKY;}
        NotificationManager nm=getSystemService(NotificationManager.class);
        workChannel=kind==PhoneLocationKind.COMPANY?COMPANY_CHANNEL:kind==PhoneLocationKind.PERSONAL_GUEST?GUEST_CHANNEL:CHANNEL;
        String channelLabel=kind==PhoneLocationKind.COMPANY?"แชร์ตำแหน่งรถบริษัท":
            kind==PhoneLocationKind.PERSONAL_GUEST?"แชร์ตำแหน่งรถที่ได้รับอนุญาต":"แชร์ตำแหน่งรถส่วนตัว";
        nm.createNotificationChannel(new NotificationChannel(workChannel,channelLabel,NotificationManager.IMPORTANCE_LOW));
        NotificationChannel channel=nm.getNotificationChannel(workChannel);
        if(!nm.areNotificationsEnabled()||channel==null||channel.getImportance()==NotificationManager.IMPORTANCE_NONE||!permission()){invalidateResume(this);stopSelf();return START_NOT_STICKY;}
        notificationShareId=selection.optString("shareId");
        try{startForeground(NOTE,notice("กำลังตรวจสิทธิ์ก่อนแชร์ตำแหน่ง"),ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);}
        catch(RuntimeException bad){invalidateResume(this);stopSelf();return START_NOT_STICKY;}
        lastStop=null;
        activeScope=kind.scopeKey(selection.optString("vehicleId"),selection.optString("periodId"),selection.optString("scopeId"));
        activeShareId=selection.optString("shareId");active=true;
        worker=new Thread(()->run(kind,selection,audienceOwnerId,routeWatch,resumeDeadline,resumeFixDue,epoch),"scc-phone-location");worker.start();
        return START_STICKY;
    }
    private boolean permission(){return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private Notification notice(String msg){
        Intent stopIntent=new Intent(this,PersonalLocationService.class).setAction(STOP)
            .setData(android.net.Uri.parse("scc-internal://stop/"+notificationShareId)).putExtra("shareId",notificationShareId);
        PendingIntent stop=PendingIntent.getService(this,946,stopIntent,PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,workChannel).setContentTitle("SmartCarConnect").setContentText(speedMonitoring?msg+" · ตรวจความเร็ว":msg)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(new Notification.Action.Builder(null,"หยุดแชร์",stop).build()).build();
    }
    private void status(String msg){if(!cancelled)getSystemService(NotificationManager.class).notify(NOTE,notice(msg));}
    private void deliveryWarning(DeliveryHealth health,EdgeCaptureSession edge){
        if(cancelled||!permission())return;
        boolean observing=edge!=null&&edge.observingFixes();
        DeliveryHealth.Warning warning=health.warning(SystemClock.elapsedRealtime(),observing,
            edge==null?-1:edge.lastRecovery(),edge==null?-1:edge.lastValidFix());
        if(warning==DeliveryHealth.Warning.NONE)return;
        String reason=warning==DeliveryHealth.Warning.NO_FRESH_FIX?"ยังไม่ได้พิกัด GPS ใหม่":
            warning==DeliveryHealth.Warning.NO_UPLOAD_RECEIPT?"พบพิกัด แต่ระบบยังไม่ยืนยันการรับ":"ระบบยังไม่ยืนยันการรับตำแหน่ง";
        String message=reason+" เมื่อจอดในที่ปลอดภัยแล้ว ให้ตรวจสอบและเริ่มแชร์ใหม่หากจำเป็น";
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(DELIVERY_CHANNEL,"แจ้งเตือนการส่งตำแหน่ง",NotificationManager.IMPORTANCE_LOW));
        if(cancelled||!permission())return;
        nm.notify(DELIVERY_NOTE,new Notification.Builder(this,DELIVERY_CHANNEL).setContentTitle("SmartCarConnect")
            .setContentText(reason).setStyle(new Notification.BigTextStyle().bigText(message))
            .setSmallIcon(android.R.drawable.ic_menu_mylocation).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true).build());
    }
    private final OfflineShare.Fault outage=new OfflineShare.Fault();
    private static final String LINK_ALERT="scc_share_server_problem_v1";
    private static final int LINK_NOTE=952;
    private void checkOutage(ConnectivityWake network,long deadline){
        long now=SystemClock.elapsedRealtime();
        if(!outage.due(now,!cancelled&&now<deadline&&permission()&&confirmedScope!=null,network.online()))return;
        try{
            NotificationManager n=getSystemService(NotificationManager.class);
            NotificationChannel channel=new NotificationChannel(LINK_ALERT,"ส่งตำแหน่งไม่สำเร็จขณะแชร์",NotificationManager.IMPORTANCE_DEFAULT);
            channel.setSound(android.provider.Settings.System.DEFAULT_NOTIFICATION_URI,
                new android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION).build());
            n.createNotificationChannel(channel);
            if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)return;
            n.notify(LINK_NOTE,new Notification.Builder(this,LINK_ALERT)
              .setSmallIcon(android.R.drawable.ic_menu_mylocation).setVisibility(Notification.VISIBILITY_PRIVATE)
              .setContentTitle("SmartCarConnect · มีอินเทอร์เน็ต แต่ส่งตำแหน่งไม่สำเร็จ")
              .setContentText("กรุณาจอดในที่ปลอดภัยก่อนตรวจสอบ ระบบกำลังลองใหม่")
              .setOnlyAlertOnce(false).build());
        }catch(RuntimeException ignored){/* A blocked notification must not terminate capture. */}
    }
    private void clearOutage(){outage.recovered();getSystemService(NotificationManager.class).cancel(LINK_NOTE);}
    private void clearDeliveryWarning(){getSystemService(NotificationManager.class).cancel(DELIVERY_NOTE);}
    private void cancel(){cancelled=true;ProtectedTransport t=wire;if(t!=null)t.close();Thread w=worker;if(w!=null)w.interrupt();}
    @Override public void onDestroy(){android.util.Log.i("SccGpsCycle","service_destroy");cancel();super.onDestroy();}
    private static JSONObject action(JSONObject s,String a)throws Exception{
        JSONObject p=new JSONObject();for(String k:SCOPE){String value=s.getString(k);if(!PersonalLocationLease.uuid(value))throw new IllegalArgumentException("Invalid scope");p.put(k,value);}return p.put("action",a);
    }
    private String credential()throws Exception{
        synchronized(ProtectedDeviceVault.ACCESS_LOCK){String c=new ProtectedDeviceVault(this).readDurable();return DurableDeviceRenewal.prefix(c)!=null?c:null;}
    }
    private boolean reconcile(ProtectedTransport t,String token,JSONObject s,boolean priorToNewConsent)throws Exception{
        if(!s.optString("devicePrefix").equals(DurableDeviceRenewal.prefix(token)))return false;
        PhoneLocationKind priorKind=PhoneLocationKind.fromJournal(s.has(PhoneLocationKind.JOURNAL_FIELD),s.opt(PhoneLocationKind.JOURNAL_FIELD));
        ProtectedTransport.Reply r=t.phoneGps(priorKind,token,action(s,"stop"));
        if(r.retry())throw new java.io.IOException("Stop confirmation temporarily unavailable");
        // Valid handset credential was attached; server denies a no-longer-authorized share, or confirms Stop.
        boolean confirmed=rememberStop(priorKind,s,r);
        // A finalizer may not discard a user's explicit stop on a denial. The next
        // explicitly consented start can reconcile independently before requesting a fresh lease.
        boolean explicit=ExplicitStopIntent.matches(getSharedPreferences(PREFS,MODE_PRIVATE).getString(EXPLICIT_STOP,null),s.optString("shareId"));
        return confirmed||((!explicit||priorToNewConsent)&&r.code==403&&"denied".equals(r.data.optString("status")));
    }
    private static long left(ProtectedTransport.Reply r){
        return PersonalLocationLease.remaining(r.code,r.data.optString("sharingState"),r.data.optString("endsAt"),r.data.optString("serverNow"));
    }
    private void run(PhoneLocationKind kind,JSONObject selected,String audienceOwnerId,boolean routeWatch,long resumeDeadline,long resumeFixDue,long epoch){
        var prefs=getSharedPreferences(PREFS,MODE_PRIVATE);
        boolean pendingThisRun=resumeDeadline>0;
        long consentAt=SystemClock.elapsedRealtime(), startBy=consentAt+ShareConnectivityPolicy.START_MS;
        String exitReason="local_failure";
        waitingForNetwork=false;
        int cycle=0;
        String stage="start";
        PowerManager.WakeLock wake=null;
        ConnectivityManager connectivity=getSystemService(ConnectivityManager.class);
        ConnectivityWake network=new ConnectivityWake();
        boolean registered=false;
        ProtectedTransport http=new ProtectedTransport();wire=http;
        EdgeCaptureSession edge=null;boolean edgeAbandoned=false,diagnosticEnabled=false;
        int previousBatchSize=0,previousBatchHttp=0;
        try{
            if(connectivity!=null)try{connectivity.registerDefaultNetworkCallback(network);registered=true;}
                catch(RuntimeException unavailable){android.util.Log.i("SccGpsCycle","network_callback_unavailable");}
            wake=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"SCC:PersonalLocation");
            wake.setReferenceCounted(false);
            wake.acquire(ShareConnectivityPolicy.START_MS+10_000L);
            String token=null;
            long deadline=resumeDeadline;
            if(resumeDeadline==0){
            LocationDeliverySchedule starting=new LocationDeliverySchedule(consentAt);
            JSONObject start=action(selected,"start").put("consent",true).put("permission",true);
            if(kind==PhoneLocationKind.PERSONAL_GUEST)start.put("audienceOwnerId",audienceOwnerId);
            if(routeWatch)start.put("watchPolicy","OWNER_WATCH_V1");
            while(ShareConnectivityPolicy.mayStart(cancelled,permission(),SystemClock.elapsedRealtime(),startBy)){
                long generation;
                synchronized(network){
                    long wait=Math.min(startBy,starting.due(network.generation))-SystemClock.elapsedRealtime();
                    if(wait>0){network.wait(Math.min(1000L,wait));continue;}
                    generation=network.generation;
                }
                if(!ShareConnectivityPolicy.mayStart(cancelled,permission(),SystemClock.elapsedRealtime(),startBy))break;
                boolean networkFailure=false;
                try{
                    if(!pendingThisRun){
                        stage="start_credential";
                        synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                            ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
                            if(!vault.maintainDurable(http,System.currentTimeMillis())){exitReason="credential_denied";return;}
                            token=vault.readDurable();
                        }
                        if(token==null){exitReason="credential_missing";return;}
                        stage="prior_stop";
                        String prior=prefs.getString(PENDING,null);
                        if(prior!=null&&(!reconcile(http,token,new JSONObject(prior),true)||!prefs.edit().remove(PENDING).commit())){
                            exitReason="prior_stop_unconfirmed";return;
                        }
                        if(!ShareConnectivityPolicy.mayStart(cancelled,permission(),SystemClock.elapsedRealtime(),startBy))break;
                        selected.put("devicePrefix",DurableDeviceRenewal.prefix(token));
                        if(!routeWatch&&selected.optBoolean("edgeArchiveConsent",false)&&EdgeArchiveConsent.allows(this,token)){
                            start.put("action","start-edge-v1").put("archiveConsent",true);
                            if(selected.optBoolean("routineConsent",false))start.put("routineNoticePolicy","ROUTINE_ROUTE_V1");
                        }else {selected.remove("edgeArchiveConsent");selected.remove("routineConsent");}
                        if(!prefs.edit().putString(PENDING,selected.toString()).commit()){exitReason="journal_failed";return;}
                        pendingThisRun=true;
                    }
                    stage="start";
                    long sent=SystemClock.elapsedRealtime();
                    if(!ShareConnectivityPolicy.mayStart(cancelled,permission(),sent,startBy))break;
                    ProtectedTransport.Reply receipt=http.phoneGps(kind,token,start);
                    if((receipt.code==404||receipt.code==400)&&start.has("routineNoticePolicy")){
                        // Capability disappeared between claim and start; retain normal edge sharing.
                        start.remove("routineNoticePolicy");selected.remove("routineConsent");
                        if(!prefs.edit().putString(PENDING,selected.toString()).commit())return;
                        starting.retry(SystemClock.elapsedRealtime(),generation,false);continue;
                    }
                    if(receipt.code==404&&"start-edge-v1".equals(start.optString("action"))){
                        // Closed capability or rolled back server: use the authorized, existing share flow only.
                        start.put("action","start");start.remove("archiveConsent");selected.remove("edgeArchiveConsent");
                        if(!prefs.edit().putString(PENDING,selected.toString()).commit())return;
                        starting.retry(SystemClock.elapsedRealtime(),generation,false);continue;
                    }
                    long remaining=left(receipt);
                    android.util.Log.i("SccGpsCycle","start http="+receipt.code+" valid="+(remaining>0));
                    if(remaining>0){
                        deadline=ShareConnectivityPolicy.end(consentAt,sent,remaining);
                        break;
                    }
                    if(!receipt.retry()&&receipt.code!=200){exitReason="start_http_"+receipt.code;return;}
                }catch(java.io.IOException unavailable){networkFailure=true;}
                if(cancelled)break;
                waitingForNetwork=true;
                status("รอสัญญาณเพื่อเริ่มแชร์ตำแหน่ง");
                android.util.Log.i("SccGpsCycle","start_retry phase="+stage+" network="+networkFailure);
                starting.retry(SystemClock.elapsedRealtime(),generation,networkFailure);
            }
            waitingForNetwork=false;
            if(!ShareConnectivityPolicy.mayStart(cancelled,permission(),SystemClock.elapsedRealtime(),startBy)||
                deadline<=SystemClock.elapsedRealtime()){
                exitReason="start_timeout";return;
            }
            if(!saveResume(prefs,selected,routeWatch,deadline,epoch,0)){android.util.Log.i("SccGpsCycle","resume_journal_unavailable");}
            confirmedScope=activeScope;
            status("เริ่มแชร์ตำแหน่งแล้ว");
            }else{
                synchronized(RESUME_LOCK){if(epoch!=stopEpoch||cancelled)return;}
                stage="resume_permit";
                status("กำลังเชื่อมต่อรอบแชร์เดิม");
                android.util.Log.i("SccGpsCycle","system_resume_same_share");
            }
            long started=SystemClock.elapsedRealtime();
            DeliveryHealth health=new DeliveryHealth(started);
            LocationDeliverySchedule schedule=new LocationDeliverySchedule(started);
            JSONObject pendingPacket=null; long packetCreated=0, packetFixAt=0;
            boolean motionPaused=false;
            exitReason="expired";
            while(!cancelled&&permission()&&SystemClock.elapsedRealtime()<deadline){
                if(wake.isHeld())wake.release();
                wake.acquire(Math.min(330_000L,Math.max(1,deadline-SystemClock.elapsedRealtime())));
                long generation;
                for(;;){
                    if(cancelled||!permission())break;
                    checkOutage(network,deadline);if(!motionPaused)deliveryWarning(health,edge);
                    synchronized(network){
                        long wait=Math.min(deadline,schedule.due(network.generation))-SystemClock.elapsedRealtime();
                        if(wait<=0)break;
                        network.wait(Math.min(1000L,wait));
                    }
                }
                if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)break;
                synchronized(network){generation=network.generation;}
                cycle++;
                stage="credential";
                android.util.Log.i("SccGpsCycle","cycle="+cycle+" begin");
                boolean accepted=false, retry=false, networkFailure=false; long acceptedFixAt=0, began=SystemClock.elapsedRealtime(); token=credential();
                if(token==null){exitReason="credential_missing";break;}
                if(!selected.optString("devicePrefix").equals(DurableDeviceRenewal.prefix(token))){exitReason="credential_changed";break;}
                try{
                    stage="permit";
                    String diagnostic=diagnosticEnabled?EdgeDiagnosticSnapshot.report(edge==null?null:edge.diagnostic(),previousBatchSize,previousBatchHttp,edgeAbandoned):null;
                    ProtectedTransport.Reply permit=http.phoneGps(kind,token,action(selected,"permit"),diagnostic);
                    diagnosticEnabled=permit.ok()&&permit.data.optInt("edgeDiagnosticVersion",0)==1;
                    long permitLeft=left(permit);
                    prefs.edit().putInt("lastPermitHttp",permit.code).putLong("lastPermitTimeMs",System.currentTimeMillis()).apply();
                    android.util.Log.i("SccGpsCycle","cycle="+cycle+" permit http="+permit.code+" valid="+(permitLeft>0));
                    if(permitLeft==0){
                        if(permit.retry()||permit.code==200)outage.failed(SystemClock.elapsedRealtime());
                        if(permit.retry()||(permit.code==200&&!PersonalLocationLease.terminalPermit(permit.code,permit.data.optString("sharingState"),permit.data.optString("endsAt"),permit.data.optString("serverNow")))){status("รอเชื่อมต่อเพื่อส่งตำแหน่ง");schedule.retry(SystemClock.elapsedRealtime(),generation,false);continue;}
                        exitReason="permit_http_"+permit.code;break;
                    }
                    deadline=Math.min(deadline,began+permitLeft);
                    if(resumeDeadline>0&&confirmedScope==null){
                        synchronized(RESUME_LOCK){if(epoch!=stopEpoch||cancelled)break;}
                        confirmedScope=activeScope;
                        status("กลับมาแชร์ตำแหน่งต่อแล้ว");
                    }
                    if(resumeFixDue>SystemClock.elapsedRealtime()){
                        schedule=new LocationDeliverySchedule(resumeFixDue);
                        android.util.Log.i("SccGpsCycle","resume_wait_original_cadence");
                        continue; // Recheck permit when actually due, before touching GPS.
                    }
                    // Use the new protocol only for explicitly consented, version-matched shares.
                    boolean useEdge=!edgeAbandoned&&!routeWatch&&selected.optBoolean("edgeArchiveConsent",false)&&
                        EdgeArchiveConsent.allows(this,token)&&permit.data.optInt("edgeBatchVersion",0)==1;
                    speedMonitoring=useEdge&&permit.data.optInt("edgeSpeedVersion",0)==1;
                    if(!useEdge&&edge!=null){edge.close();edge=null;edgeAbandoned=true;}
                    if(useEdge){
                        if(edge==null){
                            try{edge=new EdgeCaptureSession(this,selected,()->!cancelled&&permission(),true);}
                            catch(Exception archiveUnavailable){edgeAbandoned=true;}
                        }
                        if(edge!=null){
                            if(edge.failed()){edge.close();edge=null;edgeAbandoned=true;}
                            else{
                                edge.speedAllowed(speedMonitoring);
                                boolean offline=permit.data.optInt("edgeOfflineVersion",0)==1;
                                edge.renewPermit(Math.min(permitLeft,Math.max(0L,deadline-began)),began,java.time.Instant.parse(permit.data.getString("serverNow")).toEpochMilli(),offline);
                                stage="edge_batch";
                                boolean history=edge.historyTurn();
                                org.json.JSONArray events=edge.pending(history);
                                if(history&&events.length()==0){history=false;events=edge.pending(false);}
                                previousBatchSize=events.length();previousBatchHttp=0;
                                boolean edgeAck=false;
                                if(events.length()>0&&!cancelled&&permission()&&SystemClock.elapsedRealtime()<deadline){
                                    org.json.JSONArray measured=!history&&speedMonitoring?edge.measuredEvents(events):null;
                                    ProtectedTransport.Reply receipt=http.phoneGps(kind,token,action(selected,history?"backfill-v1":measured!=null?"batch-speed-v1":"batch-v1").put("events",measured!=null?measured:events));
                                    // Never sacrifice the original coordinate delivery for an unavailable optional speed protocol.
                                    if(measured!=null&&(receipt.code==400||receipt.code==404)){
                                        edge.speedAllowed(false);speedMonitoring=false;
                                        receipt=http.phoneGps(kind,token,action(selected,"batch-v1").put("events",events));
                                    }
                                    previousBatchHttp=receipt.code;
                                    if(!receipt.ok()&&receipt.code!=401)outage.failed(SystemClock.elapsedRealtime());
                                    if(receipt.ok()){
                                        try{edge.acknowledge(events,receipt.data,history);}
                                        catch(IllegalStateException|org.json.JSONException malformed){
                                            outage.failed(SystemClock.elapsedRealtime());
                                            schedule.retry(SystemClock.elapsedRealtime(),generation,false);continue;
                                        }
                                        edgeAck=true;
                                        if(!history){
                                        health.acknowledge(SystemClock.elapsedRealtime());clearOutage();clearDeliveryWarning();status("ระบบได้รับตำแหน่งแล้ว");}
                                    }else if(receipt.code==401){exitReason="edge_credential_denied";break;}
                                    else if(receipt.code==403){
                                        edge.suspend();schedule.retry(SystemClock.elapsedRealtime(),generation,false);continue;
                                    }else if(receipt.code==400||receipt.code==409){
                                        // Preserve unacknowledged offline events. A rejection is never a receipt.
                                        if(!offline)edge.discardUpload(events);deliveryWarning(health,edge);
                                    }else if(receipt.code==404){
                                        edge.close();edge=null;edgeAbandoned=true;
                                    }else{schedule.retry(SystemClock.elapsedRealtime(),generation,receipt.retry());continue;}
                                }
                                if(edge!=null){
                                    if(!edgeAck)deliveryWarning(health,edge);
                                    int liveSeconds=permit.data.optInt("edgeLiveIntervalSeconds",60);
                                    if(offline&&edge.hasBacklog())liveSeconds=15;
                                    schedule.edge(began,liveSeconds);
                                    android.util.Log.i("SccGpsCycle","edge_upload_interval_ms="+LocationDeliverySchedule.edgeInterval(liveSeconds)+" pending="+events.length()+" ack="+edgeAck);
                                    saveResume(prefs,selected,routeWatch,deadline,epoch,LocationDeliverySchedule.nextEdge(began,liveSeconds));
                                    continue;
                                }
                            }
                        }
                        if(edgeAbandoned){speedMonitoring=false;status("แชร์ตำแหน่งแบบเดิม ไม่เก็บประวัติเพิ่มบนเครื่อง");}
                    }
                    if(!LocationDeliverySchedule.packetFresh(SystemClock.elapsedRealtime(),packetCreated))pendingPacket=null;
                    stage="gps";
                    android.util.Log.i("SccGpsCycle","cycle="+cycle+" gps_begin");
                    Location fix=pendingPacket==null?freshFix(began,deadline,cycle):null;
                    android.util.Log.i("SccGpsCycle","cycle="+cycle+" gps_result="+(fix!=null));
                    // One existing GNSS sample. Use speed locally only, never retain or transmit it.
                    RouteWatchMotion.Decision motion=RouteWatchMotion.Decision.UNKNOWN;
                    if(routeWatch&&fix!=null){
                        boolean mock=Build.VERSION.SDK_INT>=31?fix.isMock():fix.isFromMockProvider();
                        motion=RouteWatchMotion.assess(mock,fix.hasSpeed(),fix.hasSpeedAccuracy(),
                            fix.getSpeed(),fix.getSpeedAccuracyMetersPerSecond());
                    }
                    if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline)break;
                    if(routeWatch&&motion==RouteWatchMotion.Decision.STATIONARY){
                        android.util.Log.i("SccGpsCycle","cycle="+cycle+" route_stationary");
                        motionPaused=true;
                        health.pauseForStationary(SystemClock.elapsedRealtime());
                        clearDeliveryWarning();
                        status("พักการส่งตำแหน่งขณะรถหยุด");
                    }else if(motionPaused){
                        motionPaused=false;
                        health.pauseForStationary(SystemClock.elapsedRealtime());
                    }
                    if(fix!=null&&RouteWatchMotion.maySend(routeWatch,motion)){
                        pendingPacket=action(selected,"ingest").put("eventId",UUID.randomUUID().toString())
                            .put("occurredAt",PersonalLocationLease.timestamp(fix.getTime())).put("latitude",fix.getLatitude())
                            .put("longitude",fix.getLongitude()).put("accuracyMeters",fix.getAccuracy());
                        packetCreated=SystemClock.elapsedRealtime();
                        packetFixAt=TimeUnit.NANOSECONDS.toMillis(fix.getElapsedRealtimeNanos());
                    }
                    if(pendingPacket!=null){
                        stage="send";
                        ProtectedTransport.Reply receipt=http.phoneGps(kind,token,pendingPacket);
                        accepted=receipt.ok()&&"ready".equals(receipt.data.optString("status"))&&receipt.data.opt("replayed") instanceof Boolean;
                        android.util.Log.i("SccGpsCycle","cycle="+cycle+" ingest http="+receipt.code+" accepted="+accepted);
                        prefs.edit().putInt("lastIngestHttp",receipt.code).putLong("lastIngestTimeMs",System.currentTimeMillis()).apply();
                        if(!accepted&&receipt.code!=401)outage.failed(SystemClock.elapsedRealtime());
                        if(accepted)acceptedFixAt=packetFixAt;
                        LocationIngestDecision decision=LocationIngestDecision.from(receipt.code,accepted);
                        if(decision==LocationIngestDecision.STOP_CREDENTIAL){exitReason="ingest_http_"+receipt.code;break;}
                        retry=decision==LocationIngestDecision.RECHECK_PERMIT||
                            decision==LocationIngestDecision.RETRY_NEW_FIX||decision==LocationIngestDecision.RETRY_SAME_PACKET;
                        if(decision!=LocationIngestDecision.RETRY_SAME_PACKET)pendingPacket=null;
                        if(decision==LocationIngestDecision.RECHECK_PERMIT)
                            android.util.Log.i("SccGpsCycle","ingest_denied_recheck_existing_share_before_fix");
                    }
                }catch(java.io.IOException noNetwork){android.util.Log.i("SccGpsCycle","cycle="+cycle+" io_error phase="+stage);if(cancelled)break;outage.failed(SystemClock.elapsedRealtime());retry=true;networkFailure=true;}
                if(!cancelled&&accepted){
                    health.acknowledge(SystemClock.elapsedRealtime());clearOutage();clearDeliveryWarning();
                    status("ระบบได้รับตำแหน่งแล้ว");
                    if(!saveResume(prefs,selected,routeWatch,deadline,epoch,LocationDeliverySchedule.nextNormal(began,acceptedFixAt)))
                        android.util.Log.i("SccGpsCycle","resume_cadence_not_saved");
                }
                else if(!cancelled&&!motionPaused)deliveryWarning(health,edge);
                if(retry){status("รอเชื่อมต่อเพื่อส่งตำแหน่ง");schedule.retry(SystemClock.elapsedRealtime(),generation,networkFailure);}
                else schedule.normal(began,acceptedFixAt);
            }
        }catch(InterruptedException ignored){exitReason="interrupted";}
        catch(Exception failed){exitReason="local_failure";if(!cancelled)status("ยังไม่สามารถแชร์ตำแหน่งได้");}
        finally{
            if(cancelled)exitReason="cancelled";
            else if(!permission())exitReason="permission_lost";
            waitingForNetwork=false;
            android.util.Log.i("SccGpsCycle","cycle="+cycle+" exit reason="+exitReason+" phase="+stage);
            // Only the last reason and timestamp; no location, scope identifiers, or credentials.
            prefs.edit().putString("lastExitReason",exitReason).putLong("lastExitTimeMs",System.currentTimeMillis()).apply();
            if(registered)try{connectivity.unregisterNetworkCallback(network);}catch(RuntimeException ignored){}
            if(edge!=null)edge.close();
            http.close();wire=null;
            if(wake!=null&&wake.isHeld())wake.release();
            Thread.interrupted();
            invalidateResume(this);
            if(pendingThisRun){
                ProtectedTransport closer=new ProtectedTransport();
                try{String token=credential();if(token!=null&&reconcile(closer,token,selected,false)&&prefs.edit().remove(PENDING).commit())clearExplicitStop(this,selected.optString("shareId"));}
                catch(Exception ignored){}finally{closer.close();}
            }
            clearOutage();clearDeliveryWarning();confirmedScope=null;activeScope=null;activeShareId=null;active=false;stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
        }
    }
    private Location freshFix(long cycleBegan,long deadline,int cycle)throws InterruptedException{
        long wait=LocationDeliverySchedule.firstFixBudget(SystemClock.elapsedRealtime(),deadline);
        if(wait<=0||cancelled||!permission())return null;
        LocationManager lm=getSystemService(LocationManager.class);
        if(lm==null||!lm.isProviderEnabled(LocationManager.GPS_PROVIDER))return null;
        CountDownLatch latch=new CountDownLatch(1);
        AtomicReference<Location> fix=new AtomicReference<>();
        long begin=SystemClock.elapsedRealtimeNanos();
        LocationListener listener=new LocationListener(){
            @Override public void onLocationChanged(Location l){
                if(cancelled||!permission()||!l.hasAccuracy()||!FreshFixQuality.valid(l.getAccuracy(),
                        l.getElapsedRealtimeNanos(),begin))return;
                // Wait within the existing acquisition budget for a sound fix, rather than
                // immediately reporting a cell-sized uncertainty radius as the best measurement.
                Location prior=fix.get();
                long measured=TimeUnit.NANOSECONDS.toMillis(l.getElapsedRealtimeNanos());
                if(prior==null||FreshFixQuality.replace(prior.getAccuracy(),
                        TimeUnit.NANOSECONDS.toMillis(prior.getElapsedRealtimeNanos()),l.getAccuracy(),measured)){
                    fix.set(l);
                    if(FreshFixQuality.preferred(l.getAccuracy()))latch.countDown();
                }
            }
            @Override public void onStatusChanged(String provider,int status,android.os.Bundle extras){}
            @Override public void onProviderEnabled(String provider){}
            @Override public void onProviderDisabled(String provider){latch.countDown();}
        };
        try{
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,Looper.getMainLooper());
            if(!latch.await(wait,TimeUnit.MILLISECONDS)){
                long extra=LocationDeliverySchedule.extraFixBudget(cycleBegan,SystemClock.elapsedRealtime(),deadline,
                    !cancelled&&permission()&&lm.isProviderEnabled(LocationManager.GPS_PROVIDER));
                if(extra>0){
                    // Keep the same provider request warm. Only a newly measured fix can complete it.
                    android.util.Log.i("SccGpsCycle","cycle="+cycle+" gps_grace_ms="+extra);
                    latch.await(extra,TimeUnit.MILLISECONDS);
                }
            }
            Location selected=fix.get();
            if(cancelled||!permission()||SystemClock.elapsedRealtime()>=deadline||selected==null)return null;
            if(!FreshFixQuality.recent(TimeUnit.NANOSECONDS.toMillis(selected.getElapsedRealtimeNanos()),
                    SystemClock.elapsedRealtime()))return null;
            return selected;
        }
        catch(SecurityException refused){return null;}
        finally{lm.removeUpdates(listener);}
    }
}
