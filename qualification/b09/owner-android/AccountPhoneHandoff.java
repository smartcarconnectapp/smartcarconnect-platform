package app.smartcarconnect.b00syntheticpair;

import android.net.Uri;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import org.json.JSONObject;

/** First-party OAuth-style handoff: the browser can see the challenge, never the verifier or device key. */
final class AccountPhoneHandoff {
    // This phase is built only for a verified staging website and a controlled App Link host.
    static final String WEB_ORIGIN="https://scc-b09-integrated-web-staging.vercel.app";
    static final String CALLBACK_ORIGIN="https://scc-b09-online-field-staging.onrender.com";
    static final String CALLBACK_PATH="/b09/phone-return";
    private static final SecureRandom RNG=new SecureRandom();
    final String verifier,state,trial;
    final long expiresAt;
    AccountPhoneHandoff(String verifier,String state,long expiresAt,String trial){
        if(!isPart(verifier)||!isPart(state)||(trial!=null&&!isTrial(trial)))throw new IllegalArgumentException("Invalid handoff");
        this.verifier=verifier;this.state=state;this.expiresAt=expiresAt;this.trial=trial;
    }
    static String secret(){byte[] bytes=new byte[32];RNG.nextBytes(bytes);return Base64.encodeToString(bytes,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);}
    static AccountPhoneHandoff create(String trial){return new AccountPhoneHandoff(secret(),secret(),System.currentTimeMillis()+600000,trial);}
    static boolean isTrial(String s){return s!=null&&s.matches("[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}");}
    static boolean isPart(String s){return s!=null&&s.matches("[A-Za-z0-9_-]{43}");}
    boolean current(){long now=System.currentTimeMillis();return expiresAt>now&&expiresAt<=now+600000;}
    JSONObject encoded() throws Exception{return new JSONObject().put("verifier",verifier).put("state",state).put("expiresAt",expiresAt).put("trial",trial);}
    static AccountPhoneHandoff parse(String raw)throws Exception{
        JSONObject json=new JSONObject(raw);
        return new AccountPhoneHandoff(json.getString("verifier"),json.getString("state"),json.getLong("expiresAt"),json.isNull("trial")?null:json.getString("trial"));
    }
    String deviceSecret(String grant)throws Exception {
        byte[] derived=MessageDigest.getInstance("SHA-256").digest(("scc-b09-device-key-v1:"+verifier+":"+grant).getBytes(StandardCharsets.UTF_8));
        return Base64.encodeToString(derived,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);
    }
    Uri begin() throws Exception{return begin(null);}
    Uri begin(String attempt) throws Exception{
        if(attempt!=null&&!isTrial(attempt))throw new IllegalArgumentException("Invalid attempt");
        byte[] bytes=MessageDigest.getInstance("SHA-256").digest(verifier.getBytes(StandardCharsets.UTF_8));
        StringBuilder hex=new StringBuilder(64);
        for(byte b:bytes){hex.append(Character.forDigit((b>>4)&15,16));hex.append(Character.forDigit(b&15,16));}
        return Uri.parse(WEB_ORIGIN+"/#b09-owner?challenge="+hex+"&state="+state+(trial==null?"":"&trial="+trial)+(attempt==null?"":"&attempt="+attempt));
    }
    String grant(Uri callback){
        if(callback==null||!current()||callback.getUserInfo()!=null||callback.getPort()!=-1||callback.getEncodedQuery()!=null||
           !CALLBACK_PATH.equals(callback.getPath())||!CALLBACK_ORIGIN.equals(callback.getScheme()+"://"+callback.getHost()))return null;
        String fragment=callback.getEncodedFragment();
        if(fragment==null||fragment.length()>210)return null;
        Uri params=Uri.parse("https://invalid.local/?"+fragment);
        if(params.getQueryParameterNames().size()!=2||params.getQueryParameters("grant").size()!=1||params.getQueryParameters("state").size()!=1)return null;
        String value=params.getQueryParameter("grant");
        if(!state.equals(params.getQueryParameter("state"))||value==null||
          !value.matches("b09g\\.[0-9a-f-]{36}\\.[0-9a-f-]{36}\\.[A-Za-z0-9_-]{43}"))return null;
        if(trial!=null&&!trial.equals(value.split("\\.",-1)[2]))return null;
        return value;
    }
}
