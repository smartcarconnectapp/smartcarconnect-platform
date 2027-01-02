package app.smartcarconnect.releasebridge;

import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;

/**
 * Continuous GNSS capture and encrypted archive for a single explicitly consented share.
 * Caller must hold a fresh authenticated permit; lease expiry, local stop and permission loss deny capture.
 * No export or generic history interface: only active share batch is available to caller.
 */
final class EdgeCaptureSession implements AutoCloseable {
    private final LocationManager gps;
    private final HandlerThread thread;
    private final Handler handler;
    private final EdgeGpsArchive archive;
    private final EdgeCapturePolicy cadence=new EdgeCapturePolicy();
    private final EdgeSpeedBuffer speed=new EdgeSpeedBuffer();
    private final JSONObject scope;
    private final String share,scopeHash;
    private final BooleanSupplier permitted;
    private volatile long leaseEnd=0;
    private volatile boolean closed=false,registered=false,failed=false;
    private volatile int diagnosticCallbacks=0,diagnosticValid=0,diagnosticStored=0;
    private volatile long diagnosticLastFix=-1, lastRecovery=-1;
    private volatile EdgeObservedFixTime measuredClock;
    private volatile int diagnosticSelected=0,diagnosticTimeRejected=0,diagnosticProviderTimeMismatch=0;
    private Location best;
    private long candidateSince=-1,lastEmitted=-1,requestBegan;
    // Handler-thread-only: renewed by every actual callback or replacement request.
    private long callbackOrRegistration=-1;
    private final LocationListener listener=new LocationListener(){
        @Override public void onLocationChanged(Location point){
            if(!registered)return;
            callbackOrRegistration=SystemClock.elapsedRealtime();
            accept(point);
        }
        @Override public void onProviderDisabled(String provider){if(LocationManager.GPS_PROVIDER.equals(provider))removeSubscription();}
    };
    EdgeCaptureSession(Context c,JSONObject canonicalScope,BooleanSupplier hasPermission,boolean archiveConsent)throws Exception{
        if(!archiveConsent)throw new SecurityException("Explicit edge archive consent required");
        scope=new JSONObject();
        for(String name:new String[]{"shareId","vehicleId","periodId","scopeId"})scope.put(name,canonicalScope.getString(name));
        if(canonicalScope.has(PhoneLocationKind.JOURNAL_FIELD))scope.put(PhoneLocationKind.JOURNAL_FIELD,
            PhoneLocationKind.fromJournal(true,canonicalScope.get(PhoneLocationKind.JOURNAL_FIELD)).name());
        share=scope.getString("shareId");
        scopeHash=EdgeArchiveScope.hash(canonicalScope.getString("devicePrefix"),scope.optString(PhoneLocationKind.JOURNAL_FIELD,"PERSONAL"),scope.getString("vehicleId"),scope.getString("periodId"),scope.getString("scopeId"));
        for(String k:new String[]{"shareId","vehicleId","periodId","scopeId"})if(!PersonalLocationLease.uuid(scope.getString(k)))throw new IllegalArgumentException("Invalid share scope");
        gps=c.getSystemService(LocationManager.class);if(gps==null)throw new IllegalStateException("No GNSS");
        permitted=hasPermission;archive=new EdgeGpsArchive(c.getApplicationContext());
        thread=new HandlerThread("scc-edge-gps");thread.start();handler=new Handler(thread.getLooper());
    }
    /** Offline capture is bounded by the already confirmed share. Upload always needs a fresh permit. */
    private boolean offline=false;
    private long lastLive=-1,lastHistory=-1,watermark=0;
    void renewPermit(long remaining,long requestStarted,long authenticatedServerNow,boolean allowOffline){
        offline=allowOffline;
        long now=SystemClock.elapsedRealtime();
        if(measuredClock==null&&authenticatedServerNow>0)measuredClock=new EdgeObservedFixTime(authenticatedServerNow,now);
        leaseEnd=OfflineShare.until(requestStarted,remaining,offline);
        if(leaseEnd<=now){pause();return;}
        handler.post(()->{handler.removeCallbacks(watchdog);watchdog.run();});
        handler.removeCallbacks(leaseCheck);
        handler.postDelayed(leaseCheck,Math.max(1,leaseEnd-now));
    }
    private final Runnable leaseCheck=()->{if(!mayCapture())pause();};
    // Reuse the exact share, archive, cadence and lease. Never renew authority itself.
    // A silent listener is recycled at most once per 90s; normal stationary callbacks
    // count as activity even if no point is emitted.
    private final Runnable watchdog=new Runnable(){
        @Override public void run(){
            if(!mayCapture()){removeSubscription();return;}
            boolean enabled=false;
            try{enabled=gps.isProviderEnabled(LocationManager.GPS_PROVIDER);}catch(RuntimeException ignored){}
            long now=SystemClock.elapsedRealtime();
            EdgeCapturePolicy.Subscription decision=EdgeCapturePolicy.subscription(
                now,mayCapture(),enabled,registered,callbackOrRegistration);
            if(decision==EdgeCapturePolicy.Subscription.REMOVE||decision==EdgeCapturePolicy.Subscription.RECYCLE)
                removeSubscription();
            if((decision==EdgeCapturePolicy.Subscription.REGISTER||decision==EdgeCapturePolicy.Subscription.RECYCLE)&&mayCapture()){
                try{
                    requestBegan=SystemClock.elapsedRealtimeNanos();
                    gps.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,thread.getLooper());
                    callbackOrRegistration=SystemClock.elapsedRealtime();registered=true;
                    if(decision==EdgeCapturePolicy.Subscription.RECYCLE){
                        lastRecovery=callbackOrRegistration;
                        android.util.Log.i("SccGpsCycle","edge_gnss_re_registered_after_callback_silence");
                    }
                }catch(RuntimeException unavailable){removeSubscription();}
            }
            if(mayCapture())handler.postDelayed(this,EdgeCapturePolicy.WATCHDOG_TICK_MS);
        }
    };
    private void removeSubscription(){
        if(registered){try{gps.removeUpdates(listener);}catch(RuntimeException ignored){}registered=false;}
        best=null;candidateSince=-1;callbackOrRegistration=-1;
    }
    private boolean mayCapture(){return !failed&&EdgeCapturePolicy.mayCapture(SystemClock.elapsedRealtime(),leaseEnd,permitted.getAsBoolean(),closed);}
    private void pause(){
        leaseEnd=0;speed.enable(false);
        handler.removeCallbacks(watchdog);
        handler.post(()->{if(!mayCapture())removeSubscription();});
    }
    private void accept(Location point){
        diagnosticCallbacks=EdgeDiagnosticSnapshot.increment(diagnosticCallbacks);
        if(!mayCapture()){pause();return;}
        if(point==null||!point.hasAccuracy()||!FreshFixQuality.valid(point.getAccuracy(),point.getElapsedRealtimeNanos(),requestBegan))return;
        long elapsed=TimeUnit.NANOSECONDS.toMillis(point.getElapsedRealtimeNanos()),now=SystemClock.elapsedRealtime();
        if(!FreshFixQuality.recent(elapsed,now))return;
        boolean mock=android.os.Build.VERSION.SDK_INT>=31?point.isMock():point.isFromMockProvider();
        if(mock)return;
        diagnosticValid=EdgeDiagnosticSnapshot.increment(diagnosticValid);
        diagnosticLastFix=elapsed;
        cadence.observe(elapsed,point.hasSpeed(),point.hasSpeedAccuracy(),point.hasSpeed()?point.getSpeed():0f,
            point.hasSpeedAccuracy()?point.getSpeedAccuracyMetersPerSecond():0f,point.getAccuracy());
        if(!cadence.due(elapsed)||lastEmitted>=0&&elapsed-lastEmitted<EdgeCapturePolicy.MOVING_MS)return;
        if(candidateSince<0)candidateSince=elapsed;
        if(best==null||FreshFixQuality.replace(best.getAccuracy(),TimeUnit.NANOSECONDS.toMillis(best.getElapsedRealtimeNanos()),point.getAccuracy(),elapsed))best=point;
        if(!FreshFixQuality.preferred(best.getAccuracy())&&elapsed-candidateSince<5_000L)return;
        Location chosen=best;best=null;candidateSince=-1;
        if(!mayCapture()||chosen==null)return;
        diagnosticSelected=EdgeDiagnosticSnapshot.increment(diagnosticSelected);
        long sample=TimeUnit.NANOSECONDS.toMillis(chosen.getElapsedRealtimeNanos());
        EdgeObservedFixTime clock=measuredClock;
        if(clock==null)return;
        long wall=clock.now(now),time=clock.observed(sample,now);
        if(time<0||!EdgeCapturePolicy.uploadEligible(wall,time)){
            diagnosticTimeRejected=EdgeDiagnosticSnapshot.increment(diagnosticTimeRejected);
            return;
        }
        // Detect a provider UTC timestamp that the old gate would have discarded.
        if(!EdgeCapturePolicy.uploadEligible(System.currentTimeMillis(),chosen.getTime())){
            diagnosticProviderTimeMismatch=EdgeDiagnosticSnapshot.increment(diagnosticProviderTimeMismatch);
        }
        if(!FreshFixQuality.recent(sample,now)||!EdgeCapturePolicy.uploadEligible(wall,time)||lastEmitted>=0&&sample-lastEmitted<EdgeCapturePolicy.MOVING_MS)return;
        try{
            JSONObject row=new JSONObject(scope.toString());
            // Do not persist credential prefixes, secrets, or local motion speed.
            row.remove("devicePrefix");
            String id=UUID.randomUUID().toString();
            row.put("eventId",id).put("occurredAt",PersonalLocationLease.timestamp(time))
                .put("latitude",chosen.getLatitude()).put("longitude",chosen.getLongitude()).put("accuracyMeters",chosen.getAccuracy());
            if(!mayCapture())return;
            archive.append(scopeHash,share,id,time,wall,row);
            speed.remember(id,chosen.hasSpeed(),chosen.hasSpeedAccuracy(),chosen.hasSpeed()?chosen.getSpeed():0f,chosen.hasSpeedAccuracy()?chosen.getSpeedAccuracyMetersPerSecond():0f,chosen.getAccuracy());
            lastEmitted=sample;cadence.emitted(sample);
            diagnosticStored=EdgeDiagnosticSnapshot.increment(diagnosticStored);
        }catch(Exception localFailure){failed=true;pause();}
    }
    boolean hasBacklog()throws Exception{return offline&&watermark>0&&pending(true).length()>0;}
    boolean historyTurn(){return offline&&OfflineShare.historyTurn(SystemClock.elapsedRealtime(),lastLive,lastHistory,watermark);}
    JSONArray pending(boolean history)throws Exception{
        EdgeObservedFixTime clock=measuredClock;
        if(closed||!mayCapture()||clock==null)return new JSONArray();
        android.util.Log.i("SccGpsCycle","edge_measured_time selected="+diagnosticSelected+" rejected="+diagnosticTimeRejected+" provider_clock_mismatch="+diagnosticProviderTimeMismatch);
        return archive.pendingForActiveShare(scopeHash,share,clock.now(SystemClock.elapsedRealtime()),offline,history,watermark);
    }
    void speedAllowed(boolean allowed){speed.enable(allowed);}
    JSONArray measuredEvents(JSONArray base)throws Exception{
        JSONArray result=new JSONArray(); boolean any=false;
        for(int i=0;i<base.length();i++){
            JSONObject row=new JSONObject(base.getJSONObject(i).toString());
            EdgeSpeedBuffer.Reading reading=speed.get(row.getString("eventId"));
            if(reading!=null){row.put("speedMps",reading.speed).put("speedAccuracyMps",reading.accuracy);any=true;}
            result.put(row);
        }
        return any?result:null;
    }
    void acknowledge(JSONArray expected,JSONObject receipt,boolean history)throws Exception{
        JSONArray ids=receipt.optJSONArray("eventIds");
        if(!"ready".equals(receipt.optString("status"))||ids==null||ids.length()!=expected.length()||
          receipt.optInt("accepted",-1)<0||receipt.optInt("replayed",-1)<0||
          receipt.optInt("accepted",-1)+receipt.optInt("replayed",-1)!=expected.length())throw new IllegalStateException("Invalid batch receipt");
        for(int i=0;i<ids.length();i++)if(!expected.getJSONObject(i).getString("eventId").equals(ids.getString(i)))throw new IllegalStateException("Batch receipt scope mismatch");
        archive.acknowledge(share,ids);for(int i=0;i<ids.length();i++)speed.remove(ids.getString(i));
        if(history)lastHistory=SystemClock.elapsedRealtime();
        else{
            lastLive=SystemClock.elapsedRealtime();
            watermark=Math.max(watermark,java.time.Instant.parse(expected.getJSONObject(expected.length()-1).getString("occurredAt")).toEpochMilli());
        }
    }
    void suspend(){pause();}
    void discardUpload(JSONArray events)throws Exception{
        JSONArray ids=new JSONArray();for(int i=0;i<events.length();i++)ids.put(events.getJSONObject(i).getString("eventId"));
        archive.acknowledge(share,ids);for(int i=0;i<ids.length();i++)speed.remove(ids.getString(i)); // mark upload-ineligible only, not a server receipt
    }
    boolean failed(){return failed;}
    long lastRecovery(){return lastRecovery;}
    long lastValidFix(){return diagnosticLastFix;}
    boolean observingFixes(){return mayCapture();}
    String diagnostic(){
        boolean enabled=false;
        try{enabled=gps.isProviderEnabled(LocationManager.GPS_PROVIDER);}catch(RuntimeException ignored){}
        return EdgeDiagnosticSnapshot.capture(enabled,registered,mayCapture(),diagnosticCallbacks,diagnosticValid,diagnosticStored,
            EdgeDiagnosticSnapshot.age(diagnosticLastFix,SystemClock.elapsedRealtime()));
    }
    @Override public void close(){
        closed=true;leaseEnd=0;speed.enable(false);handler.removeCallbacks(leaseCheck);handler.removeCallbacks(watchdog);
        handler.post(()->{
            try{removeSubscription();archive.endShare(share);}
            catch(Exception ignored){}finally{archive.close();thread.quitSafely();}
        });
    }
}
