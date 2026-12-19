package app.smartcarconnect.b09stagingdevice;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;

/** OS-scheduled credential maintenance only: no location, user data, sharing or foreground service. */
public final class DeviceMaintenanceJob extends JobService {
    private static final int ID=0x534343;
    private ProtectedTransport running;
    static void ensureScheduled(Context context){
        JobScheduler scheduler=context.getSystemService(JobScheduler.class);
        if(scheduler==null||scheduler.getPendingJob(ID)!=null)return;
        scheduler.schedule(new JobInfo.Builder(ID,new ComponentName(context,DeviceMaintenanceJob.class))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(24L*60*60*1000,4L*60*60*1000).setPersisted(true).build());
    }
    @Override public boolean onStartJob(JobParameters params){
        if(running!=null)return false;
        final ProtectedTransport work=new ProtectedTransport();
        running=work;
        new Thread(()->{
            boolean retry=false;
            try{
                synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                    new ProtectedDeviceVault(this).maintainDurable(work,System.currentTimeMillis());
                }
            }catch(java.io.IOException temporary){retry=true;}
             catch(Exception ignored){/* Keep the existing enrolment; never create one here. */}
            finally{work.close();}
            final boolean reschedule=retry;
            new android.os.Handler(getMainLooper()).post(()->{
                if(running!=work)return;
                running=null;
                jobFinished(params,reschedule);
            });
        },"scc-device-credential-maintenance").start();
        return true;
    }
    @Override public boolean onStopJob(JobParameters params){
        if(running!=null){running.close();running=null;}
        return true;
    }
}
