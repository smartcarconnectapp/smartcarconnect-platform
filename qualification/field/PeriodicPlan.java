package app.smartcarconnect.b00qualification;

/** Monotonic five-minute schedule. No total-work or sample-count limit: server scope and explicit Stop govern work. */
public final class PeriodicPlan {
 public static final long PERIOD=300000L,SLOT_LIMIT=60000L;
 private final long start;private long index;
 public PeriodicPlan(long start){this.start=start;}
 public long index(){return index;}
 public long due(){return Math.addExact(start,Math.multiplyExact(PERIOD,index));}
 public long waitMs(long now){return Math.max(0,due()-now);}
 public boolean missedWindow(long now){return now>=due()+SLOT_LIMIT;}
 public long requestBudget(long now){return Math.max(0,Math.min(SLOT_LIMIT,due()+SLOT_LIMIT-now));}
 public void advance(){index++;}
 public void skipMissed(long now){index=Math.max(index+1,(now-start)/PERIOD);if(missedWindow(now))index++;}
}
