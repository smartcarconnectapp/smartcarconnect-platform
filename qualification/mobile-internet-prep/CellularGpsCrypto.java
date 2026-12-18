package app.smartcarconnect.b00syntheticpair;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** Per-trial master is only copied locally; only derived bearer traverses edge. */
final class CellularGpsCrypto implements AutoCloseable {
 private static final SecureRandom RANDOM=new SecureRandom();
 private static final String PREFIX="SCC B00 GPS v1 ";
 private final byte[] outgoing,incoming;
 final String bearer;
 CellularGpsCrypto(String privateCode)throws GeneralSecurityException {
  byte[] master=unhex(privateCode);
  if(master.length!=32)throw new GeneralSecurityException("code");
  try{bearer=hex(derive(master,"bearer"));outgoing=derive(master,"c2s");incoming=derive(master,"s2c");}
  finally{Arrays.fill(master,(byte)0);}
 }
 private static byte[] derive(byte[] master,String purpose)throws GeneralSecurityException{
  Mac m=Mac.getInstance("HmacSHA256");m.init(new SecretKeySpec(master,"HmacSHA256"));
  return m.doFinal((PREFIX+purpose).getBytes(StandardCharsets.UTF_8));
 }
 static String hex(byte[] value){StringBuilder b=new StringBuilder(value.length*2);for(byte v:value)b.append(Character.forDigit((v>>>4)&15,16)).append(Character.forDigit(v&15,16));return b.toString();}
 static byte[] unhex(String value)throws GeneralSecurityException{
  if(value==null||value.length()%2!=0||value.length()>8192||!value.matches("[0-9a-f]+"))throw new GeneralSecurityException("hex");
  byte[] b=new byte[value.length()/2];for(int i=0;i<b.length;i++)b[i]=(byte)((Character.digit(value.charAt(2*i),16)<<4)|Character.digit(value.charAt(2*i+1),16));return b;
 }
 private static byte[] aad(String direction,String path){return (PREFIX+direction+" "+path).getBytes(StandardCharsets.UTF_8);}
 static String seal(byte[] key,String direction,String path,byte[] iv,String clear)throws GeneralSecurityException{
  if(iv.length!=12)throw new GeneralSecurityException("iv");
  Cipher c=Cipher.getInstance("AES/GCM/NoPadding");c.init(Cipher.ENCRYPT_MODE,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,iv));c.updateAAD(aad(direction,path));
  return hex(iv)+"."+hex(c.doFinal(clear.getBytes(StandardCharsets.UTF_8)));
 }
 static String open(byte[] key,String direction,String path,String envelope)throws GeneralSecurityException{
  if(envelope==null||!envelope.matches("[0-9a-f]{24}\\.[0-9a-f]{32,8192}")||envelope.length()%2!=1)throw new GeneralSecurityException("envelope");
  byte[] iv=unhex(envelope.substring(0,24)),ct=unhex(envelope.substring(25));
  Cipher c=Cipher.getInstance("AES/GCM/NoPadding");c.init(Cipher.DECRYPT_MODE,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,iv));c.updateAAD(aad(direction,path));
  return new String(c.doFinal(ct),StandardCharsets.UTF_8);
 }
 static void selfTest()throws GeneralSecurityException{
  byte[] fixture=new byte[32],iv=unhex("000102030405060708090a0b");
  byte[] send=derive(fixture,"c2s"),receive=derive(fixture,"s2c");
  try{
   if(!hex(derive(fixture,"bearer")).equals("4be220b2589f0fe40062387d293e0e7a49a96874f1be2f1957a8d5c4cb22af87"))throw new GeneralSecurityException("KAT bearer");
   if(!seal(send,"c2s","/fixture/pair",iv,"B00-test").equals("000102030405060708090a0b.9878728766465fa6c14838fb588132c6b5e4cd6de05126d6"))throw new GeneralSecurityException("KAT send");
   String response="000102030405060708090a0b.f3be2d9cc9ee9cd8e6929b8cb4a93b8b73151d7c03047f23";
   if(!open(receive,"s2c","/fixture/receipt",response).equals("B00-test"))throw new GeneralSecurityException("KAT receive");
   boolean rejected=false;try{open(receive,"s2c","/fixture/pair",response);}catch(GeneralSecurityException expected){rejected=true;}
   if(!rejected)throw new GeneralSecurityException("KAT binding");
  }finally{Arrays.fill(send,(byte)0);Arrays.fill(receive,(byte)0);}
 }
 String request(String path,String clear)throws GeneralSecurityException{byte[] iv=new byte[12];RANDOM.nextBytes(iv);return seal(outgoing,"c2s",path,iv,clear);}
 String response(String path,String envelope)throws GeneralSecurityException{return open(incoming,"s2c",path,envelope);}
 @Override public void close(){Arrays.fill(outgoing,(byte)0);Arrays.fill(incoming,(byte)0);}
}
