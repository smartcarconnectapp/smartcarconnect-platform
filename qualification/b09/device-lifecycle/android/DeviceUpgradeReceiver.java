package app.smartcarconnect.b09stagingdevice;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class DeviceUpgradeReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context,Intent intent){
        if(intent!=null&&Intent.ACTION_MY_PACKAGE_REPLACED.equals(intent.getAction()))
            DeviceMaintenanceJob.ensureScheduled(context);
    }
}
