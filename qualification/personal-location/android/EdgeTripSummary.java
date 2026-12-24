package app.smartcarconnect.releasebridge;

import java.util.List;
final class EdgeTripSummary {
 static final class Fix {
  final long at;final double lat,lon,accuracy;
  Fix(long at,double lat,double lon,double accuracy){this.at=at;this.lat=lat;this.lon=lon;this.accuracy=accuracy;}
 }
 static final class Result {
  long coveredMs,movingMs,nearMs,unknownMs;
  double measuredMeters;
  int usableLegs;
 }
 static boolean quality(Fix p){return p!=null&&Double.isFinite(p.lat)&&Double.isFinite(p.lon)&&p.lat>=-90&&p.lat<=90&&p.lon>=-180&&p.lon<=180&&p.accuracy>0&&p.accuracy<=30;}
 static double distance(Fix a,Fix b){
  double lat1=Math.toRadians(a.lat),lat2=Math.toRadians(b.lat);
  double h=Math.pow(Math.sin((lat2-lat1)/2),2)+Math.cos(lat1)*Math.cos(lat2)*Math.pow(Math.sin(Math.toRadians(b.lon-a.lon)/2),2);
  return 12_742_000d*Math.asin(Math.sqrt(Math.max(0,Math.min(1,h))));
 }
 static Result analyze(List<Fix> actual){
  Result out=new Result();
  for(int i=1;i<actual.size();i++){
   Fix a=actual.get(i-1),b=actual.get(i);
   if(a==null||b==null||b.at<=a.at)continue;
   long dt=b.at-a.at;out.coveredMs+=dt;
   if(dt>180_000L||!quality(a)||!quality(b)){out.unknownMs+=dt;continue;}
   double d=distance(a,b),uncertainty=a.accuracy+b.accuracy;
   if(!Double.isFinite(d)||d>70*(dt/1000d)+uncertainty){out.unknownMs+=dt;continue;}
   out.usableLegs++;
   if(d>Math.max(20d,uncertainty))out.measuredMeters+=d;
   double lower=Math.max(0,d-uncertainty)/(dt/1000d),upper=(d+uncertainty)/(dt/1000d);
   if(lower>=1.5d)out.movingMs+=dt;
   else if(dt>=60_000L&&upper<=1.5d)out.nearMs+=dt;
   else out.unknownMs+=dt;
  }
  return out;
 }
}
