package app.smartcarconnect.releasebridge;

final class FreshFixQualityTest {
    static void check(boolean ok,String name){if(!ok)throw new AssertionError(name);}
    public static void main(String[] args){
        check(!FreshFixQuality.valid(500,999,1000),"cached fix rejected");
        check(!FreshFixQuality.valid(Float.NaN,1000,1000),"invalid accuracy rejected");
        check(!FreshFixQuality.preferred(500),"500 m not preferred");
        check(FreshFixQuality.preferred(30),"30 m target accepted");
        check(FreshFixQuality.replace(500,1000,40,2000),"prefer improved fix");
        check(!FreshFixQuality.replace(40,2000,500,3000),"avoid poor replacement");
        check(FreshFixQuality.replace(40,2000,500,18000),"stale best expires in motion");
        check(!FreshFixQuality.replace(40,2000,10,1000),"reject out-of-order callback");
        check(!FreshFixQuality.recent(1000,16001),"no outdated fallback");
        check(FreshFixQuality.recent(1000,16000),"bounded recent fallback");
        check(!FreshFixQuality.recent(2000,1000),"no future monotonic timestamp");
        System.out.println("FRESH_FIX_QUALITY_OK 11");
    }
}
