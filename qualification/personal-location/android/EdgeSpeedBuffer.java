package app.smartcarconnect.releasebridge;
import java.util.LinkedHashMap;
/** Optional measured speed for active upload only: no new file or archive field. */
final class EdgeSpeedBuffer {
 static final class Reading { final float speed,accuracy; Reading(float s,float a){speed=s;accuracy=a;} }
 private final LinkedHashMap<String,Reading> pending=new LinkedHashMap<>();
 private boolean enabled;
 synchronized void enable(boolean value){enabled=value;if(!value)pending.clear();}
 synchronized void remember(String id,boolean hasSpeed,boolean hasAccuracy,float speed,float accuracy,float positionAccuracy){
  if(!enabled||!hasSpeed||!hasAccuracy||!Float.isFinite(speed)||!Float.isFinite(accuracy)||!Float.isFinite(positionAccuracy)||
   speed<0||speed>100||accuracy<=0||accuracy>2||positionAccuracy<1||positionAccuracy>30)return;
  pending.put(id,new Reading(speed,accuracy));
  while(pending.size()>64)pending.remove(pending.keySet().iterator().next());
 }
 synchronized Reading get(String id){return enabled?pending.get(id):null;}
 synchronized void remove(String id){pending.remove(id);}
}
