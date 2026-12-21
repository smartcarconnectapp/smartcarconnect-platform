package app.smartcarconnect.releasebridge;

/** Conservative phone-motion signal, not identification of a vehicle or driver. No persistence. */
final class RouteWatchMotion {
    enum Decision { MOVING, STATIONARY, UNKNOWN }
    private static final float MIN_MOVING_MPS=4f, MAX_STATIONARY_MPS=1.5f;
    static Decision assess(boolean simulation,boolean hasSpeed,boolean hasAccuracy,float speed,float accuracy){
        if(simulation||!hasSpeed||!hasAccuracy||!Float.isFinite(speed)||!Float.isFinite(accuracy)
                ||speed<0f||speed>70f||accuracy<=0f||accuracy>2f)return Decision.UNKNOWN;
        if(speed-2f*accuracy>=MIN_MOVING_MPS)return Decision.MOVING;
        if(speed+2f*accuracy<=MAX_STATIONARY_MPS)return Decision.STATIONARY;
        return Decision.UNKNOWN;
    }
    static boolean maySend(boolean watch,Decision d){return !watch||d==Decision.MOVING;}
}
