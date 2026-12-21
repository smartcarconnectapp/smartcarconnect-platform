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
    private static final String STOP_CONFIRMED="หยุดแชร์ตำแหน่งแล้ว (เซิร์ฟเวอร์ยืนยัน)";
    private static final String STOP_UNKNOWN="เครื่องนี้ไม่ได้แชร์ตำแหน่งของรถคันนี้อยู่ แต่ยังยืนยันการหยุดจากเซิร์ฟเวอร์ไม่ได้ ดูสถานะล่าสุดที่หน้ารถ";
    private final PersonalDeviceEnrollment enrollment=new PersonalDeviceEnrollment();
    private final android.os.Handler ui=new android.os.Handler(android.os.Looper.getMainLooper());
    @Override public void onDestroy(){ui.removeCallbacksAndMessages(null);enrollment.close();super.onDestroy();}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        DeviceMaintenanceJob.ensureScheduled(this);
        render();
    }
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);ui.removeCallbacksAndMessages(null);enrollment.close();setIntent(i);render();}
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
        if(s.kind==PhoneLocationKind.COMPANY)title.setText("แชร์ตำแหน่งรถบริษัท");
        else if(s.kind==PhoneLocationKind.PERSONAL_GUEST)title.setText("แชร์ตำแหน่งรถที่ได้รับอนุญาต");
        boolean thisCar=PersonalLocationService.isSharingFor(s.kind,s.vehicle,s.period,s.garage);
        if("stop".equals(s.action)&&!thisCar){
            if(PersonalLocationService.hasRecentConfirmedStop(s.kind,s.vehicle,s.period,s.garage)){
                detail.setText(STOP_CONFIRMED);
            }else if(!PersonalLocationService.hasPendingStopFor(this,s.kind,s.vehicle,s.period,s.garage)){
                detail.setText(STOP_UNKNOWN);
            }else{
                detail.setText("เครื่องนี้ไม่ได้ส่งตำแหน่งของรถคันนี้แล้ว แต่เซิร์ฟเวอร์ยังไม่ได้ยืนยันคำสั่งหยุด");
                Button recover=new Button(this);recover.setText("ส่งคำสั่งหยุดอีกครั้ง");box.addView(recover);
                recover.setOnClickListener(v->{
                    recover.setEnabled(false);detail.setText("กำลังขอยืนยันการหยุดแชร์จากเซิร์ฟเวอร์");
                    new Thread(()->{
                        var result=PersonalLocationService.recoverPendingStop(getApplicationContext(),s.kind,s.vehicle,s.period,s.garage);
                        ui.post(()->{
                            if(isFinishing()||isDestroyed()||getIntent()!=i)return;
                            if(result==PersonalLocationService.StopRecovery.CONFIRMED||
                                PersonalLocationService.hasRecentConfirmedStop(s.kind,s.vehicle,s.period,s.garage))
                                detail.setText(STOP_CONFIRMED);
                            else if(result==PersonalLocationService.StopRecovery.NO_MATCH)
                                detail.setText(STOP_UNKNOWN);
                            else{detail.setText("ยังไม่ได้รับการยืนยันคำสั่งหยุด ลองใหม่เมื่อเชื่อมต่อได้");recover.setEnabled(true);}
                        });
                    },"scc-scoped-stop-recovery").start();
                });
            }
            box.addView(done);setContentView(box);return;
        }
        if("start".equals(s.action)&&thisCar){detail.setText("โทรศัพท์เครื่องนี้กำลังแชร์ตำแหน่งรถคันนี้");box.addView(done);setContentView(box);return;}
        detail.setText(thisCar?"โทรศัพท์กำลังแชร์ตำแหน่งสำหรับรถที่เลือก":s.kind==PhoneLocationKind.COMPANY?
            "ส่งตำแหน่งจากโทรศัพท์ให้ผู้มีสิทธิ์ของบริษัทสำหรับรถที่เลือกเท่านั้น จนกว่าคุณจะหยุดแชร์หรือหมดเวลา":
            "ส่งพิกัดจากโทรศัพท์ให้เจ้าของรถที่เลือกเท่านั้น จนกว่าคุณจะหยุดแชร์หรือหมดเวลา");
        final String watchDisclosure=" เมื่อยินยอม ระบบจะตรวจนอกเส้นทางถ้าเปิดโหมดนั้น เจ้าของดูประวัติเฉพาะเที่ยวนี้ได้ไม่เกิน 24 ชั่วโมง จุดใหม่จะไม่ถูกเก็บหลังหยุดแชร์";
        if(s.watch)detail.append(watchDisclosure);
        Button action=new Button(this);action.setText(thisCar?"หยุดแชร์ตำแหน่ง":"ยินยอมและเริ่มแชร์ตำแหน่ง");box.addView(action);
        boolean guestStart=s.kind==PhoneLocationKind.PERSONAL_GUEST&&"start".equals(s.action);
        if(guestStart&&PersonalLocationService.isSharing()){
            detail.setText("กำลังแชร์ตำแหน่งของรถอีกคันอยู่ กรุณาหยุดรอบนั้นก่อน");box.addView(done);setContentView(box);return;
        }
        final GuestLocationAudience[] disclosed={null};
        Button retryAudience=new Button(this);retryAudience.setText("ตรวจผู้รับตำแหน่งอีกครั้ง");
        retryAudience.setVisibility(android.view.View.GONE);if(guestStart)box.addView(retryAudience);
        Runnable loadAudience=()->{
            disclosed[0]=null;action.setEnabled(false);retryAudience.setVisibility(android.view.View.GONE);
            detail.setText("กำลังตรวจผู้รับตำแหน่งจาก SmartCarConnect");
            new Thread(()->{
                var result=PersonalLocationService.queryGuestAudience(getApplicationContext(),s.vehicle,s.period,s.garage);
                ui.post(()->{
                    if(isFinishing()||isDestroyed()||getIntent()!=i)return;
                    if(result==null){
                        detail.setText("ยังยืนยันเจ้าของรถไม่ได้ กรุณาตรวจคำเชิญหรือการเชื่อมโทรศัพท์บน SmartCarConnect ก่อน");
                        retryAudience.setVisibility(android.view.View.VISIBLE);return;
                    }
                    disclosed[0]=result;
                    detail.setText("ส่งตำแหน่งจากโทรศัพท์นี้ให้ "+result.ownerLabel+" (เจ้าของรถ) เฉพาะรถที่เลือก จนกว่าคุณจะหยุดแชร์หรือหมดเวลา"+(s.watch?watchDisclosure:""));
                    action.setEnabled(true);
                });
            },"scc-guest-location-audience").start();
        };
        retryAudience.setOnClickListener(v->loadAudience.run());
        action.setOnClickListener(v->{
            if("stop".equals(s.action)){
                if(!PersonalLocationService.stopFromApp(this,s.kind,s.vehicle,s.period,s.garage)){render();return;}
                action.setEnabled(false);detail.setText("กำลังรอเซิร์ฟเวอร์ยืนยันการหยุดแชร์ตำแหน่ง");
                Button cancelStart=new Button(this);
                cancelStart.setText("ยกเลิกเริ่มแชร์");
                box.addView(cancelStart);
                cancelStart.setOnClickListener(ignored->{
                    cancelStart.setEnabled(false);
                    PersonalLocationService.cancelStartFromApp(this,s.kind,s.vehicle,s.period,s.garage);
                    detail.setText("กำลังยกเลิกการเริ่มแชร์");
                });
                long by=android.os.SystemClock.elapsedRealtime()+3_000L;
                ui.post(new Runnable(){public void run(){
                    if(isFinishing()||isDestroyed()||getIntent()!=i)return;
                    if(!PersonalLocationService.isSharingFor(s.kind,s.vehicle,s.period,s.garage)){render();return;}
                    if(android.os.SystemClock.elapsedRealtime()<by){ui.postDelayed(this,250L);return;}
                    detail.setText("ยังไม่ได้รับการยืนยันว่าหยุดแชร์แล้ว ดูสถานะล่าสุดที่หน้ารถ");
                }});
                return;
            }
            if(PersonalLocationService.isSharingFor(s.kind,s.vehicle,s.period,s.garage))return;
            if(PersonalLocationService.isSharing()){detail.setText("กำลังแชร์ตำแหน่งของรถอีกคันอยู่ กรุณาหยุดรอบนั้นก่อน");return;}
            GuestLocationAudience guest=disclosed[0];
            if(guestStart&&(guest==null||!guest.availableFor(s.vehicle,s.period,s.garage,android.os.SystemClock.elapsedRealtime()))){
                loadAudience.run();return; // Consent requires a fresh second tap after the recipient is shown.
            }
            // The service verifies or renews the credential off the UI thread before asking for a share lease.
            if(!new ProtectedDeviceVault(this).hasStoredDurable()){
                detail.setText("ยังไม่ได้เชื่อมโทรศัพท์เครื่องนี้กับ SmartCarConnect");return;
            }
            if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
                requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},83);return;
            }
            if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
                requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},84);return;
            }
            if(!getSystemService(NotificationManager.class).areNotificationsEnabled()){
                detail.setText("เปิดการแจ้งเตือนของ SmartCarConnect เพื่อให้กดหยุดแชร์ได้");return;
            }
            if(PersonalLocationService.beginAfterUserConsent(this,s.kind,s.vehicle,s.period,s.garage,guest,s.watch)){
                action.setEnabled(false); detail.setText("กำลังรอระบบยืนยันการแชร์ตำแหน่ง");
                Button cancelStart=new Button(this);
                cancelStart.setText("ยกเลิกเริ่มแชร์");
                box.addView(cancelStart);
                cancelStart.setOnClickListener(ignored->{
                    cancelStart.setEnabled(false);
                    PersonalLocationService.cancelStartFromApp(this,s.kind,s.vehicle,s.period,s.garage);
                    detail.setText("กำลังยกเลิกการเริ่มแชร์");
                });
                long by=android.os.SystemClock.elapsedRealtime()+3_000L;
                ui.post(new Runnable(){public void run(){
                    if(isFinishing()||isDestroyed())return;
                    if(PersonalLocationService.confirmedFor(s.kind,s.vehicle,s.period,s.garage)){finish();return;}
                    if(PersonalLocationService.isSharingFor(s.kind,s.vehicle,s.period,s.garage)||
                        android.os.SystemClock.elapsedRealtime()<by){
                        if(cancelStart.isEnabled()&&PersonalLocationService.waitingForNetworkFor(s.kind,s.vehicle,s.period,s.garage))
                            detail.setText("รอสัญญาณเพื่อเริ่มแชร์ตำแหน่ง");
                        ui.postDelayed(this,250L);return;
                    }
                    box.removeView(cancelStart);
                    detail.setText(cancelStart.isEnabled()?"ยังไม่ได้รับการยืนยันการแชร์ตำแหน่ง":"ยกเลิกการเริ่มแชร์แล้ว");
                    if(!PersonalLocationService.isSharing())action.setEnabled(true);
                }});
            }else detail.setText("ยังเริ่มแชร์ตำแหน่งไม่ได้");
        });
        box.addView(done);setContentView(box);
        if(guestStart)loadAudience.run();
    }
}
