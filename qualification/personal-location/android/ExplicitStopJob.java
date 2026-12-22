package app.smartcarconnect.releasebridge;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
/** Retry only a recorded explicit stop, never start/permit/ingest or request GPS. */
public final class ExplicitStopJob extends JobService {
    private static final int ID=0x534344;
    private Object running;
    static void ensureScheduled(Context context){
        if(!PersonalLocationService.hasExplicitStop(context))return;
        try{
            JobScheduler scheduler=context.getSystemService(JobScheduler.class);
            if(scheduler==null||scheduler.getPendingJob(ID)!=null)return;
            scheduler.schedule(new JobInfo.Builder(ID,new ComponentName(context,ExplicitStopJob.class))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setBackoffCriteria(10000L,JobInfo.BACKOFF_POLICY_EXPONENTIAL).setPersisted(true).build());
        }catch(RuntimeException unavailable){/* Foreground retries remain available. */}
    }
    @Override public boolean onStartJob(JobParameters params){
        if(!PersonalLocationService.hasExplicitStop(this))return false;
        final Object run=new Object();running=run;
        new Thread(()->{
            boolean pending=PersonalLocationService.recoverExplicitStop(this)==PersonalLocationService.StopRecovery.PENDING;
            new android.os.Handler(getMainLooper()).post(()->{
                if(running!=run)return;
                running=null;jobFinished(params,pending);
            });
        },"scc-stop-only-job").start();
        return true;
    }
    @Override public boolean onStopJob(JobParameters params){running=null;return PersonalLocationService.hasExplicitStop(this);}
}
