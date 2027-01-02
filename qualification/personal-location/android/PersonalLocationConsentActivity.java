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

/** Legacy links confirm locally. A Home command must be claimed by this paired phone. */
public final class PersonalLocationConsentActivity extends Activity {
    private static final String STOP_CONFIRMED="หยุดแชร์ตำแหน่งแล้ว (เซิร์ฟเวอร์ยืนยัน)";
    private static final String STOP_UNKNOWN="เครื่องนี้ไม่ได้แชร์ตำแหน่งของรถคันนี้อยู่ แต่ยังยืนยันการหยุดจากเซิร์ฟเวอร์ไม่ได้ ดูสถานะล่าสุดที่หน้ารถ";
    private final PersonalDeviceEnrollment enrollment=new PersonalDeviceEnrollment();
    private final android.os.Handler ui=new android.os.Handler(android.os.Looper.getMainLooper());
    private static final int HOME_LOCATION_PERMISSION=183, HOME_NOTIFICATION_PERMISSION=184;
    private ProtectedTransport homeTransport;
    private EdgeLocalHistoryView edgeHistory;
    private HomeShareCommand pendingHome;
    private GuestLocationAudience homeAudience;
    private boolean homeWaitingPermission,homeEdgeOffered,homeEdgePrompt,homeRoutineOffered,homeRoutinePrompt,homeRoutineAnswered,homeRoutineConsent;
    private String homeEdgeDevice;
    private long homeDeadline;
    private TextView homeDetail;
    private LinearLayout homeBox;

