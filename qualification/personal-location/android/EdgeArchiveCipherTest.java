package app.smartcarconnect.releasebridge;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import javax.crypto.KeyGenerator;
final class EdgeArchiveCipherTest {
 public static void main(String[] args)throws Exception{
  KeyGenerator g=KeyGenerator.getInstance("AES");g.init(256);var key=g.generateKey();
  byte[] raw="synthetic GPS event".getBytes(StandardCharsets.UTF_8);
  byte[] a=EdgeArchiveCipher.seal(key,"scope:event:time",raw),b=EdgeArchiveCipher.seal(key,"scope:event:time",raw);
  if(Arrays.equals(a,b)||!Arrays.equals(raw,EdgeArchiveCipher.open(key,"scope:event:time",a)))throw new AssertionError("GCM");
  try{EdgeArchiveCipher.open(key,"wrong scope",a);throw new AssertionError("wrong AAD accepted");}catch(javax.crypto.AEADBadTagException expected){}
  a[a.length-1]^=1;
  try{EdgeArchiveCipher.open(key,"scope:event:time",a);throw new AssertionError("tampered accepted");}catch(javax.crypto.AEADBadTagException expected){}
  System.out.println("EDGE_ARCHIVE_CIPHER_PASS 4");
 }
}
