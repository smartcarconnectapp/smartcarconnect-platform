package app.smartcarconnect.b00qualification;

/** Bounded trial schedule. No catch-up bursts; elapsed time, not wall clock. */
public final class PeriodicPlan {
    public static final long PERIOD=300000, SLOT_LIMIT=60000, SESSION=720000;
    public static final int SLOTS=3;
    private final long start;
    private int index;
    public PeriodicPlan(long start){this.start=start;}
    public int index(){return index;}
    public boolean finished(){return index>=SLOTS;}
    public long due(){if(finished())throw new IllegalStateException();return start+PERIOD*index;}
    public long waitMs(long now){return Math.max(0,due()-now);}
    public boolean missedWindow(long now){return now>=due()+SLOT_LIMIT;}
    public long requestBudget(long now){return Math.max(0,Math.min(SLOT_LIMIT,due()+SLOT_LIMIT-now));}
    public void advance(){if(finished())throw new IllegalStateException();index++;}
}
