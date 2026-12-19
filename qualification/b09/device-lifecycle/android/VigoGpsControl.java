package app.smartcarconnect.b09stagingdevice;

import android.Manifest;
import android.app.Activity;
import android.app.NotificationManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

final class VigoGpsControl {
    static void render(Activity a){
        LinearLayout root=new LinearLayout(a);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad=(int)(20*a.getResources().getDisplayMetrics().density);
        root.setPadding(pad,pad,pad,pad);
        TextView title=new TextView(a);title.setTextSize(24);title.setText("แชร์ตำแหน่ง Vigo");
        TextView status=new TextView(a);status.setTextSize(16);
        Button toggle=new Button(a),back=new Button(a);back.setText("กลับหน้ารถ");
        root.addView(title);root.addView(status);root.addView(toggle);root.addView(back);
        a.setContentView(root);
        Handler h=new Handler(Looper.getMainLooper());
        Runnable render=new Runnable(){public void run(){
            if(a.isDestroyed()||!root.isAttachedToWindow())return;
            toggle.setText(VigoGpsService.active()?"หยุดแชร์ตำแหน่ง":"เริ่มแชร์ตำแหน่ง");
            h.postDelayed(this,750);
            status.setText(VigoGpsService.message);
        }};
        root.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View v){h.removeCallbacks(render);h.post(render);}
            public void onViewDetachedFromWindow(View v){h.removeCallbacks(render);}
        });
        h.post(render);
        back.setOnClickListener(v->a.finish());
        toggle.setOnClickListener(v->{
            if(VigoGpsService.active()){
                if(a.stopService(new Intent(a,VigoGpsService.class)))status.setText("หยุดรับตำแหน่งบนโทรศัพท์แล้ว");
                return;
            }
            if(a.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
                a.requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},91);
                return;
            }
            NotificationManager notifications=a.getSystemService(NotificationManager.class);
            if(Build.VERSION.SDK_INT>=33&&a.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
                a.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},92);
                return;
            }
            if(!notifications.areNotificationsEnabled()){VigoGpsService.message="เปิดการแจ้งเตือนของแอปก่อนเพื่อให้หยุดแชร์ได้";return;}
            try{a.startForegroundService(new Intent(a,VigoGpsService.class));}
            catch(RuntimeException err){VigoGpsService.message="ยังเริ่มแชร์ไม่ได้";}
        });
    }
}
