package app.smartcarconnect.releasebridge;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;

/** Best-effort OS maintenance for an existing device only. This job has no access to location. */
public final class DeviceMaintenanceJob extends JobService {
    private static final int JOB_ID=0x534343;
    private ProtectedTransport running;
    static void ensureScheduled(Context context){
        if(!new ProtectedDeviceVault(context).hasStoredDurable())return;
        try{
            JobScheduler scheduler=context.getSystemService(JobScheduler.class);
            if(scheduler==null||scheduler.getPendingJob(JOB_ID)!=null)return;
            scheduler.schedule(new JobInfo.Builder(JOB_ID,new ComponentName(context,DeviceMaintenanceJob.class))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(24L*60*60*1000,4L*60*60*1000).setPersisted(true).build());
        }catch(RuntimeException ignored){/* Keep existing foreground renewal when the OS declines background work. */}
    }
    @Override public boolean onStartJob(JobParameters params){
        if(running!=null||PersonalLocationService.isSharing()||!new ProtectedDeviceVault(this).hasStoredDurable())return false;
        final ProtectedTransport work=new ProtectedTransport();
        running=work;
        new Thread(()->{
            boolean retry=false;
            try{
                if(!PersonalLocationService.isSharing())EdgeGpsArchive.maintainExisting(this);
                synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                    if(!PersonalLocationService.isSharing())new ProtectedDeviceVault(this).maintainDurable(work,System.currentTimeMillis());
                }
            }catch(java.io.IOException temporary){retry=true;}
             catch(Exception ignored){/* Do not reset existing enrollment or attempt a new link here. */}
             finally{work.close();}
            final boolean reschedule=retry;
            new android.os.Handler(getMainLooper()).post(()->{
                if(running!=work)return;
                running=null;
                jobFinished(params,reschedule);
            });
        },"scc-device-maintenance").start();
        return true;
    }
    @Override public boolean onStopJob(JobParameters params){
        if(running!=null){running.close();running=null;}
        return true;
    }
}
