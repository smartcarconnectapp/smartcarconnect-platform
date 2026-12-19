package app.smartcarconnect.releasebridge;

import android.Manifest;
import android.app.Activity;
import android.app.NotificationManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** No launcher, no automatic start. Android only opens a confirmation screen. */
public final class PersonalLocationConsentActivity extends Activity {
    private final PersonalDeviceEnrollment enrollment=new PersonalDeviceEnrollment();
    @Override public void onDestroy(){enrollment.close();super.onDestroy();}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        render();
    }
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);enrollment.close();setIntent(i);render();}
    private void render(){
        Intent i=getIntent();
        final PersonalPhoneLink s=i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null
            ?PersonalPhoneLink.parse(i.getData().toString()):null;
        LinearLayout box=new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        int px=(int)(20*getResources().getDisplayMetrics().density);box.setPadding(px,px,px,px);
        TextView title=new TextView(this);title.setTextSize(22);title.setText("แชร์ตำแหน่งรถส่วนตัว");box.addView(title);
        TextView detail=new TextView(this);detail.setTextSize(16);box.addView(detail);
        Button done=new Button(this);done.setText("กลับ SmartCarConnect");done.setOnClickListener(v->finish());
        String attempt=i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null
            ?PersonalPhoneLink.enrollmentAttempt(i.getData().toString()):null;
        if(attempt!=null){
            title.setText("เชื่อมโทรศัพท์");
            if(PersonalLocationService.isSharing()){detail.setText("กรุณาหยุดแชร์ตำแหน่งก่อนเชื่อมโทรศัพท์");box.addView(done);}
            else enrollment.render(this,attempt,box,detail,done);
            setContentView(box);return;
        }
        if(s==null){detail.setText("ลิงก์นี้ไม่ตรงกับหน้ารถใน SmartCarConnect");box.addView(done);setContentView(box);return;}
        boolean thisCar=PersonalLocationService.isSharingFor(s.vehicle,s.period,s.garage);
        detail.setText(thisCar?"โทรศัพท์กำลังแชร์ตำแหน่งสำหรับรถที่เลือก":"ส่งพิกัดจากโทรศัพท์ให้เจ้าของรถที่เลือกเท่านั้น จนกว่าคุณจะหยุดแชร์หรือหมดเวลา");
        Button action=new Button(this);action.setText(thisCar?"หยุดแชร์ตำแหน่ง":"ยินยอมและเริ่มแชร์ตำแหน่ง");box.addView(action);
        action.setOnClickListener(v->{
            if(PersonalLocationService.isSharingFor(s.vehicle,s.period,s.garage)){PersonalLocationService.stopFromApp(this);finish();return;}
            if(PersonalLocationService.isSharing()){detail.setText("กำลังแชร์ตำแหน่งของรถอีกคันอยู่ กรุณาหยุดรอบนั้นก่อน");return;}
            try{
                synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                    if(DurableDeviceRenewal.prefix(new ProtectedDeviceVault(this).readDurable())==null){
                        detail.setText("ยังไม่ได้เชื่อมโทรศัพท์เครื่องนี้กับ SmartCarConnect");return;
                    }
                }
            }catch(Exception storage){detail.setText("ยังตรวจสิทธิ์โทรศัพท์เครื่องนี้ไม่ได้");return;}
            if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
                requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},83);return;
            }
            if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
                requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},84);return;
            }
            if(!getSystemService(NotificationManager.class).areNotificationsEnabled()){
                detail.setText("เปิดการแจ้งเตือนของ SmartCarConnect เพื่อให้กดหยุดแชร์ได้");return;
            }
            if(PersonalLocationService.beginAfterUserConsent(this,s.vehicle,s.period,s.garage))finish();
            else detail.setText("ยังเริ่มแชร์ตำแหน่งไม่ได้");
        });
        box.addView(done);setContentView(box);
    }
}
