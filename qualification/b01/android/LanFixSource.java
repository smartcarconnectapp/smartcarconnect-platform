package app.smartcarconnect.b00syntheticpair;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.io.IOException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import app.smartcarconnect.b00qualification.EphemeralFixQueue;
import app.smartcarconnect.b00qualification.SingleFixGate;

/** LAN-only bounded subscription: ignore invalid callbacks, accept at most one fresh fix per slot. */
final class LanFixSource {
    private final Context context;
    private final LocationManager lm;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final CountDownLatch done=new CountDownLatch(1);
    private final EphemeralFixQueue queue;
    private final BooleanSupplier cancelled;
    private volatile boolean closed,offered;
    volatile String result="NO_CALLBACK";
    private volatile SingleFixGate gate;
    private LocationListener listener;
    volatile boolean requestScreenOn=true, fixScreenOn=true;
    private boolean screenOn(){android.os.PowerManager p=context.getSystemService(android.os.PowerManager.class);return p==null||p.isInteractive();}
    LanFixSource(Context c,EphemeralFixQueue q,BooleanSupplier cancelled){
        context=c;queue=q;this.cancelled=cancelled;lm=c.getSystemService(LocationManager.class);
    }
    static boolean permitted(Context c){
        try{LocationManager m=c.getSystemService(LocationManager.class);
            return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED&&m!=null&&m.isProviderEnabled(LocationManager.GPS_PROVIDER);
        }catch(RuntimeException x){return false;}
    }
    boolean acquire(long remaining)throws InterruptedException,IOException{
        long bound=Math.min(60000,remaining);
        if(bound<=0||!permitted(context)||cancelled.getAsBoolean())throw new IOException("permission or session unavailable");
        final long deadline=SystemClock.elapsedRealtime()+bound;
        main.post(()->{
            if(closed||cancelled.getAsBoolean()||!permitted(context)||SystemClock.elapsedRealtime()>=deadline){result="PRECONDITION";finish();return;}
            long requested=SystemClock.elapsedRealtime();requestScreenOn=screenOn();
            gate=new SingleFixGate(queue,requested,true,true);
            listener=new LocationListener(){
                @Override public void onLocationChanged(Location loc){
                    if(listener!=this)return;
                    if(closed||cancelled.getAsBoolean()||!permitted(context)){result="PRECONDITION";finish();return;}
                    long now=SystemClock.elapsedRealtime(),fixMono=loc==null?-1:loc.getElapsedRealtimeNanos()/1000000L;
                    long age=now-fixMono;
                    boolean valid=loc!=null&&!loc.isFromMockProvider()&&age>=0&&age<=60000&&fixMono>=requested&&now-requested<=60000&&now<deadline;
                    if(now>=deadline){result="SLOT_DEADLINE";finish();return;}
                    if(!valid){result="INVALID_OR_STALE_CALLBACK";return;}
                    if(!loc.hasAccuracy()){result="NO_ACCURACY";return;}
                    fixScreenOn=screenOn();
                    offered=gate.offer(permitted(context),true,false,true,now,fixMono,loc.getTime(),loc.getLatitude(),loc.getLongitude(),loc.getAccuracy());
                    result=offered?"ACCEPTED":"QUEUE_REJECTED";
                    finish(); // Never read or admit a second fresh candidate in the same slot.
                }
                @Override public void onProviderDisabled(String p){result="GPS_DISABLED";finish();}
                @Override public void onProviderEnabled(String p){}
                @Override public void onStatusChanged(String p,int status,Bundle extras){}
            };
            try{lm.requestLocationUpdates(LocationManager.GPS_PROVIDER,1000L,0f,listener,Looper.getMainLooper());}
            catch(RuntimeException x){result="REQUEST_ERROR";finish();}
        });
        try{return done.await(bound,TimeUnit.MILLISECONDS)&&offered&&!cancelled.getAsBoolean()&&permitted(context);}
        finally{close();}
    }
    private void finish(){LocationListener l=listener;listener=null;if(l!=null&&lm!=null)try{lm.removeUpdates(l);}catch(RuntimeException ignored){}done.countDown();}
    void close(){closed=true;main.post(this::finish);}
}
