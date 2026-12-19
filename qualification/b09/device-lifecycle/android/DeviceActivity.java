package app.smartcarconnect.b09stagingdevice;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.Toast;
import android.util.Base64;
import org.json.JSONObject;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

/** Staging companion: enrollment, renewal and the explicitly started Vigo field pilot. */
public final class DeviceActivity extends Activity {
    private static final String WEB="https://scc-b09-integrated-web-staging.vercel.app";
    private static final String API_AUTHORITY="scc-b09-online-field-staging.onrender.com";
    private static final String APP_LINK="/b09/durable-android";
    private static final SecureRandom RANDOM=new SecureRandom();
    private volatile ProtectedTransport wire;

    static boolean validAttempt(String a){
        return a!=null&&a.matches("[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}");
    }
    private static String action(Intent i){
        if(i==null||!Intent.ACTION_VIEW.equals(i.getAction()))return null;
        Uri u=i.getData();
        if(u==null||!u.isHierarchical()||!"https".equals(u.getScheme())||
           !API_AUTHORITY.equals(u.getEncodedAuthority())||!APP_LINK.equals(u.getEncodedPath())||
           u.getEncodedQuery()!=null)return null;
        String f=u.getEncodedFragment();
        if("action=renew".equals(f))return "renew";
        if("action=vigo-gps".equals(f))return "vigo-gps";
        String prefix="action=enroll&attempt=";
        if(f!=null&&f.startsWith(prefix)&&validAttempt(f.substring(prefix.length())))return f.substring(prefix.length());
        return null;
    }
    @Override protected void onCreate(Bundle b){super.onCreate(b);enter(getIntent());}
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);setIntent(i);enter(i);}
    @Override protected void onDestroy(){ProtectedTransport w=wire;wire=null;if(w!=null)w.close();super.onDestroy();}
    private void enter(Intent i){
        if(wire!=null)return;
        String action=action(i);
        if(i!=null)i.setData(null);
        if(action==null){finish();return;}
        if("vigo-gps".equals(action)){VigoGpsControl.render(this);return;}
        ProtectedTransport job=new ProtectedTransport();wire=job;
        new Thread(()->{
            boolean ok=false;
            try{
                ProtectedDeviceVault vault=new ProtectedDeviceVault(this);
                synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                    ok="renew".equals(action)?vault.maintainDurable(job,System.currentTimeMillis()):enroll(job,vault,action);
                    if(ok)DeviceMaintenanceJob.ensureScheduled(this);
                }
            }catch(Exception ignored){}finally{job.close();}
            final boolean passed=ok;
            runOnUiThread(()->{
                if(wire!=job)return;
                wire=null;
                Toast.makeText(this,passed?"โทรศัพท์พร้อมใช้งาน ยังไม่ได้แชร์ตำแหน่ง":"ยังยืนยันโทรศัพท์ไม่ได้ กรุณาลองจากหน้ารถอีกครั้ง",Toast.LENGTH_SHORT).show();
                finish();
            });
        },"scc-staging-device").start();
    }
    private boolean enroll(ProtectedTransport job,ProtectedDeviceVault vault,String attempt)throws Exception{
        final String proof=random();
        String previousCandidate=vault.recentEnrollmentCredential();
        String previousActive=vault.readDurable();
        if(previousCandidate!=null&&!previousCandidate.equals(previousActive)&&
           (previousActive==null||java.util.Objects.equals(DurableDeviceRenewal.prefix(previousActive),DurableDeviceRenewal.prefix(previousCandidate)))&&
           job.durableDeviceWire().verify(previousCandidate)>System.currentTimeMillis()){
            vault.writeDurable(previousCandidate);
        }
        final boolean usable=vault.maintainDurable(job,System.currentTimeMillis());
        final String active=vault.readDurable();
        final String previousPrefix=DurableDeviceRenewal.prefix(active);
        if(active!=null&&previousPrefix==null)return false;
        final boolean recovering=!usable&&previousPrefix!=null;
        String token=vault.durableEnrollmentCandidate(attempt);
        if(token==null){
            if(usable)token=active;
            else if(recovering)token=previousPrefix+random(); // Do not create a new handset identity on expiry.
            else token="sccad1."+UUID.randomUUID()+"."+random();
            vault.durableEnrollmentCandidate(attempt,token);
        }
        if(recovering&&(!previousPrefix.equals(DurableDeviceRenewal.prefix(token))||active.equals(token)))return false;
        if(DurableDeviceRenewal.prefix(token)==null)return false;
        final String callback=WEB+"/b09/android-return#b09-durable?attempt="+attempt+"&challenge="+hash(proof);
        runOnUiThread(()->{
            if(wire==job&&!isFinishing())try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(callback)));}
            catch(RuntimeException e){job.close();}
        });
        String device=token.substring("sccad1.".length(),"sccad1.".length()+36);
        JSONObject request=new JSONObject().put("attempt",attempt).put("verifier",proof).put("device",device).put("deviceDigest",hash(token));
        if(recovering)request.put("previousDeviceDigest",hash(active));
        String body=request.toString();
        long until=SystemClock.elapsedRealtime()+48_000L;
        while(wire==job&&SystemClock.elapsedRealtime()<until){
            try{
                ProtectedTransport.Reply r=job.claimDurableEnrollment(body);
                if(r.ok()||(r.code==403&&!token.equals(active)&&job.durableDeviceWire().verify(token)>System.currentTimeMillis())){
                    if(wire!=job)return false;
                    vault.writeDurable(token);
                    return true;
                }
                if(r.code!=403&&!r.retry())return false;
            }catch(java.io.IOException ignored){}
            Thread.sleep(1000L);
        }
        return false;
    }
    private static String random(){
        byte[] bytes=new byte[32];RANDOM.nextBytes(bytes);
        return Base64.encodeToString(bytes,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);
    }
    private static String hash(String text)throws Exception{
        byte[] dig=MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8));
        StringBuilder hex=new StringBuilder(64);
        for(byte b:dig){hex.append(Character.forDigit((b>>4)&15,16));hex.append(Character.forDigit(b&15,16));}
        return hex.toString();
    }
}
