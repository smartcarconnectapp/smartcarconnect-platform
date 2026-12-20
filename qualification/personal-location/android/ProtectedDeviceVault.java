package app.smartcarconnect.releasebridge;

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

/** Encrypted active and staged device keys, scoped to this release namespace. */
final class ProtectedDeviceVault {
    static final Object ACCESS_LOCK=new Object();
    private static final String ALIAS="scc-release-device-v1",NAME="scc_release_device";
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
    boolean hasStoredDurable(){return prefs.contains("durableCredential");}
    synchronized String readDurable()throws Exception{return decrypt(prefs.getString("durableCredential",null));}
    synchronized String recentEnrollmentCredential()throws Exception{
        String raw=decrypt(prefs.getString("durableEnrollmentCandidate",null));
        if(raw==null)return null;
        String token=new org.json.JSONObject(raw).optString("credential",null);
        return DurableDeviceRenewal.prefix(token)!=null?token:null;
    }
    synchronized String durableEnrollmentCandidate(String attempt)throws Exception{
        String raw=decrypt(prefs.getString("durableEnrollmentCandidate",null));
        if(raw==null)return null;
        org.json.JSONObject p=new org.json.JSONObject(raw);
        long ends=p.optLong("ends",0L),now=System.currentTimeMillis();
        return attempt.equals(p.optString("attempt"))&&ends>now&&ends<=now+120_000L?p.optString("credential",null):null;
    }
    synchronized void durableEnrollmentCandidate(String attempt,String credential)throws Exception{
        if(!PersonalLocationLease.uuid(attempt)||DurableDeviceRenewal.prefix(credential)==null)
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
}
