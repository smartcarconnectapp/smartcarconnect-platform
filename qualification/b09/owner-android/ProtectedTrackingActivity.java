package app.smartcarconnect.b00syntheticpair;

import android.Manifest;
import android.app.*;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.*;
import android.text.InputType;
import android.util.Base64;
import android.view.View;
import android.view.WindowManager;
import android.widget.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import org.json.JSONArray;
import org.json.JSONObject;

/** Private DEV candidate. The website admits the driver; the Android key never enters the browser. */
public final class ProtectedTrackingActivity extends Activity {
    private static final String ENROLL_WEB="https://smartcarconnect.vercel.app/";
    private final Handler main=new Handler(Looper.getMainLooper());

    private TextView state,receipt;
    private Button enroll,verify,start,stop,withdraw;
    private boolean provisioned,checking,hasDevice,queuedControl;
    private long nextReconcile;
    private final Runnable refresh=new Runnable(){public void run(){
        if(!isFinishing()){
            if((queuedControl||ProtectedTrackingService.controlUi.pending())&&!checking&&!ProtectedTrackingService.working&&SystemClock.elapsedRealtime()>=nextReconcile)
                checkEnrollment(false);
            update();main.postDelayed(this,600);
        }
    }};
    private void update(){
        boolean working=ProtectedTrackingService.working;
        state.setText(ProtectedTrackingService.controlUi.label(ProtectedTrackingService.status));
        String now=ProtectedTrackingService.lastConfirmed;
        receipt.setText(now.isEmpty()?"ยังไม่ได้รับการยืนยันตำแหน่ง":"เซิร์ฟเวอร์ยืนยันตำแหน่งล่าสุด "+now);
        for(View view:new View[]{enroll,verify})view.setVisibility(provisioned?View.GONE:View.VISIBLE);
        enroll.setEnabled(!checking&&!working&&!ProtectedTrackingService.controlUi.withdrawalPending());
        verify.setEnabled(!checking&&!working);
        start.setEnabled(provisioned&&!working&&!checking&&!ProtectedTrackingService.controlUi.withdrawing());
        stop.setEnabled(working);
        withdraw.setVisibility(hasDevice?View.VISIBLE:View.GONE);
        withdraw.setEnabled(!checking);
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout layout=new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);layout.setPadding(24,24,24,24);
        ScrollView scroll=new ScrollView(this);scroll.addView(layout);setContentView(scroll);
        TextView title=new TextView(this);title.setText("SmartCarConnect GPS • DEV");title.setTextSize(21);layout.addView(title);
        TextView notice=new TextView(this);
        notice.setText("เก็บตำแหน่งทุก 5 นาทีเฉพาะเมื่อคุณเริ่มงานและเซิร์ฟเวอร์ยืนยันเวลางาน คุณหยุดได้จากแอปหรือการแจ้งเตือน");
        layout.addView(notice);
        enroll=new Button(this);enroll.setText("ลงทะเบียนผ่าน SmartCarConnect");layout.addView(enroll);
        verify=new Button(this);verify.setText("ตรวจการลงทะเบียน");layout.addView(verify);
        start=new Button(this);start.setText("เริ่มงาน");layout.addView(start);
        stop=new Button(this);stop.setText("หยุดงาน");layout.addView(stop);
        withdraw=new Button(this);withdraw.setText("ถอนความยินยอมเก็บตำแหน่งเวลางาน");layout.addView(withdraw);
        state=new TextView(this);receipt=new TextView(this);layout.addView(state);layout.addView(receipt);
        enroll.setOnClickListener(v->openPairing());
        verify.setOnClickListener(v->{if(getIntent()!=null&&getIntent().getData()!=null)redeemAccountIntent();else checkEnrollment(true);});
        start.setOnClickListener(v->new AlertDialog.Builder(this)
            .setTitle("อนุญาตให้ส่งตำแหน่งสำหรับรอบทดสอบนี้")
            .setMessage("มือถือจะส่งตำแหน่งประมาณทุก 5 นาทีในช่วงทดสอบของบัญชีเจ้าของรถนี้ แม้ล็อกจอ คุณกดหยุดหรือถอนความยินยอมได้ทุกเมื่อ")
            .setPositiveButton("ยินยอมและเริ่มงาน",(dialog,which)->startWork())
            .setNegativeButton("ยังไม่เริ่ม",null).show());
        stop.setOnClickListener(v->{
            queuedControl=true;nextReconcile=SystemClock.elapsedRealtime()+3000;
            startService(new Intent(this,ProtectedTrackingService.class).setAction(ProtectedTrackingService.STOP));
        });
        withdraw.setOnClickListener(v->new AlertDialog.Builder(this)
            .setMessage("ถอนความยินยอมเก็บตำแหน่งเวลางาน? โทรศัพท์จะหยุดเก็บทันที และต้องยืนยันการลงทะเบียนใหม่ก่อนใช้อีกครั้ง")
            .setPositiveButton("ถอนความยินยอม",(dialog,which)->withdrawConsent()).setNegativeButton("ยกเลิก",null).show());
        update();
    }
    @Override protected void onStart(){super.onStart();main.post(refresh);if(getIntent()!=null&&getIntent().getData()!=null)redeemAccountIntent();else checkEnrollment(false);}
    @Override protected void onStop(){main.removeCallbacks(refresh);super.onStop();}
    private void openPairing(){
        if(checking||ProtectedTrackingService.working||provisioned)return;
        try{
            ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
            if(vault.state().pending())throw new IllegalStateException("Pending work control");
            AccountPhoneHandoff pending=AccountPhoneHandoff.create();
            vault.accountHandoff(pending);
            startActivity(new Intent(Intent.ACTION_VIEW,pending.begin()));
        }catch(Exception e){ProtectedTrackingService.status="เปิดการเข้าสู่ระบบไม่ได้";update();}
    }
    @Override protected void onNewIntent(Intent intent){super.onNewIntent(intent);setIntent(intent);redeemAccountIntent();}
    private void redeemAccountIntent(){
        if(checking||ProtectedTrackingService.working||getIntent()==null||getIntent().getData()==null)return;
        Uri callback=getIntent().getData();
        try{
            ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
            AccountPhoneHandoff pending=vault.accountHandoff();
            String grant=pending==null?null:pending.grant(callback);
            if(grant==null){getIntent().setData(null);return;}
            checking=true;update();
            new Thread(()->{
                boolean passed=false;ProtectedTransport wire=new ProtectedTransport();
                try{
                    String[] parts=grant.split("\\.");
                    // The same exact credential is used on a short retry after a lost response.
                    if(vault.state().pending())throw new IllegalStateException("Pending work control");
                    String prefix="b01d."+parts[1]+"."+parts[2]+".";
                    String secret=pending.deviceSecret(grant);
                    String digest=ProtectedLifecycle.deviceDigest(parts[1],parts[2],secret);
                    String body=new JSONObject().put("grant",grant).put("verifier",pending.verifier).put("deviceDigest",digest).toString();
                    ProtectedTransport.Reply r=wire.redeemAccount(body);
                    if(r.ok()){vault.write(prefix+secret);vault.accountHandoff(null);passed=true;}
                }catch(Exception ignored){}finally{wire.close();}
                final boolean enrolled=passed;
                main.post(()->{
                    checking=false;
                    if(enrolled){
                        getIntent().setData(null);
                        ProtectedTrackingService.controlUi.newEnrollment();
                        checkEnrollment(true);
                    }else{
                        ProtectedTrackingService.status="ยังยืนยันโทรศัพท์ไม่ได้ กรุณากดตรวจสิทธิ์อีกครั้ง";
                        update();
                    }
                });
            },"scc-b09-account-redeem").start();
        }catch(Exception ignored){getIntent().setData(null);}
    }
    private void checkEnrollment(boolean explicit){
        if(checking||ProtectedTrackingService.working)return;
        checking=true;nextReconcile=SystemClock.elapsedRealtime()+15000;update();
        new Thread(()->{
            boolean has=false,pending=false,stopAcknowledged=false;String status="unavailable";
            ProtectedTransport http=new ProtectedTransport();
            try{
                ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
                has=vault.read()!=null;
                if(has){
                    ProtectedLifecycle lifecycle=new ProtectedLifecycle(this);
                    ProtectedLifecycle.StateResult stateResult=lifecycle.reconcile(http,true);
                    pending=stateResult.control.pending();
                    stopAcknowledged="confirmed".equals(stateResult.status)&&!stateResult.control.withdrawn();
                    if(stateResult.control.withdrawn())status=pending?"withdraw_wait":"withdrawn";
                    else if(pending)status="stop_wait";
                    else status=lifecycle.access(http,true).status;
                }else status="unenrolled";
            }catch(Exception ignored){
                try{
                    ProtectedControlState saved=new ProtectedDeviceVault(this).state();
                    pending=saved.pending();
                    if(saved.withdrawn())status=pending?"withdraw_wait":"withdrawn";
                    else if(pending)status="stop_wait";
                }catch(Exception ignored2){}
            }finally{http.close();}
            final String result=status;final boolean device=has,waiting=pending,stopped=stopAcknowledged;
            main.post(()->{
                checking=false;provisioned="ready".equals(result);hasDevice=device;queuedControl=waiting;
                if("withdraw_wait".equals(result))ProtectedTrackingService.controlUi.withdrawalPendingOnDisk();
                else if("withdrawn".equals(result))ProtectedTrackingService.controlUi.finishWithdrawal(true);
                else if("stop_wait".equals(result))ProtectedTrackingService.controlUi.finishStop(false);
                else if(stopped)ProtectedTrackingService.controlUi.finishStop(true);
                if(provisioned){ProtectedTrackingService.status="ลงทะเบียนแล้ว พร้อมเริ่มงาน";}
                else if("consent_required".equals(result))
                    ProtectedTrackingService.status="ยังไม่มีความยินยอมที่ใช้ได้ กรุณาลงทะเบียนและยืนยันอีกครั้ง";
                else if("revoked".equals(result))ProtectedTrackingService.status="โทรศัพท์นี้ถูกยกเลิกสิทธิ์แล้ว";
                else if("expired".equals(result))ProtectedTrackingService.status="สิทธิ์โทรศัพท์หมดอายุ กรุณาขอรหัสลงทะเบียนใหม่";
                else if(!waiting&&(device||explicit))ProtectedTrackingService.status="ยังตรวจสิทธิ์โทรศัพท์ไม่ได้ กรุณาเชื่อมต่อและลองใหม่";
                update();
            });
        },"scc-b01-enrollment-check").start();
    }
    private void withdrawConsent(){
        if(checking||!hasDevice)return;
        ProtectedTrackingService.controlUi.requestWithdrawal();
        if(ProtectedTrackingService.working)
            startService(new Intent(this,ProtectedTrackingService.class).setAction(ProtectedTrackingService.STOP));
        checking=true;provisioned=false;queuedControl=true;update();
        new Thread(()->{
            boolean confirmed=false;ProtectedTransport wire=new ProtectedTransport();
            try{confirmed="withdrawn".equals(new ProtectedLifecycle(this).withdraw(wire).control.action);}
            catch(Exception ignored){}finally{wire.close();}
            boolean ack=confirmed;
            main.post(()->{
                checking=false;queuedControl=!ack;nextReconcile=SystemClock.elapsedRealtime()+3000;
                ProtectedTrackingService.controlUi.finishWithdrawal(ack);
                update();
            });
        },"scc-b01-withdraw").start();
    }
    private void startWork(){
        if(!provisioned||ProtectedTrackingService.controlUi.withdrawing())return;
        if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},100);
            ProtectedTrackingService.status="อนุญาตตำแหน่งแบบแม่นยำ แล้วกดเริ่มงานอีกครั้ง";return;
        }
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},101);
            ProtectedTrackingService.status="อนุญาตการแจ้งเตือน แล้วกดเริ่มงานอีกครั้ง";return;
        }
        try{startForegroundService(new Intent(this,ProtectedTrackingService.class).setAction(ProtectedTrackingService.START));}
        catch(RuntimeException e){ProtectedTrackingService.status="ไม่ได้เริ่มงาน: เปิดบริการ GPS ไม่สำเร็จ";}
    }
}
