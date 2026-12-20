package app.smartcarconnect.releasebridge;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.util.Base64;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import org.json.JSONObject;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.UUID;

/** Account linking only. This class cannot start location collection. */
final class PersonalDeviceEnrollment {
    private static final SecureRandom RANDOM=new SecureRandom();
    private volatile ProtectedTransport transport;
    private static String random(){byte[] x=new byte[32];RANDOM.nextBytes(x);return Base64.encodeToString(x,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);}
    private static String digest(String s)throws Exception{
        byte[] bytes=MessageDigest.getInstance("SHA-256").digest(s.getBytes(StandardCharsets.UTF_8));
        StringBuilder out=new StringBuilder(64);
        for(byte b:bytes){out.append(Character.forDigit((b>>>4)&15,16)).append(Character.forDigit(b&15,16));}
        return out.toString();
    }
    void close(){ProtectedTransport t=transport;transport=null;if(t!=null)t.close();}
    void render(Activity a,String attempt,LinearLayout box,TextView detail,Button back){
        detail.setText("เชื่อมโทรศัพท์เครื่องนี้กับบัญชี SmartCarConnect ที่กำลังใช้งาน การเชื่อมไม่เปิดแชร์ตำแหน่ง");
        Button yes=new Button(a);yes.setText("ยืนยันเชื่อมโทรศัพท์");box.addView(yes);box.addView(back);
        yes.setOnClickListener(v->{
            if(transport!=null)return;
            yes.setEnabled(false);
            ProtectedTransport r=new ProtectedTransport();transport=r;
            new Thread(()->{
                boolean done=false;
                try {
                    ProtectedDeviceVault vault=new ProtectedDeviceVault(a);
                    final String candidate;
                    final boolean reusing;
                    synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                        String unfinished=vault.recentEnrollmentCredential();
                        if(unfinished!=null&&r.durableDeviceWire().verify(unfinished)>System.currentTimeMillis())vault.writeDurable(unfinished);
                        reusing=vault.maintainDurable(r,System.currentTimeMillis());
                        if(reusing)candidate=vault.readDurable();
                        else{
                            String prior=vault.durableEnrollmentCandidate(attempt);
                            candidate=prior!=null?prior:"sccad1."+UUID.randomUUID()+"."+random();
                            vault.durableEnrollmentCandidate(attempt,candidate);
                        }
                    }
                    if(candidate==null)throw new IllegalStateException("Missing enrollment candidate");
                    else{
                        String proof=random(), hash=digest(proof);
                        a.runOnUiThread(()->{
                            if(transport!=r||a.isFinishing())return;
                            try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(PersonalPhoneLink.ROOT+"/#phone-link?attempt="+attempt+"&challenge="+hash)));}
                            catch(RuntimeException e){close();}
                        });
                        String device=candidate.substring(7,43);
                        String body=new JSONObject().put("attempt",attempt).put("verifier",proof).put("device",device).put("deviceDigest",digest(candidate)).toString();
                        long deadline=SystemClock.elapsedRealtime()+48_000L;
                        boolean claimed=false;
                        while(transport==r&&SystemClock.elapsedRealtime()<deadline){
                            try{
                                ProtectedTransport.Reply out=r.claimDurableEnrollment(body);
                                if(out.ok()||(!reusing&&out.code==403&&r.durableDeviceWire().verify(candidate)>System.currentTimeMillis())){claimed=true;break;}
                                if(out.code!=403&&!out.retry())break;
                            }catch(IOException retry){}
                            Thread.sleep(1000L);
                        }
                        if(claimed){
                            synchronized(ProtectedDeviceVault.ACCESS_LOCK){
                                if(transport==r){vault.writeDurable(candidate);done=true;}
                            }
                        }
                    }
                }catch(Exception ignored){}
                finally{r.close();}
                final boolean ok=done;
                a.runOnUiThread(()->{
                    if(transport!=r)return;
                    transport=null;
                    if(ok){DeviceMaintenanceJob.ensureScheduled(a);android.widget.Toast.makeText(a,"เชื่อมโทรศัพท์แล้ว ยังไม่ได้เริ่มแชร์ตำแหน่ง",android.widget.Toast.LENGTH_SHORT).show();a.finish();}
                    else {detail.setText("ยังเชื่อมโทรศัพท์ไม่สำเร็จ กลับไปเริ่มจากหน้ารถได้เลย");yes.setEnabled(false);}
                });
            },"scc-personal-device-enrollment").start();
        });
    }
}
