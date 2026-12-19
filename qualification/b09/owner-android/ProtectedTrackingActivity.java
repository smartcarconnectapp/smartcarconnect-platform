package app.smartcarconnect.b00syntheticpair;

import android.Manifest;
import android.app.*;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import android.view.View;
import android.view.WindowManager;
import android.widget.*;
import org.json.JSONObject;

/** Private DEV candidate. The website admits the driver; the Android key never enters the browser. */
public final class ProtectedTrackingActivity extends Activity {
    private static final long RECEIPT_STALE_MS=7*60_000L;
    private static final DateTimeFormatter RECEIPT_TIME=DateTimeFormatter.ofPattern("HH:mm น.",new Locale("th","TH"));
    private final Handler main=new Handler(Looper.getMainLooper());

    private TextView state,receipt,initialNotice;
    private Button enroll,verify,work,withdraw,backgroundHelp,returnWeb;
    private String bridgeAction="",bridgeTrial="",deviceTrial="",vehicleLabel="",vehicleLabelTrial="";
    private TextView vehicleContext;
    private int deviceTrialCheck;
    private boolean matchingPhone,shuttleRequested;
    private String switchRequest="";
    private boolean switchBusy,ownerVisible;
    private long switchDeadline=0L;
    private String returnAfterStartAck="";
    private static final String OWNER_OPEN="/b09/owner-open";
    private static final String OWNER_PACKAGE="app.smartcarconnect.b09ownertrial";
    private long startRequestedAt=-1L, workObservedAt=-1L;
    private boolean workStyleStopping;
    private boolean provisioned,checking,hasDevice,queuedControl;
    private long nextReconcile;
    private String setupAttempt="";
    private volatile ProtectedTransport setupWire,durableWire;
    private final Runnable refresh=new Runnable(){public void run(){
        if(!isFinishing()){
            if((queuedControl||ProtectedTrackingService.controlUi.pending())&&!checking&&!ProtectedTrackingService.working&&SystemClock.elapsedRealtime()>=nextReconcile)
                checkEnrollment(false);
            update();tryWebSwitch();
            if(!returnAfterStartAck.isEmpty()&&ownerVisible&&hasWindowFocus()&&matchesCar()
                &&ProtectedTrackingService.working
                &&returnAfterStartAck.equals(ProtectedTrackingService.acknowledgedOwnerStart)) {
                returnAfterStartAck="";
                finish(); // Reveal the initiating browser task without opening a new URL.
                return;
            }
            main.postDelayed(this,600);
        }
    }};
    private boolean webEntryOnly(){return OWNER_PACKAGE.equals(getPackageName());}
    private static final class OwnerOpen {
        final String action,trial,request;
        private OwnerOpen(String action,String trial,String request){this.action=action;this.trial=trial;this.request=request;}
    }
    private static OwnerOpen ownerOpenRequest(Intent intent){
        if(intent==null||!Intent.ACTION_VIEW.equals(intent.getAction()))return null;
        Uri uri=intent.getData();
        if(uri==null||!uri.isHierarchical()||!"https".equals(uri.getScheme())||
            !"smartcarconnect-platform.onrender.com".equals(uri.getEncodedAuthority())||
            !OWNER_OPEN.equals(uri.getEncodedPath())||uri.getEncodedQuery()!=null)return null;
        String fragment=uri.getEncodedFragment();
        if(fragment==null||fragment.length()>100)return null;
        String[] parts=fragment.split("&",-1);
        if((parts.length!=2&&parts.length!=3)||!parts[0].startsWith("action=")||!parts[1].startsWith("trial="))return null;
        String action=parts[0].substring(7),trial=parts[1].substring(6);
        if(!AccountPhoneHandoff.isTrial(trial)||!("setup".equals(action)||"start".equals(action)||"stop".equals(action)))return null;
        if("setup".equals(action)){
            if(parts.length==2)return new OwnerOpen(action,trial,"");
            if(!parts[2].startsWith("attempt="))return null;
            String attempt=parts[2].substring(8);
            return AccountPhoneHandoff.isTrial(attempt)?new OwnerOpen(action,trial,attempt):null;
        }
        if(parts.length!=3||!parts[2].startsWith("request="))return null;
        String request=parts[2].substring(8);
        return AccountPhoneHandoff.isTrial(request)?new OwnerOpen(action,trial,request):null;
    }
    private static String credentialTrial(String credential){
        if(credential==null)return "";
        String[] parts=credential.split("\\.",-1);
        return parts.length==4&&"b01d".equals(parts[0])&&AccountPhoneHandoff.isTrial(parts[2])?parts[2]:"";
    }
    private static boolean sameTrial(String requested,String credentialScope){
        return AccountPhoneHandoff.isTrial(requested)&&requested.equals(credentialScope);
    }
    private boolean matchesCar(){return webEntryOnly()&&sameTrial(bridgeTrial,deviceTrial);}
    private boolean canStopHere(){
        return !webEntryOnly()||matchesCar();
    }
    private void readDeviceTrial(){
        final int check=++deviceTrialCheck;deviceTrial="";matchingPhone=true;
        new Thread(()->{
            String trial="";
            try{trial=credentialTrial(new ProtectedDeviceVault(this).read());}catch(Exception ignored){}
            String result=trial;
            main.post(()->{if(check==deviceTrialCheck){deviceTrial=result;if(!result.isEmpty())hasDevice=true;matchingPhone=false;update();trySetupShuttle();}});
        },"scc-b09-current-car").start();
    }
    private static boolean callbackOfOwner(Intent intent){
        if(intent==null||!Intent.ACTION_VIEW.equals(intent.getAction()))return false;
        Uri uri=intent.getData();
        return uri!=null&&uri.isHierarchical()&&"https".equals(uri.getScheme())&&
          "smartcarconnect-platform.onrender.com".equals(uri.getEncodedAuthority())&&
          "/b09/owner-return".equals(uri.getEncodedPath())&&uri.getEncodedQuery()==null;
    }
    private void trySetupShuttle(){
        if(!webEntryOnly()||!shuttleRequested||checking||matchingPhone)return;
        shuttleRequested=false;
        // Only a live, explicit click marker in the signed-in website can authorize one-tap setup.
        if(!provisioned&&!ProtectedTrackingService.working&&!queuedControl&&!ProtectedTrackingService.controlUi.pending())openPairing();
    }
    private static boolean durableRenew(Intent intent){
        if(intent==null||!Intent.ACTION_VIEW.equals(intent.getAction()))return false;
        Uri u=intent.getData();
        return u!=null&&u.isHierarchical()&&"https".equals(u.getScheme())&&
           "smartcarconnect-platform.onrender.com".equals(u.getEncodedAuthority())&&
           OWNER_OPEN.equals(u.getEncodedPath())&&u.getEncodedQuery()==null&&"action=renew".equals(u.getEncodedFragment());
    }
    private void renewDurableOnly(){
        if(durableWire!=null||setupWire!=null||ProtectedTrackingService.working)return;
        final ProtectedTransport w=new ProtectedTransport();durableWire=w;
        new Thread(()->{
            boolean verified=false;
            try{verified=new ProtectedDeviceVault(this).maintainDurable(w,System.currentTimeMillis());}
            catch(Exception ignored){}finally{w.close();}
            final boolean result=verified;
            main.post(()->{if(durableWire==w){
                durableWire=null;
                android.widget.Toast.makeText(this,result?"ยืนยันสิทธิ์โทรศัพท์แล้ว ยังไม่ได้แชร์ตำแหน่ง":
                  "ยังยืนยันสิทธิ์โทรศัพท์ไม่ได้",android.widget.Toast.LENGTH_SHORT).show();
                if(!isFinishing())finish();
            }});
        },"scc-durable-renew-only").start();
    }
    private static String durableAttempt(Intent intent){
        if(intent==null||!Intent.ACTION_VIEW.equals(intent.getAction()))return null;
        Uri u=intent.getData();
        if(u==null||!u.isHierarchical()||!"https".equals(u.getScheme())||
            !"smartcarconnect-platform.onrender.com".equals(u.getEncodedAuthority())||
            !OWNER_OPEN.equals(u.getEncodedPath())||u.getEncodedQuery()!=null)return null;
        String f=u.getEncodedFragment(),p="action=enroll&attempt=";
        if(f==null||!f.startsWith(p))return null;
        String a=f.substring(p.length());return AccountPhoneHandoff.isTrial(a)?a:null;
    }
    private static String durableRandom(){
        byte[] b=new byte[32];new java.security.SecureRandom().nextBytes(b);
        return android.util.Base64.encodeToString(b,android.util.Base64.URL_SAFE|android.util.Base64.NO_WRAP|android.util.Base64.NO_PADDING);
    }
    private static String durableHash(String value)throws Exception{
        byte[] h=java.security.MessageDigest.getInstance("SHA-256").digest(value.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        StringBuilder s=new StringBuilder(64);
        for(byte x:h){s.append(Character.forDigit((x>>4)&15,16));s.append(Character.forDigit(x&15,16));}
        return s.toString();
    }
    private void connectDurable(String attempt){
        if(setupWire!=null||durableWire!=null||checking||ProtectedTrackingService.working)return;
        final ProtectedTransport wire=new ProtectedTransport();
        durableWire=wire;
        final String proof=durableRandom();
        final long deadline=SystemClock.elapsedRealtime()+45_000L;
        new Thread(()->{
            boolean linked=false;
            try{
                ProtectedDeviceVault v=new ProtectedDeviceVault(this);
                String value=v.durableEnrollmentCandidate(attempt);
                if(value==null){
                    value=v.readDurable();
                    if(DurableDeviceRenewal.prefix(value)==null||wire.durableDeviceWire().verify(value)<=System.currentTimeMillis())
                        value="sccad1."+java.util.UUID.randomUUID()+"."+durableRandom();
                    v.durableEnrollmentCandidate(attempt,value);
                }
                final String token=value;
                String device=token.substring("sccad1.".length(),"sccad1.".length()+36);
                final String cb=AccountPhoneHandoff.WEB_ORIGIN+"/b09/android-return#b09-durable?attempt="+attempt+"&challenge="+durableHash(proof);
                main.post(()->{if(durableWire==wire&&!isFinishing())try{
                    startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(cb)));
                }catch(RuntimeException e){wire.close();}});
                String body=new JSONObject().put("attempt",attempt).put("verifier",proof).put("device",device)
                    .put("deviceDigest",durableHash(token)).toString();
                while(durableWire==wire&&SystemClock.elapsedRealtime()<deadline){
                    try{
                        ProtectedTransport.Reply reply=wire.claimDurableEnrollment(body);
                        if(reply.ok()||((reply.code==403)&&wire.durableDeviceWire().verify(token)>System.currentTimeMillis()&&v.readDurable()==null)){
                            if(durableWire==wire){v.writeDurable(token);linked=true;}
                            break;
                        }
                        if(reply.code!=403&&!reply.retry())break;
                    }catch(java.io.IOException ignored){}
                    Thread.sleep(900L);
                }
            }catch(Exception ignored){}finally{wire.close();}
            final boolean ok=linked;
            main.post(()->{if(durableWire==wire){
                durableWire=null;
                if(!ok&&ownerVisible){ProtectedTrackingService.status="ยังเชื่อมโทรศัพท์ไม่สำเร็จ กรุณาลองจากหน้ารถ";update();}
                if(ok&&!isFinishing()&&!hasWindowFocus())finish();
            }});
        },"scc-durable-device-enrollment").start();
    }
    private void handleEntry(){
        if(!webEntryOnly()){
            if(getIntent()!=null&&getIntent().getData()!=null)redeemAccountIntent();
            else checkEnrollment(false);
            return;
        }
        Intent intent=getIntent();
        if(durableRenew(intent)){intent.setData(null);renewDurableOnly();return;}
        String attempt=durableAttempt(intent);
        if(attempt!=null){intent.setData(null);connectDurable(attempt);return;}
        OwnerOpen requested=ownerOpenRequest(intent);
        if(requested!=null){
            bridgeAction=requested.action;bridgeTrial=requested.trial;
            setupAttempt="setup".equals(bridgeAction)?requested.request:"";
            switchRequest="setup".equals(bridgeAction)?"":requested.request;switchBusy=false;
            switchDeadline=SystemClock.elapsedRealtime()+10_000L;
            shuttleRequested="setup".equals(bridgeAction);
            intent.setData(null); // UI request only. Compare the trial against the protected phone credential.
            readDeviceTrial();
            if(!ProtectedTrackingService.working)checkEnrollment(false);
        }else if(callbackOfOwner(intent)){bridgeAction="setup";redeemAccountIntent();}
        else if(intent!=null&&intent.getData()!=null){intent.setData(null);bridgeAction="";}
        else if(!bridgeAction.isEmpty()){
            readDeviceTrial();
            if(!ProtectedTrackingService.working)checkEnrollment(false);
        }
        update();
    }
    private void tryWebSwitch(){
        if(!webEntryOnly()||!ownerVisible||!hasWindowFocus()||!matchesCar()||checking||matchingPhone||switchBusy||switchRequest.isEmpty())return;
        final boolean on="start".equals(bridgeAction);
        if(on&&(!provisioned||ProtectedTrackingService.working||queuedControl||ProtectedTrackingService.controlUi.pending()))return;
        final long deadline=switchDeadline;
        if(SystemClock.elapsedRealtime()>=deadline){switchRequest="";return;}
        final String request=switchRequest,trial=bridgeTrial;
        switchBusy=true;
        new Thread(()->{
            boolean authorized=false;
            ProtectedTransport http=new ProtectedTransport();
            try {
                String token=new ProtectedDeviceVault(this).read();
                if(sameTrial(trial,credentialTrial(token))) {
                    String body=new JSONObject().put("requestId",request).put("enabled",on).toString();
                    while(!authorized&&SystemClock.elapsedRealtime()<deadline) {
                        authorized=http.post("switch_check",token,body).ok();
                        if(!authorized)Thread.sleep(280L);
                    }
                }
            }catch(Exception ignored){}finally{http.close();}
            final boolean ok=authorized;
            main.post(()->{
                if(!request.equals(switchRequest))return;
                switchRequest="";switchBusy=false;
                if(!ownerVisible||!hasWindowFocus()||!matchesCar()||!trial.equals(bridgeTrial)||SystemClock.elapsedRealtime()>=deadline)return;
                if(!ok){ProtectedTrackingService.status="ยังยืนยันคำสั่งไม่ได้ กลับไปที่หน้ารถแล้วลองอีกครั้ง";update();return;}
                if(on)startWork(request);
                else if(ProtectedTrackingService.working)stopWork();
                else checkEnrollment(true); // restores and reconciles interrupted local Stop journal
            });
        },"scc-b09-switch-check").start();
    }
    @Override protected void onResume(){super.onResume();ownerVisible=true;tryWebSwitch();}
    @Override protected void onPause(){ownerVisible=false;switchRequest="";switchBusy=false;returnAfterStartAck="";super.onPause();}

    private static boolean staleReceipt(String receivedAt,long elapsedSinceStart,long nowMs){
        if(receivedAt.isEmpty())return elapsedSinceStart>=RECEIPT_STALE_MS;
        try{return nowMs-Instant.parse(receivedAt).toEpochMilli()>=RECEIPT_STALE_MS;}
        catch(RuntimeException e){return elapsedSinceStart>=RECEIPT_STALE_MS;}
    }
    private static String receiptTime(String receivedAt){
        try{return RECEIPT_TIME.withZone(ZoneId.systemDefault()).format(Instant.parse(receivedAt));}
        catch(RuntimeException e){return "";}
    }
    private void update(){
        boolean working=ProtectedTrackingService.working;
        boolean pending=queuedControl||ProtectedTrackingService.controlUi.pending();
        long elapsed=SystemClock.elapsedRealtime();
        if(working){
            if(workObservedAt<0)workObservedAt=startRequestedAt<0?elapsed:startRequestedAt;
            startRequestedAt=-1L;
        }else workObservedAt=-1L;
        boolean launching=startRequestedAt>=0&&elapsed-startRequestedAt<3000&&!working;
        boolean stopping=working&&queuedControl;
        String serviceStatus=ProtectedTrackingService.status;
        String label=launching?"กำลังเริ่มงาน":checking?"กำลังตรวจการเชื่อมโทรศัพท์":ProtectedTrackingService.controlUi.label(serviceStatus);
        boolean wrongCar=webEntryOnly()&&("start".equals(bridgeAction)||"stop".equals(bridgeAction))&&!matchesCar();
        if(wrongCar)label=matchingPhone?"กำลังตรวจรถที่เลือก":(working?"รถที่เลือกไม่ตรงกับงานนี้ หากต้องหยุด ให้ใช้การแจ้งเตือน SmartCarConnect":"โทรศัพท์นี้ยังไม่ได้เชื่อมกับรถที่เลือก กรุณากลับหน้าเว็บ");
        else if(webEntryOnly()&&!working&&!checking&&!pending&&!launching&&"start".equals(bridgeAction)&&!provisioned)
            label="ยังไม่พร้อมเริ่มงาน กรุณากลับหน้าเว็บแล้วเชื่อมโทรศัพท์สำหรับรถคันนี้";
        state.setText(label);
        boolean trustedVehicle=matchesCar()&&bridgeTrial.equals(vehicleLabelTrial)&&!vehicleLabel.isEmpty();
        vehicleContext.setText(trustedVehicle?vehicleLabel:"รถที่เลือกบนเว็บ SmartCarConnect");
        vehicleContext.setVisibility(webEntryOnly()&&!bridgeTrial.isEmpty()?View.VISIBLE:View.GONE);
        String last=ProtectedTrackingService.lastConfirmed;
        String age=receiptTime(last);
        boolean stale=working&&!stopping&&staleReceipt(last,elapsed-workObservedAt,System.currentTimeMillis());
        receipt.setVisibility(!wrongCar&&(working||!age.isEmpty())?View.VISIBLE:View.GONE);
        receipt.setText(age.isEmpty()?"ยังไม่ได้รับตำแหน่งจากโทรศัพท์":(stale?"ยังไม่ได้รับตำแหน่งใหม่ · ":"")+"เซิร์ฟเวอร์รับล่าสุด "+age);
        boolean needsHelp=!wrongCar&&(stale||(working&&!stopping&&(serviceStatus.startsWith("ข้ามรอบนี้")||
            serviceStatus.startsWith("รอบนี้ยังไม่ได้รับ"))));
        backgroundHelp.setVisibility(needsHelp?View.VISIBLE:View.GONE);
        boolean allowSetup=!webEntryOnly()||("setup".equals(bridgeAction)&&AccountPhoneHandoff.isTrial(bridgeTrial));
        initialNotice.setVisibility(!webEntryOnly()||(allowSetup&&!provisioned&&!working)?View.VISIBLE:View.GONE);
        enroll.setVisibility(!allowSetup||AccountPhoneHandoff.isTrial(setupAttempt)||provisioned||working||pending?View.GONE:View.VISIBLE);
        verify.setVisibility(allowSetup&&!provisioned&&!working&&(hasDevice||checking||(getIntent()!=null&&getIntent().getData()!=null))?View.VISIBLE:View.GONE);
        enroll.setEnabled(!checking&&!matchingPhone&&!working&&!ProtectedTrackingService.controlUi.withdrawalPending());
        verify.setEnabled(!checking&&!working);
        boolean allowsWorkButton=!webEntryOnly()||(working&&canStopHere());
        work.setVisibility(allowsWorkButton&&(provisioned||working||pending||launching)?View.VISIBLE:View.GONE);
        returnWeb.setVisibility(webEntryOnly()?View.VISIBLE:View.GONE);
        work.setText(ProtectedTrackingService.controlUi.withdrawing()?"กำลังถอนความยินยอม":
            stopping||(pending&&!working)?"กำลังยืนยันการหยุดงาน":working?"หยุดงาน":launching?"กำลังเริ่มงาน":"เริ่มงาน");
        if(workStyleStopping!=working){workStyleStopping=working;styleButton(work,true,working);}
        work.setEnabled(working?!stopping:provisioned&&!checking&&!pending&&!launching&&!ProtectedTrackingService.controlUi.withdrawing());
        withdraw.setVisibility(hasDevice&&(!webEntryOnly()?allowSetup:matchesCar())?View.VISIBLE:View.GONE);
        withdraw.setEnabled(!checking&&!launching&&!ProtectedTrackingService.controlUi.withdrawing());
    }
    private void showBackgroundHelp(){
        String manufacturer=Build.MANUFACTURER==null?"":Build.MANUFACTURER.toLowerCase(Locale.ROOT);
        boolean huawei=manufacturer.contains("huawei");
        String extra=huawei?"\n\nบน Huawei: หากยังไม่ส่งเมื่อจอดับ ให้ค้นหา “การเปิดใช้แอป” (App launch) ในการตั้งค่า เลือก SmartCarConnect แล้วเปิด “ทำงานเบื้องหลัง” หากมีตัวเลือกนี้":"";
        new AlertDialog.Builder(this)
            .setTitle("ส่งตำแหน่งขณะล็อกจอ")
            .setMessage("เช็กว่าเปิดตำแหน่งและมีอินเทอร์เน็ตก่อน หากส่งได้ตอนเปิดจอแต่ไม่ส่งตอนล็อกจอ ให้ตรวจการจำกัดแบตเตอรี่ของแอป ชื่อเมนูต่างกันตามรุ่น แอปจะไม่เปลี่ยนการตั้งค่าให้เอง"+extra)
            .setPositiveButton("เปิดการตั้งค่า",(dialog,which)->openBackgroundSettings())
            .setNegativeButton("ไว้ทีหลัง",null).show();
    }
    private void openBackgroundSettings(){
        Intent appDetails=new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.fromParts("package",getPackageName(),null));
        // Open standard Android settings only; don't depend on OEM-private intents or request exemptions.
        for(Intent screen:new Intent[]{new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),appDetails,new Intent(Settings.ACTION_SETTINGS)}){
            try{startActivity(screen);return;}catch(RuntimeException ignored){}
        }
        Toast.makeText(this,"เปิดการตั้งค่า แล้วค้นหาการใช้แบตเตอรี่ของ SmartCarConnect",Toast.LENGTH_LONG).show();
    }
    private int dp(int n){return (int)(n*getResources().getDisplayMetrics().density+0.5f);}
    private static int color(String hex){return Color.parseColor(hex);}
    private GradientDrawable rounded(int fill,int border){
        GradientDrawable d=new GradientDrawable();d.setColor(fill);d.setCornerRadius(dp(12));
        if(border!=0)d.setStroke(dp(1),border);
        return d;
    }
    private void styleButton(Button button,boolean primary,boolean stopping){
        int foreground=primary?Color.WHITE:color("#115E59");
        int fill=primary?(stopping?color("#9F3434"):color("#0F766E")):color("#E9F8F4");
        button.setAllCaps(false);button.setMinHeight(dp(48));button.setTextSize(15);
        button.setTextColor(new ColorStateList(new int[][]{new int[]{-android.R.attr.state_enabled},new int[]{}},
            new int[]{color("#365C58"),foreground}));
        android.graphics.drawable.StateListDrawable bg=new android.graphics.drawable.StateListDrawable();
        bg.addState(new int[]{-android.R.attr.state_enabled},rounded(color("#E0EAE8"),0));
        bg.addState(new int[]{},rounded(fill,0));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(color("#3029524E")),bg,null));
    }
    private void addAction(LinearLayout parent,Button button){
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,LinearLayout.LayoutParams.WRAP_CONTENT);
        params.topMargin=dp(8);parent.addView(button,params);
    }
    private void stopWork(){
        if(!ProtectedTrackingService.working||queuedControl||!canStopHere())return;
        queuedControl=true;nextReconcile=SystemClock.elapsedRealtime()+3000;update();
        try{startService(new Intent(this,ProtectedTrackingService.class).setAction(ProtectedTrackingService.STOP));}
        catch(RuntimeException e){
            queuedControl=false;
            Toast.makeText(this,"ส่งคำสั่งหยุดจากหน้าจอนี้ไม่ได้ ลองกดหยุดงานในการแจ้งเตือน",Toast.LENGTH_LONG).show();
            update();
        }
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout layout=new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        layout.setPadding(dp(20),dp(16),dp(20),dp(24));
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setBackgroundColor(color("#F5FAF9"));
        scroll.addView(layout);setContentView(scroll);
        TextView brand=new TextView(this);brand.setText("SmartCarConnect");brand.setTextSize(17);
        brand.setTypeface(Typeface.DEFAULT,Typeface.BOLD);brand.setTextColor(color("#115E59"));layout.addView(brand);

        returnWeb=new Button(this);returnWeb.setText("‹ กลับหน้ารถบนเว็บ");styleButton(returnWeb,false,false);addAction(layout,returnWeb);
        returnWeb.setOnClickListener(v->{
            if(isTaskRoot())try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(AccountPhoneHandoff.WEB_ORIGIN+"/")));}
            catch(RuntimeException ignored){}
            finish();
        });

        LinearLayout card=new LinearLayout(this);card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(16),dp(18),dp(16),dp(16));card.setBackground(rounded(Color.WHITE,color("#CFE6E1")));
        LinearLayout.LayoutParams cardParams=new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,LinearLayout.LayoutParams.WRAP_CONTENT);
        cardParams.topMargin=dp(14);layout.addView(card,cardParams);
        TextView badge=new TextView(this);badge.setText("ตำแหน่งรถ · รอบทดสอบ DEV");
        badge.setTextColor(color("#115E59"));badge.setTypeface(Typeface.DEFAULT,Typeface.BOLD);card.addView(badge);
        TextView title=new TextView(this);title.setText("แชร์ตำแหน่งจากมือถือ");title.setTextSize(24);
        title.setTypeface(Typeface.DEFAULT,Typeface.BOLD);title.setTextColor(color("#163D39"));card.addView(title);
        vehicleContext=new TextView(this);vehicleContext.setTextSize(16);vehicleContext.setTextColor(color("#115E59"));card.addView(vehicleContext);
        initialNotice=new TextView(this);
        initialNotice.setText("ส่งตำแหน่งประมาณทุก 5 นาทีเฉพาะหลังคุณยินยอมและเริ่มงาน ระหว่างแชร์จะมีการแจ้งเตือนค้างไว้ กดหยุดงานได้จากเว็บหรือการแจ้งเตือน");
        initialNotice.setTextColor(color("#365C58"));initialNotice.setPadding(0,dp(6),0,dp(16));card.addView(initialNotice);
        state=new TextView(this);state.setTextSize(17);state.setTypeface(Typeface.DEFAULT,Typeface.BOLD);
        state.setTextColor(color("#115E59"));card.addView(state);
        receipt=new TextView(this);receipt.setTextColor(color("#365C58"));card.addView(receipt);
        enroll=new Button(this);enroll.setText("เชื่อมโทรศัพท์เครื่องนี้");styleButton(enroll,true,false);addAction(card,enroll);
        verify=new Button(this);verify.setText("ตรวจการเชื่อมโทรศัพท์");styleButton(verify,false,false);addAction(card,verify);
        work=new Button(this);styleButton(work,true,false);addAction(card,work);
        backgroundHelp=new Button(this);backgroundHelp.setText("แก้การส่งตำแหน่งขณะล็อกจอ");styleButton(backgroundHelp,false,false);addAction(card,backgroundHelp);
        withdraw=new Button(this);withdraw.setText("ถอนความยินยอม");styleButton(withdraw,false,false);addAction(card,withdraw);
        enroll.setOnClickListener(v->openPairing());
        verify.setOnClickListener(v->{if(getIntent()!=null&&getIntent().getData()!=null)redeemAccountIntent();else checkEnrollment(true);});
        backgroundHelp.setOnClickListener(v->showBackgroundHelp());
        work.setOnClickListener(v->{
          if(ProtectedTrackingService.working){
            if(canStopHere())stopWork();
            return;
          }
          if(webEntryOnly())return; // The confirmed web gesture is the only owner start path.
          new AlertDialog.Builder(this)
            .setTitle("อนุญาตให้ส่งตำแหน่งสำหรับรอบทดสอบนี้")
            .setMessage("มือถือจะส่งตำแหน่งประมาณทุก 5 นาทีในช่วงทดสอบของบัญชีเจ้าของรถนี้ แม้ล็อกจอ คุณกดหยุดหรือถอนความยินยอมได้ทุกเมื่อ")
            .setPositiveButton("ยินยอมและเริ่มงาน",(dialog,which)->startWork(null))
            .setNegativeButton("ยังไม่เริ่ม",null).show();
        });
        withdraw.setOnClickListener(v->new AlertDialog.Builder(this)
            .setMessage("ถอนความยินยอมเก็บตำแหน่งเวลางาน? โทรศัพท์จะหยุดเก็บทันที และต้องยืนยันการลงทะเบียนใหม่ก่อนใช้อีกครั้ง")
            .setPositiveButton("ถอนความยินยอม",(dialog,which)->withdrawConsent()).setNegativeButton("ยกเลิก",null).show());
        if(saved!=null){bridgeAction=saved.getString("bridge_action","");bridgeTrial=saved.getString("bridge_trial","");}
        update();
    }
    @Override protected void onSaveInstanceState(Bundle saved){super.onSaveInstanceState(saved);saved.putString("bridge_action",bridgeAction);saved.putString("bridge_trial",bridgeTrial);}
    @Override protected void onStart(){super.onStart();main.post(refresh);handleEntry();}
    @Override protected void onStop(){main.removeCallbacks(refresh);super.onStop();}
    private void openPairing(){
        if(checking||matchingPhone||ProtectedTrackingService.working||provisioned)return;
        if(webEntryOnly()&&(!"setup".equals(bridgeAction)||!AccountPhoneHandoff.isTrial(bridgeTrial)))return;
        try{
            ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
            if(vault.state().pending())throw new IllegalStateException("Pending work control");
            AccountPhoneHandoff pending=AccountPhoneHandoff.create(webEntryOnly()?bridgeTrial:null);
            vault.accountHandoff(pending);
            if(webEntryOnly()&&AccountPhoneHandoff.isTrial(setupAttempt)){
                startActivity(new Intent(Intent.ACTION_VIEW,pending.begin(setupAttempt)));
                claimSetup(vault,pending,setupAttempt);
            }else startActivity(new Intent(Intent.ACTION_VIEW,pending.begin()));
        }catch(Exception e){ProtectedTrackingService.status="เปิดการเข้าสู่ระบบไม่ได้";update();}
    }
    private void claimSetup(ProtectedDeviceVault vault,AccountPhoneHandoff pending,String attempt){
        if(setupWire!=null||checking)return;
        checking=true;update();
        final ProtectedTransport wire=new ProtectedTransport();
        setupWire=wire;
        final long deadline=SystemClock.elapsedRealtime()+22_000L;
        new Thread(()->{
            boolean saved=false;
            try{
                String secret=pending.deviceSecret("one-tap:"+attempt+":"+pending.trial);
                String digest=ProtectedLifecycle.deviceDigest(attempt,pending.trial,secret);
                String body=new JSONObject().put("trialId",pending.trial).put("attemptId",attempt)
                    .put("verifier",pending.verifier).put("deviceDigest",digest).toString();
                while(setupWire==wire&&SystemClock.elapsedRealtime()<deadline){
                    try{
                        ProtectedTransport.Reply reply=wire.claimAccount(body);
                        if(reply.ok()&&setupWire==wire){
                            // Persist before reporting success. No location permission or capture is started here.
                            vault.write("b01d."+attempt+"."+pending.trial+"."+secret);
                            saved=true;vault.accountHandoff(null);break;
                        }
                        if(reply.code!=403&&!reply.retry())break;
                    }catch(java.io.IOException ignored){}
                    Thread.sleep(1250L);
                }
            }catch(Exception ignored){}finally{wire.close();}
            final boolean linked=saved;
            main.post(()->{
                if(setupWire!=wire)return;
                setupWire=null;checking=false;
                if(linked){
                    ProtectedTrackingService.lastConfirmed="";
                    ProtectedTrackingService.controlUi.newEnrollment();
                    readDeviceTrial();checkEnrollment(true);
                }else{
                    ProtectedTrackingService.status="ยังเชื่อมโทรศัพท์ไม่ได้ ให้ลองอีกครั้งจากหน้ารถ";
                    update();
                }
            });
        },"scc-b09-phone-claim").start();
    }
    @Override protected void onDestroy(){
        ProtectedTransport wire=setupWire;
        setupWire=null;
        if(wire!=null)wire.close();
        ProtectedTransport durable=durableWire;durableWire=null;if(durable!=null)durable.close();
        super.onDestroy();
    }
    @Override protected void onNewIntent(Intent intent){
        OwnerOpen next=ownerOpenRequest(intent);
        if(next!=null&&"setup".equals(next.action)&&setupWire!=null){
            ProtectedTransport previous=setupWire;
            setupWire=null;previous.close();checking=false;
        }
        super.onNewIntent(intent);setIntent(intent);bridgeAction="";bridgeTrial="";deviceTrial="";deviceTrialCheck++;matchingPhone=false;shuttleRequested=false;setupAttempt="";switchRequest="";switchBusy=false;returnAfterStartAck="";handleEntry();}
    private void redeemAccountIntent(){
        if(checking||ProtectedTrackingService.working||getIntent()==null||getIntent().getData()==null)return;
        Uri callback=getIntent().getData();
        try{
            ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
            AccountPhoneHandoff pending=vault.accountHandoff();
            String grant=pending==null||(webEntryOnly()&&!AccountPhoneHandoff.isTrial(pending.trial))?null:pending.grant(callback);
            if(grant!=null&&webEntryOnly())bridgeTrial=pending.trial;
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
                        ProtectedTrackingService.lastConfirmed="";
                        ProtectedTrackingService.controlUi.newEnrollment();
                        if(webEntryOnly())readDeviceTrial();
                        checkEnrollment(true);
                    }else{
                        ProtectedTrackingService.status="ยังยืนยันโทรศัพท์ไม่ได้ ลองกดตรวจการเชื่อมอีกครั้ง";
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
            boolean has=false,pending=false,stopAcknowledged=false;String status="unavailable",checkedLabel="",checkedLabelTrial="";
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
                    else {
                        ProtectedLifecycle.Access access=lifecycle.access(http,true);status=access.status;
                        if(webEntryOnly()&&"ready".equals(status)){checkedLabel=access.vehicleLabel;checkedLabelTrial=credentialTrial(access.token);}
                    }
                }else status="unenrolled";
            }catch(Exception ignored){
                try{
                    ProtectedControlState saved=new ProtectedDeviceVault(this).state();
                    pending=saved.pending();
                    if(saved.withdrawn())status=pending?"withdraw_wait":"withdrawn";
                    else if(pending)status="stop_wait";
                }catch(Exception ignored2){}
            }finally{http.close();}
            final String result=status,resolvedLabel=checkedLabel,resolvedTrial=checkedLabelTrial;final boolean device=has,waiting=pending,stopped=stopAcknowledged;
            main.post(()->{
                checking=false;provisioned="ready".equals(result);hasDevice=device;queuedControl=waiting;
                vehicleLabel=resolvedLabel;vehicleLabelTrial=resolvedTrial;
                if("withdraw_wait".equals(result))ProtectedTrackingService.controlUi.withdrawalPendingOnDisk();
                else if("withdrawn".equals(result))ProtectedTrackingService.controlUi.finishWithdrawal(true);
                else if("stop_wait".equals(result))ProtectedTrackingService.controlUi.finishStop(false);
                else if(stopped)ProtectedTrackingService.controlUi.finishStop(true);
                if(provisioned){ProtectedTrackingService.status="เชื่อมโทรศัพท์แล้ว พร้อมเริ่มงาน";}
                else if("consent_required".equals(result))
                    ProtectedTrackingService.status="ยังไม่มีความยินยอมที่ใช้ได้ กรุณาลงทะเบียนและยืนยันอีกครั้ง";
                else if("revoked".equals(result))ProtectedTrackingService.status="โทรศัพท์นี้ถูกยกเลิกสิทธิ์แล้ว";
                else if("expired".equals(result))ProtectedTrackingService.status="สิทธิ์รอบทดสอบหมดอายุ กรุณาเชื่อมรถใหม่ผ่านบัญชีเดิม";
                else if(!waiting&&(device||explicit))ProtectedTrackingService.status="ยังตรวจสิทธิ์โทรศัพท์ไม่ได้ กรุณาเชื่อมต่อและลองใหม่";
                update();trySetupShuttle();
            });
        },"scc-b01-enrollment-check").start();
    }
    private void withdrawConsent(){
        if(checking||!hasDevice)return;
        ProtectedTrackingService.controlUi.requestWithdrawal();
        ProtectedTrackingService.lastConfirmed="";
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
    private void startWork(String ownerRequest){
        if(webEntryOnly()&&(!"start".equals(bridgeAction)||!matchesCar()||!ownerVisible||!hasWindowFocus()||!AccountPhoneHandoff.isTrial(ownerRequest)))return;
        if(!provisioned||checking||queuedControl||ProtectedTrackingService.working||ProtectedTrackingService.controlUi.pending()||ProtectedTrackingService.controlUi.withdrawing())return;
        if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},100);
            ProtectedTrackingService.status=webEntryOnly()?"อนุญาตตำแหน่งแบบแม่นยำ แล้วกลับไปเปิดสวิตช์ที่หน้ารถ":"อนุญาตตำแหน่งแบบแม่นยำ แล้วกดเริ่มงานอีกครั้ง";return;
        }
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},101);
            ProtectedTrackingService.status=webEntryOnly()?"อนุญาตการแจ้งเตือน แล้วกลับไปเปิดสวิตช์ที่หน้ารถ":"อนุญาตการแจ้งเตือน แล้วกดเริ่มงานอีกครั้ง";return;
        }
        try{
            startRequestedAt=SystemClock.elapsedRealtime();
            ProtectedTrackingService.lastConfirmed="";
            Intent service=new Intent(this,ProtectedTrackingService.class).setAction(ProtectedTrackingService.START);
            if(webEntryOnly())service.putExtra("ownerSwitchRequest",ownerRequest);
            startForegroundService(service);
            if(webEntryOnly())returnAfterStartAck=ownerRequest;
        }catch(RuntimeException e){startRequestedAt=-1L;ProtectedTrackingService.status="ไม่ได้เริ่มงาน: เปิดบริการ GPS ไม่สำเร็จ";}
        update();
    }
}
