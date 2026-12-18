package app.smartcarconnect.b00syntheticpair;
final class PilotPair {
 final String host,secret;
 private PilotPair(String h,String s){host=h;secret=s;}
 static PilotPair parse(String raw){
  if(raw==null||raw.length()>180)return null;
  String[] p=raw.split("\\n",-1);
  if(p.length!=3||!"SCC-B00-PAIR-1".equals(p[0])||!p[1].matches("https://[a-z0-9-]{1,63}\\.trycloudflare\\.com")||!p[2].matches("[0-9a-f]{64}"))return null;
  return new PilotPair(p[1],p[2]);
 }
}
