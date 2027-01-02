package app.smartcarconnect.releasebridge;
import android.content.Context;

/** Local retention choice, version- and handset-credential-bound. No token or coordinates. */
final class EdgeArchiveConsent {
 private static final String PREFS="scc_edge_archive_consent_v2_offline";
 private EdgeArchiveConsent(){}
 static Boolean read(Context context,String prefix){
  if(!valid(prefix))return null;
  var prefs=context.getSharedPreferences(PREFS,Context.MODE_PRIVATE);
  if(!prefix.equals(prefs.getString("device",null)))return null;
  String choice=prefs.getString("choice",null);
  return "yes".equals(choice)?Boolean.TRUE:"no".equals(choice)?Boolean.FALSE:null;
 }
 static boolean save(Context context,String prefix,boolean allowed){
  return valid(prefix)&&context.getSharedPreferences(PREFS,Context.MODE_PRIVATE).edit().putString("device",prefix)
   .putString("choice",allowed?"yes":"no").commit();
 }
 static boolean allows(Context context,String credential){return Boolean.TRUE.equals(read(context,DurableDeviceRenewal.prefix(credential)));}
 private static boolean valid(String p){return p!=null&&p.matches("sccad1\\.[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\\.");}
}
