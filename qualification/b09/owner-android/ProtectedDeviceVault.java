package app.smartcarconnect.b00syntheticpair;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Encrypted active and staged device keys; only non-coordinate control revision metadata persists. */
final class ProtectedDeviceVault {
    private static final String ALIAS="scc-b09-owner-trial-v1",NAME="scc_b09_owner_trial";
    private final SharedPreferences prefs;
    ProtectedDeviceVault(Context context){prefs=context.getSharedPreferences(NAME,Context.MODE_PRIVATE);}
    private SecretKey key(boolean create)throws Exception{
        KeyStore ks=KeyStore.getInstance("AndroidKeyStore");ks.load(null);
        if(ks.containsAlias(ALIAS))return (SecretKey)ks.getKey(ALIAS,null);
        if(!create)throw new IllegalStateException("Missing device key");
        KeyGenerator gen=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
        gen.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true).build());
        return gen.generateKey();
    }
    private String encrypt(String value)throws Exception{
        if(value==null||value.length()>512)throw new IllegalArgumentException("Invalid vault value");
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,key(true));
        String iv=Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP);
        String encrypted=Base64.encodeToString(cipher.doFinal(value.getBytes(StandardCharsets.UTF_8)),Base64.NO_WRAP);
        return iv+"."+encrypted;
    }
    private String decrypt(String v)throws Exception{
        if(v==null)return null;
        String[] parts=v.split("\\.",2);if(parts.length!=2)throw new IllegalStateException("Invalid vault");
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,key(false),new GCMParameterSpec(128,Base64.decode(parts[0],Base64.NO_WRAP)));
        return new String(cipher.doFinal(Base64.decode(parts[1],Base64.NO_WRAP)),StandardCharsets.UTF_8);
    }
    private static void credential(String value){
        if(value==null||!value.startsWith("b01d.")||value.length()>128)throw new IllegalArgumentException("Invalid device");
    }
    synchronized AccountPhoneHandoff accountHandoff() throws Exception {
        String data=decrypt(prefs.getString("accountHandoff",null));
        return data==null?null:AccountPhoneHandoff.parse(data);
    }
    synchronized void accountHandoff(AccountPhoneHandoff handoff)throws Exception{
        SharedPreferences.Editor e=prefs.edit();
        if(handoff==null)e.remove("accountHandoff");else e.putString("accountHandoff",encrypt(handoff.encoded().toString()));
        if(!e.commit())throw new IllegalStateException("Handoff save failed");
    }
    synchronized void write(String value)throws Exception{
        credential(value);
        if("withdraw".equals(state().action))throw new IllegalStateException("Pending withdrawal");
        String old=read();
        String[] target=value.split("\\.",4);
        if(old!=null&&target.length==4&&old.startsWith("b01d."+target[1]+"."+target[2]+"."))return;
        if(!prefs.edit().putString("credential",encrypt(value)).remove("rotation").remove("workControl").commit())
            throw new IllegalStateException("Save failed");
    }
    synchronized String read()throws Exception{return decrypt(prefs.getString("credential",null));}
    synchronized boolean maintainDurable(ProtectedTransport wire,long now)throws Exception{
        return DurableDeviceRenewal.maintain(new DurableDeviceRenewal.Vault(){
            public String active()throws Exception{return decrypt(prefs.getString("durableCredential",null));}
            public String staged()throws Exception{return decrypt(prefs.getString("durableRotation",null));}
            public void stage(String value)throws Exception{
                if(!prefs.edit().putString("durableRotation",encrypt(value)).commit())throw new IllegalStateException("Durable staging failed");
            }
            public void promote(String value)throws Exception{
                if(!value.equals(staged()))throw new IllegalStateException("Durable rotation changed");
                if(!prefs.edit().putString("durableCredential",encrypt(value)).remove("durableRotation").commit())
                    throw new IllegalStateException("Durable promotion failed");
            }
        },wire.durableDeviceWire(),prefix->{
            byte[] secret=new byte[32];new java.security.SecureRandom().nextBytes(secret);
            return prefix+Base64.encodeToString(secret,Base64.URL_SAFE|Base64.NO_WRAP|Base64.NO_PADDING);
        },now);
    }
    synchronized String readDurable()throws Exception{return decrypt(prefs.getString("durableCredential",null));}
    synchronized String durableEnrollmentCandidate(String attempt)throws Exception{
        String raw=decrypt(prefs.getString("durableEnrollmentCandidate",null));
        if(raw==null)return null;
        org.json.JSONObject p=new org.json.JSONObject(raw);
        long ends=p.optLong("ends",0L),now=System.currentTimeMillis();
        return attempt.equals(p.optString("attempt"))&&ends>now&&ends<=now+120_000L?p.optString("credential",null):null;
    }
    synchronized void durableEnrollmentCandidate(String attempt,String credential)throws Exception{
        if(!AccountPhoneHandoff.isTrial(attempt)||DurableDeviceRenewal.prefix(credential)==null)
            throw new IllegalArgumentException("Invalid durable enrollment");
        String value=new org.json.JSONObject().put("attempt",attempt).put("credential",credential)
            .put("ends",System.currentTimeMillis()+120_000L).toString();
        if(!prefs.edit().putString("durableEnrollmentCandidate",encrypt(value)).commit())
            throw new IllegalStateException("Durable enrollment staging failed");
    }
    synchronized void writeDurable(String value)throws Exception{
        if(DurableDeviceRenewal.prefix(value)==null)throw new IllegalArgumentException("Invalid durable device");
        if(!prefs.edit().putString("durableCredential",encrypt(value)).remove("durableRotation").remove("durableEnrollmentCandidate").commit())
            throw new IllegalStateException("Durable device save failed");
    }
    synchronized void stage(String value)throws Exception{
        credential(value);
        if(!prefs.edit().putString("rotation",encrypt(value)).commit())throw new IllegalStateException("Stage failed");
    }
    synchronized String pending()throws Exception{return decrypt(prefs.getString("rotation",null));}
    synchronized void promote(String value)throws Exception{
        if(!value.equals(pending()))throw new IllegalStateException("Rotation changed");
        if(!prefs.edit().putString("credential",encrypt(value)).remove("rotation").commit())throw new IllegalStateException("Promotion failed");
    }
    synchronized ProtectedControlState state(){return ProtectedControlState.decode(prefs.getString("workControl",null));}
    synchronized void state(ProtectedControlState value){
        if(!prefs.edit().putString("workControl",value.encode()).commit())throw new IllegalStateException("Work control save failed");
    }
}
