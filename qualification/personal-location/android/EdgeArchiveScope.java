package app.smartcarconnect.releasebridge;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
final class EdgeArchiveScope {
 private EdgeArchiveScope(){}
 static String hash(String prefix,String kind,String vehicle,String period,String scope)throws Exception{
  if(prefix==null||!prefix.matches("sccad1\\.[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\\.")||
   kind==null||(!kind.equals("PERSONAL")&&!kind.equals("PERSONAL_GUEST")&&!kind.equals("COMPANY"))||
   !PersonalLocationLease.uuid(vehicle)||!PersonalLocationLease.uuid(period)||!PersonalLocationLease.uuid(scope))
   throw new SecurityException("Invalid archive scope");
  byte[] bytes=MessageDigest.getInstance("SHA-256").digest(("scc-edge-scope-v1:"+prefix+":"+kind+":"+vehicle+":"+period+":"+scope).getBytes(StandardCharsets.UTF_8));
  StringBuilder b=new StringBuilder(64);for(byte x:bytes)b.append(String.format(java.util.Locale.ROOT,"%02x",x&255));return b.toString();
 }
 static String request(String url){
  if(url==null)return null;
  java.util.regex.Matcher m=java.util.regex.Pattern.compile("^https://smartcarconnect\\.vercel\\.app/gps/phone\\.html\\?historyRequest=([0-9a-f-]{36})$").matcher(url);
  return m.matches()&&PersonalLocationLease.uuid(m.group(1))?m.group(1):null;
 }
}
