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
    private final JSONObject scope;
    private final String share,scopeHash;
    private final BooleanSupplier permitted;
    private volatile long leaseEnd=0;
    private volatile boolean closed=false,registered=false,failed=false;
    private volatile int diagnosticCallbacks=0,diagnosticValid=0,diagnosticStored=0;
    private volatile long diagnosticLastFix=-1;
    private Location best;
    private long candidateSince=-1,lastEmitted=-1,requestBegan;
    private final LocationListener listener=new LocationListener(){
        @Override public void onLocationChanged(Location point){accept(point);}
        @Override public void onProviderDisabled(String provider){best=null;candidateSince=-1;}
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
    /** Called only after an authenticated permit. 90s local upper bound is independent of share expiry. */
    void renewPermit(long remaining,long requestStarted){
        long now=SystemClock.elapsedRealtime();
        leaseEnd=EdgeCapturePolicy.leaseEnd(requestStarted,remaining);
        if(leaseEnd<=now){pause();return;}
        handler.post(()->{
            if(!mayCapture())return;
            if(!registered&&gps.isProviderEnabled(LocationManager.GPS_PROVIDER)){
                try{
                    requestBegan=SystemClock.elapsedRealtimeNanos();
                    gps.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,thread.getLooper());
                    registered=true;
                }catch(SecurityException e){pause();}
            }
        });
        handler.removeCallbacks(leaseCheck);
        handler.postDelayed(leaseCheck,Math.max(1,leaseEnd-now));
    }
    private final Runnable leaseCheck=()->{if(!mayCapture())pause();};
    private boolean mayCapture(){return !failed&&EdgeCapturePolicy.mayCapture(SystemClock.elapsedRealtime(),leaseEnd,permitted.getAsBoolean(),closed);}
    private void pause(){
        leaseEnd=0;
        handler.post(()->{
            if(registered){gps.removeUpdates(listener);registered=false;}
            best=null;candidateSince=-1;
        });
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
        long sample=TimeUnit.NANOSECONDS.toMillis(chosen.getElapsedRealtimeNanos()),time=chosen.getTime(),wall=System.currentTimeMillis();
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
            lastEmitted=sample;cadence.emitted(sample);
            diagnosticStored=EdgeDiagnosticSnapshot.increment(diagnosticStored);
        }catch(Exception localFailure){failed=true;pause();}
    }
    JSONArray pending()throws Exception{if(closed||!mayCapture())return new JSONArray();return archive.pendingForActiveShare(scopeHash,share,System.currentTimeMillis());}
    void acknowledge(JSONArray expected,JSONObject receipt)throws Exception{
        JSONArray ids=receipt.optJSONArray("eventIds");
        if(!"ready".equals(receipt.optString("status"))||ids==null||ids.length()!=expected.length()||
          receipt.optInt("accepted",-1)<0||receipt.optInt("replayed",-1)<0||
          receipt.optInt("accepted",-1)+receipt.optInt("replayed",-1)!=expected.length())throw new IllegalStateException("Invalid batch receipt");
        for(int i=0;i<ids.length();i++)if(!expected.getJSONObject(i).getString("eventId").equals(ids.getString(i)))throw new IllegalStateException("Batch receipt scope mismatch");
        archive.acknowledge(share,ids);
    }
    void suspend(){pause();}
    void discardUpload(JSONArray events)throws Exception{
        JSONArray ids=new JSONArray();for(int i=0;i<events.length();i++)ids.put(events.getJSONObject(i).getString("eventId"));
        archive.acknowledge(share,ids); // mark upload-ineligible only, not a server receipt
    }
    boolean failed(){return failed;}
    String diagnostic(){
        boolean enabled=false;
        try{enabled=gps.isProviderEnabled(LocationManager.GPS_PROVIDER);}catch(RuntimeException ignored){}
        return EdgeDiagnosticSnapshot.capture(enabled,registered,mayCapture(),diagnosticCallbacks,diagnosticValid,diagnosticStored,
            EdgeDiagnosticSnapshot.age(diagnosticLastFix,SystemClock.elapsedRealtime()));
    }
    @Override public void close(){
        closed=true;leaseEnd=0;handler.removeCallbacks(leaseCheck);
        handler.post(()->{
            try{if(registered)gps.removeUpdates(listener);registered=false;archive.endShare(share);}
            catch(Exception ignored){}finally{archive.close();thread.quitSafely();}
        });
    }
}
