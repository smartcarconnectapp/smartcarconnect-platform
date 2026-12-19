package app.smartcarconnect.b09stagingdevice;

import java.util.Objects;

/** Durable handset credential maintenance, isolated from consent and trial work. */
final class DurableDeviceRenewal {
    static final long RENEW_WINDOW_MS=7L*24*60*60*1000;
    interface Vault { String active() throws Exception; String staged() throws Exception;
        void stage(String value) throws Exception; void promote(String value) throws Exception; }
    interface Wire { long verify(String credential) throws Exception;
        long rotate(String active,String replacement) throws Exception; }
    interface Next { String create(String devicePrefix) throws Exception; }
    static String prefix(String token) {
        if(token==null||!token.matches("sccad1\\.[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\\.[A-Za-z0-9_-]{43}"))return null;
        return token.substring(0,token.lastIndexOf('.')+1);
    }
    static boolean maintain(Vault v,Wire w,Next factory,long now) throws Exception {
        String active=v.active(),p=prefix(active);
        if(p==null)return false; // Never rotate a B09 trial or a B01 credential here.
        String staged=v.staged();
        if(staged!=null){
            if(!p.equals(prefix(staged))||Objects.equals(active,staged))return false;
            // Verify the staged token first so a lost response does not require re-pairing.
            if(w.verify(staged)>now){v.promote(staged);return true;}
        }
        long expires=w.verify(active);
        if(expires<=now)return false; // Revocation/expiry is not a prompt to enroll or start.
        if(expires-now>RENEW_WINDOW_MS)return true;
        if(staged==null){
            staged=factory.create(p);
            if(!p.equals(prefix(staged))||active.equals(staged))return false;
            v.stage(staged);
        }
        if(w.rotate(active,staged)>now){v.promote(staged);return true;}
        // The working token remains active unless a replacement was confirmed.
        return w.verify(active)>now;
    }
}