    private void clearHome(){
        if(edgeHistory!=null){edgeHistory.close();edgeHistory=null;}
        if(homeTransport!=null){homeTransport.close();homeTransport=null;}
        pendingHome=null;homeAudience=null;homeWaitingPermission=false;homeEdgeOffered=false;homeEdgePrompt=false;homeRoutineOffered=false;homeRoutinePrompt=false;homeRoutineAnswered=false;homeRoutineConsent=false;homeEdgeDevice=null;homeDetail=null;homeBox=null;
    }
    @Override protected void onStop(){super.onStop();if(edgeHistory!=null){edgeHistory.close();finish();}}
    @Override public void onDestroy(){ui.removeCallbacksAndMessages(null);enrollment.close();clearHome();super.onDestroy();}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        DeviceMaintenanceJob.ensureScheduled(this);ExplicitStopJob.ensureScheduled(this);
        render();
    }
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);ui.removeCallbacksAndMessages(null);enrollment.close();clearHome();setIntent(i);render();}
    private void render(){
        Intent i=getIntent();
        String history=i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null?EdgeArchiveScope.request(i.getData().toString()):null;
        if(history!=null){edgeHistory=new EdgeLocalHistoryView(this,history);return;}
        if(i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null&&"https://smartcarconnect.vercel.app/gps/phone.html?archiveSettings=1".equals(i.getData().toString())){renderArchiveSettings();return;}
        final PersonalPhoneLink s=i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null
            ?PersonalPhoneLink.parse(i.getData().toString()):null;
        LinearLayout box=new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        int px=(int)(20*getResources().getDisplayMetrics().density);box.setPadding(px,px,px,px);
        TextView title=new TextView(this);title.setTextSize(22);title.setText("แชร์ตำแหน่งรถส่วนตัว");box.addView(title);
        TextView detail=new TextView(this);detail.setTextSize(16);box.addView(detail);
        Button done=new Button(this);done.setText("กลับ SmartCarConnect");done.setOnClickListener(v->finish());
        String home=i!=null&&Intent.ACTION_VIEW.equals(i.getAction())&&i.getData()!=null
            ?PersonalPhoneLink.homeShareRequestId(i.getData().toString()):null;
        if(home!=null){renderHome(home,i,box,title,detail,done);return;}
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
                    if(!PersonalLocationService.requestExplicitStop(this,s.kind,s.vehicle,s.period,s.garage)){detail.setText(STOP_UNKNOWN);return;}
                    recover.setEnabled(false);detail.setText("กำลังขอยืนยันการหยุดแชร์จากเซิร์ฟเวอร์");
                    new Thread(()->{
                        var result=PersonalLocationService.recoverExplicitStop(getApplicationContext());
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
    private void renderArchiveSettings(){
        LinearLayout box=new LinearLayout(this);box.setOrientation(LinearLayout.VERTICAL);
        int px=(int)(20*getResources().getDisplayMetrics().density);box.setPadding(px,px,px,px);
        TextView line=new TextView(this);line.setTextSize(16);box.addView(line);
        Button done=new Button(this);done.setText("กลับ SmartCarConnect");done.setOnClickListener(v->finish());box.addView(done);setContentView(box);
        if(PersonalLocationService.isSharing()){line.setText("หยุดแชร์ก่อนเปลี่ยนการเก็บประวัติบนเครื่อง");return;}
        line.setText("เมื่อยืนยันแชร์สำเร็จ มือถือจะเก็บ GPS แบบเข้ารหัสไม่เกิน 30 วัน แม้เน็ตหลุดจะเก็บต่อเฉพาะรอบที่เปิดไว้ ไม่เกิน 8 ชั่วโมง หรือจนหยุดแชร์ หากมีการถอนสิทธิ์จากที่อื่น เครื่องอาจยังไม่ทราบจนต่อเน็ตได้ ระบบจะตรวจสิทธิ์ก่อนส่งประวัติอัตโนมัติ การเปลี่ยนตัวเลือกไม่ลบประวัติเดิม");
        new Thread(()->{
            String p=null;try{p=DurableDeviceRenewal.prefix(new ProtectedDeviceVault(this).readDurable());}catch(Exception ignored){}
            final String prefix=p;final Intent target=getIntent();
            ui.post(()->{
                if(isFinishing()||isDestroyed()||getIntent()!=target)return;
                if(prefix==null){line.setText("ยังไม่ได้เชื่อมโทรศัพท์เครื่องนี้");return;}
                for(boolean choice:new boolean[]{true,false}){
                    Button b=new Button(this);b.setText(choice?"เก็บประวัติ 30 วัน":"แชร์แบบเดิม ไม่เก็บเพิ่ม");
                    b.setOnClickListener(v->{if(!PersonalLocationService.isSharing()&&EdgeArchiveConsent.save(this,prefix,choice))finish();});
                    box.addView(b);
                }
            });
        },"scc-edge-archive-settings").start();
    }
    private void renderHome(String id,Intent target,LinearLayout box,TextView title,TextView detail,Button done){
        title.setText("แชร์ตำแหน่ง SmartCarConnect");
        detail.setText("กำลังตรวจคำสั่งจากหน้ารถ");
        box.addView(done);setContentView(box);
        homeBox=box;homeDetail=detail;
        ProtectedTransport wire=new ProtectedTransport();homeTransport=wire;
        final android.content.Context context=getApplicationContext();
        new Thread(()->{
            HomeShareCommand command=null;GuestLocationAudience audience=null;
            boolean edgeOffered=false,routineOffered=false;String edgeDevice=null;
            try{
                String credential;
                synchronized(ProtectedDeviceVault.ACCESS_LOCK){credential=new ProtectedDeviceVault(context).readDurable();}
                if(DurableDeviceRenewal.prefix(credential)!=null){
                    ProtectedTransport.Reply reply=wire.claimHomeShare(id,credential);
                    org.json.JSONObject data=reply.ok()?reply.data.optJSONObject("command"):null;
                    if(data!=null){
                        edgeOffered=data.optInt("edgeArchiveVersion",0)==1;routineOffered=edgeOffered&&data.optInt("routineRouteVersion",0)==1;edgeDevice=DurableDeviceRenewal.prefix(credential);
                        command=HomeShareCommand.parse(data.opt("kind"),data.opt("vehicleId"),data.opt("periodId"),
                            data.opt("scopeId"),data.opt("action"),data.isNull("audienceOwnerId")?null:data.opt("audienceOwnerId"));
                        if(command!=null&&"start".equals(command.action)&&command.kind==PhoneLocationKind.PERSONAL_GUEST)
                            audience=PersonalLocationService.queryGuestAudience(context,command.vehicle,command.period,command.scope);
                    }
                }
            }catch(Exception rejected){command=null;}
            finally{wire.close();}
            final HomeShareCommand verified=command;
            final GuestLocationAudience disclosed=audience;
            final boolean edgeCapability=edgeOffered,routineCapability=routineOffered;final String edgePrefix=edgeDevice;
            ui.post(()->{
                if(isFinishing()||isDestroyed()||getIntent()!=target||homeTransport!=wire)return;
                homeTransport=null;
                if(verified==null){detail.setText("ยังยืนยันคำสั่งไม่ได้ กลับไปที่การ์ดรถแล้วลองใหม่");return;}
                if("stop".equals(verified.action)){
                    if(PersonalLocationService.hasRecentConfirmedStop(verified.kind,verified.vehicle,verified.period,verified.scope)){finish();return;}
                    if(!PersonalLocationService.requestExplicitStop(this,verified.kind,verified.vehicle,verified.period,verified.scope)){
                        detail.setText(STOP_UNKNOWN);return;
                    }
                    detail.setText("กำลังรอยืนยันการหยุดแชร์จากเซิร์ฟเวอร์");
                    awaitHomeStop(verified,target,detail,android.os.SystemClock.elapsedRealtime()+15000L);
                    return;
                }
                if(!verified.matchesAudience(disclosed,android.os.SystemClock.elapsedRealtime())){
                    detail.setText("ยังยืนยันผู้รับตำแหน่งไม่ได้ กลับไปที่การ์ดรถ");return;
                }
                pendingHome=verified;homeAudience=disclosed;homeEdgeOffered=edgeCapability;homeRoutineOffered=routineCapability;homeRoutineAnswered=false;homeRoutineConsent=false;homeRoutinePrompt=false;homeEdgeDevice=edgePrefix;homeDeadline=android.os.SystemClock.elapsedRealtime()+30_000L;
                continueHomeStart();
            });
        },"scc-home-share-claim").start();
    }
    private void awaitHomeStop(HomeShareCommand c,Intent target,TextView detail,long until){
        if(isFinishing()||isDestroyed()||getIntent()!=target)return;
        if(PersonalLocationService.hasRecentConfirmedStop(c.kind,c.vehicle,c.period,c.scope)){finish();return;}
        if(android.os.SystemClock.elapsedRealtime()>=until){
            detail.setText("กำลังรอส่งคำสั่งหยุดให้เซิร์ฟเวอร์เมื่อเชื่อมต่อได้");
            return;
        }
        final android.content.Context context=getApplicationContext();
        new Thread(()->{
            var result=PersonalLocationService.recoverExplicitStop(context);
            ui.postDelayed(()->{
                if(isFinishing()||isDestroyed()||getIntent()!=target)return;
                if(result==PersonalLocationService.StopRecovery.NO_MATCH&&
                    !PersonalLocationService.hasRecentConfirmedStop(c.kind,c.vehicle,c.period,c.scope)){
                    detail.setText(STOP_UNKNOWN);return;
                }
                awaitHomeStop(c,target,detail,until);
            },500);
        },"scc-home-stop-recovery").start();
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused)continueHomeStart();
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] grants){
        super.onRequestPermissionsResult(code,permissions,grants);
        if((code!=HOME_LOCATION_PERMISSION&&code!=HOME_NOTIFICATION_PERMISSION)||!homeWaitingPermission||pendingHome==null)return;
        homeWaitingPermission=false;
        if((code==HOME_LOCATION_PERMISSION&&checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED)||
           (code==HOME_NOTIFICATION_PERMISSION&&Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)){
            pendingHome=null;homeAudience=null;homeDetail.setText("ยังไม่ได้อนุญาต จึงยังไม่ได้แชร์ตำแหน่ง");return;
        }
        continueHomeStart();
    }
    private void continueHomeStart(){
        final HomeShareCommand c=pendingHome;
        if(c==null||homeWaitingPermission||isFinishing()||isDestroyed()||!hasWindowFocus())return;
        long now=android.os.SystemClock.elapsedRealtime();
        if(now>=homeDeadline||!c.matchesAudience(homeAudience,now)){
            pendingHome=null;homeAudience=null;homeDetail.setText("คำสั่งหมดอายุ กลับไปที่การ์ดรถแล้วลองใหม่");return;
        }
        if(PersonalLocationService.isSharing()){
            pendingHome=null;homeAudience=null;
            if(PersonalLocationService.confirmedFor(c.kind,c.vehicle,c.period,c.scope)){finish();return;}
            homeDetail.setText("มีการแชร์ตำแหน่งอยู่แล้ว ตรวจที่การ์ดรถก่อนเริ่มใหม่");return;
        }
        if(homeEdgeOffered&&homeEdgeDevice!=null&&EdgeArchiveConsent.read(this,homeEdgeDevice)==null){
            if(homeEdgePrompt)return;
            homeEdgePrompt=true;
            final String prefix=homeEdgeDevice;
            new android.app.AlertDialog.Builder(this)
                .setTitle("เก็บประวัติตำแหน่งบนโทรศัพท์")
                .setMessage("เมื่อยืนยันแชร์สำเร็จ มือถือจะเก็บ GPS แบบเข้ารหัสไม่เกิน 30 วัน แม้เน็ตหลุดจะเก็บต่อเฉพาะรอบที่เปิดไว้ ไม่เกิน 8 ชั่วโมง หรือจนหยุดแชร์ หากมีการถอนสิทธิ์จากที่อื่น เครื่องอาจยังไม่ทราบจนต่อเน็ตได้ ระบบจะตรวจสิทธิ์ก่อนส่งประวัติอัตโนมัติ")
                .setPositiveButton("เก็บ 30 วัน",(dialog,which)->{
                    if(pendingHome!=c||isFinishing()||isDestroyed())return;
                    if(!EdgeArchiveConsent.save(this,prefix,true))homeEdgeOffered=false;
                    homeEdgePrompt=false;ui.postDelayed(this::continueHomeStart,100);
                })
                .setNegativeButton("แชร์แบบเดิม",(dialog,which)->{
                    if(pendingHome!=c||isFinishing()||isDestroyed())return;
                    EdgeArchiveConsent.save(this,prefix,false);homeEdgeOffered=false;
                    homeEdgePrompt=false;ui.postDelayed(this::continueHomeStart,100);
                }).setCancelable(false).show();
            return;
        }
        // Only a verified, configured routine route offer may ask the driver.
        // Declining leaves ordinary sharing available; no persisted blanket consent.
        if(homeRoutineOffered&&homeEdgeOffered&&homeEdgeDevice!=null&&Boolean.TRUE.equals(EdgeArchiveConsent.read(this,homeEdgeDevice))&&!homeRoutineAnswered){
            if(homeRoutinePrompt)return;
            homeRoutinePrompt=true;
            new android.app.AlertDialog.Builder(this)
                .setTitle("แชร์ตำแหน่งและเฝ้าระวังเส้นทาง")
                .setMessage("เจ้าของรถกำหนดเส้นทางประจำไว้ หากคุณยินยอม ระบบจะใช้พิกัดที่แชร์ในรอบนี้เพื่อตรวจการออกนอกเส้นทางและแจ้งเตือนเจ้าของรถ ไม่เพิ่มความถี่ส่งพิกัด คุณยังแชร์ตามปกติได้โดยไม่เปิดการเฝ้าระวัง")
                .setPositiveButton("แชร์และเฝ้าระวัง",(dialog,which)->{
                    if(pendingHome!=c||isFinishing()||isDestroyed())return;
                    homeRoutineAnswered=true;homeRoutineConsent=true;homeRoutinePrompt=false;ui.postDelayed(this::continueHomeStart,100);
                })
                .setNegativeButton("แชร์ตามปกติ",(dialog,which)->{
                    if(pendingHome!=c||isFinishing()||isDestroyed())return;
                    homeRoutineAnswered=true;homeRoutineConsent=false;homeRoutinePrompt=false;ui.postDelayed(this::continueHomeStart,100);
                }).setCancelable(false).show();
            return;
        }
        if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
            homeWaitingPermission=true;
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},HOME_LOCATION_PERMISSION);return;
        }
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
            homeWaitingPermission=true;requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},HOME_NOTIFICATION_PERMISSION);return;
        }
        boolean edgeArchive=homeEdgeOffered&&Boolean.TRUE.equals(EdgeArchiveConsent.read(this,homeEdgeDevice));
        GuestLocationAudience audience=homeAudience;pendingHome=null;homeAudience=null;
        if(!getSystemService(NotificationManager.class).areNotificationsEnabled()){
            homeDetail.setText("เปิดการแจ้งเตือนของ SmartCarConnect เพื่อให้กดหยุดแชร์ได้");return;
        }
        if(!PersonalLocationService.beginAfterUserConsent(this,c.kind,c.vehicle,c.period,c.scope,audience,false,edgeArchive,edgeArchive&&homeRoutineOffered&&homeRoutineAnswered&&homeRoutineConsent)){
            homeDetail.setText("ยังเริ่มแชร์ไม่ได้ กลับไปที่การ์ดรถ");return;
        }
        final Intent target=getIntent();
        final TextView detail=homeDetail;
        detail.setText("กำลังรอระบบยืนยันการแชร์ตำแหน่ง");
        final Button cancel=new Button(this);cancel.setText("ยกเลิกเริ่มแชร์");homeBox.addView(cancel);
        cancel.setOnClickListener(v->{
            cancel.setEnabled(false);PersonalLocationService.cancelStartFromApp(this,c.kind,c.vehicle,c.period,c.scope);
            detail.setText("กำลังยกเลิกการเริ่มแชร์");
        });
        long until=now+4_000L;
        ui.post(new Runnable(){public void run(){
            if(isFinishing()||isDestroyed()||getIntent()!=target)return;
            if(PersonalLocationService.confirmedFor(c.kind,c.vehicle,c.period,c.scope)){finish();return;}
            if(PersonalLocationService.isSharingFor(c.kind,c.vehicle,c.period,c.scope)||android.os.SystemClock.elapsedRealtime()<until){
                if(cancel.isEnabled()&&PersonalLocationService.waitingForNetworkFor(c.kind,c.vehicle,c.period,c.scope))
                    detail.setText("รอสัญญาณเพื่อเริ่มแชร์ตำแหน่ง");
                ui.postDelayed(this,250L);return;
            }
            cancel.setVisibility(android.view.View.GONE);
            detail.setText(cancel.isEnabled()?"ยังไม่ได้รับการยืนยันการแชร์ตำแหน่ง":"ยกเลิกการเริ่มแชร์แล้ว");
        }});
    }
}
