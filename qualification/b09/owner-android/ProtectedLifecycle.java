package app.smartcarconnect.b00syntheticpair;

import android.content.Context;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Instant;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONObject;

/** Enrollment, foreground work control and credential rotation share one local serial boundary. */
final class ProtectedLifecycle {
    private static final Object LOCK=new Object();
    private final ProtectedDeviceVault vault;
    ProtectedLifecycle(Context ctx){vault=new ProtectedDeviceVault(ctx);}
    static String deviceDigest(String source,String assignment,String secret)throws Exception{
        byte[] bytes=MessageDigest.getInstance("SHA-256").digest(new JSONArray().put("scc-b01-v1").put("device")
            .put(source).put(assignment).put(secret).toString().getBytes(StandardCharsets.UTF_8));
        StringBuilder hex=new StringBuilder(64);
        for(byte x:bytes){hex.append(Character.forDigit((x>>4)&15,16));hex.append(Character.forDigit(x&15,16));}
        return hex.toString();
    }
    private static String nextSecret(){
        byte[] bytes=new byte[32];new SecureRandom().nextBytes(bytes);
        return Base64.encodeToString(bytes,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);
    }
    private static ProtectedTransport.Reply verify(ProtectedTransport wire,String token)throws Exception{
        return wire.post("verify",token,"{}");
    }
    private static String outcome(ProtectedTransport.Reply r){return r.data.optString("status","unavailable");}
    static final class Access {
        final String token;final long revision;final String status,vehicleLabel;
        Access(String token,long revision,String status){this(token,revision,status,"");}
        Access(String token,long revision,String status,String vehicleLabel){
            this.token=token;this.revision=revision;this.status=status;this.vehicleLabel=vehicleLabel;
        }
    }
    Access access(ProtectedTransport wire,boolean renew)throws Exception{
        synchronized(LOCK){
            // Maintain a durable handset credential independently. Never pass it to trial work,
            // change a consent decision, or start collection from a renewal response.
            if(renew)try { vault.maintainDurable(wire,System.currentTimeMillis()); }
            catch(Exception ignored) { /* Retry preserves the staged token; current trial behavior is unchanged. */ }
            String old=vault.read();
            if(old==null)return new Access(null,0,"unenrolled");
            // Attended trial credentials expire with the trial and cannot be renewed.
            ProtectedTransport.Reply check=verify(wire,old);
            return check.ok()?info(old,check):new Access(null,0,outcome(check));
        }
    }
    private static Access info(String token,ProtectedTransport.Reply r){
        long rev=r.data.optLong("controlRevision",-1);
        String label=r.data.optString("vehicleLabel","").replaceAll("[\\p{Cc}\\p{Cf}]", "").trim();
        if(label.length()>120)label="";
        return rev<0?new Access(null,0,"unavailable"):new Access(token,rev,"ready",label);
    }
    ProtectedControlState begin(long serverRevision)throws Exception{
        synchronized(LOCK){
            ProtectedControlState p=vault.state().start(UUID.randomUUID(),serverRevision);
            vault.state(p);
            return p;
        }
    }
    StateResult reconcile(ProtectedTransport wire,boolean interrupted)throws Exception{
        synchronized(LOCK){
            ProtectedControlState p=vault.state();
            if(interrupted){p=p.stop();vault.state(p);}
            return sendPending(wire,p);
        }
    }
    StateResult withdraw(ProtectedTransport wire)throws Exception{
        synchronized(LOCK){
            ProtectedControlState p=vault.state().withdraw(0);vault.state(p);
            return sendPending(wire,p);
        }
    }
    boolean consentBlocked()throws Exception{synchronized(LOCK){return vault.state().withdrawn();}}
    private StateResult sendPending(ProtectedTransport wire,ProtectedControlState p)throws Exception{
        if(!p.pending())return new StateResult(p,"no_pending");
        String token=vault.read(),next=vault.pending();
        if(token==null)return new StateResult(p,"unenrolled");
        String body=new JSONObject().put("sessionId",p.session.toString()).put("controlRevision",p.rev).toString();
        ProtectedTransport.Reply r=wire.post(p.action,token,body);
        if(!r.ok()&&!r.retry()&&next!=null){
            // If rotation committed but its ACK was lost, control may authenticate only with the staged key.
            ProtectedTransport.Reply replacement=wire.post(p.action,next,body);
            if(replacement.ok())vault.promote(next);
            r=replacement;
        }
        if(r.ok()){
            ProtectedControlState confirmed=p.confirm(r.data.optLong("controlRevision",-1));
            vault.state(confirmed);
            return new StateResult(confirmed,confirmed.pending()?"pending":"confirmed");
        }
        if("conflict".equals(outcome(r))&&"withdraw".equals(p.action)){
            Access current=access(wire,false);
            if(current.token!=null&&current.revision>=p.rev){
                // Rebase only an explicit privacy withdrawal, not a stale stop or start.
                ProtectedControlState nextWithdrawal=new ProtectedControlState(p.session,Math.addExact(current.revision,1),"withdraw");
                vault.state(nextWithdrawal);
                JSONObject retry=new JSONObject().put("sessionId",p.session.toString()).put("controlRevision",nextWithdrawal.rev);
                ProtectedTransport.Reply accepted=wire.post("withdraw",current.token,retry.toString());
                if(accepted.ok()){nextWithdrawal=nextWithdrawal.confirm(accepted.data.optLong("controlRevision",-1));vault.state(nextWithdrawal);}
                return new StateResult(nextWithdrawal,nextWithdrawal.pending()?"pending":"confirmed");
            }
        }
        return new StateResult(p,outcome(r));
    }
    static final class StateResult {
        final ProtectedControlState control;final String status;
        StateResult(ProtectedControlState control,String status){this.control=control;this.status=status;}
    }
}
