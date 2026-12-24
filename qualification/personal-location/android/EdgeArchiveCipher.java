package app.smartcarconnect.releasebridge;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class EdgeArchiveCipher {
    private EdgeArchiveCipher(){}
    static byte[] seal(SecretKey key,String binding,byte[] clear)throws Exception{
        Cipher c=Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE,key);
        c.updateAAD(binding.getBytes(StandardCharsets.UTF_8));
        byte[] iv=c.getIV(), data=c.doFinal(clear);
        if(iv.length!=12)throw new IllegalStateException("Unexpected GCM IV");
        return ByteBuffer.allocate(12+data.length).put(iv).put(data).array();
    }
    static byte[] open(SecretKey key,String binding,byte[] packed)throws Exception{
        if(packed==null||packed.length<28||packed.length>4096)throw new IllegalArgumentException("Invalid archive envelope");
        ByteBuffer b=ByteBuffer.wrap(packed);byte[] iv=new byte[12];b.get(iv);byte[] enc=new byte[b.remaining()];b.get(enc);
        Cipher c=Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,iv));
        c.updateAAD(binding.getBytes(StandardCharsets.UTF_8));
        return c.doFinal(enc);
    }
}
