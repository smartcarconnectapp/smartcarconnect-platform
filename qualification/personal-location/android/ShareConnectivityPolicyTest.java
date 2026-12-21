package app.smartcarconnect.releasebridge;
public final class ShareConnectivityPolicyTest {
    public static void main(String[] args){
        long c=100L,b=c+ShareConnectivityPolicy.START_MS;
        if(!ShareConnectivityPolicy.mayStart(false,true,b-1,b)||
           ShareConnectivityPolicy.mayStart(true,true,b-1,b)||
           ShareConnectivityPolicy.mayStart(false,false,b-1,b)||
           ShareConnectivityPolicy.mayStart(false,true,b,b))throw new AssertionError("consent lifecycle");
        for(int s:new int[]{408,429,500,502,503,504})if(!ShareConnectivityPolicy.temporary(s))throw new AssertionError("transient");
        for(int s:new int[]{200,400,401,403,409})if(ShareConnectivityPolicy.temporary(s))throw new AssertionError("not transient");
        if(ShareConnectivityPolicy.end(c,c+1000,ShareConnectivityPolicy.MAX_SHARE_MS)!=c+ShareConnectivityPolicy.MAX_SHARE_MS||
            ShareConnectivityPolicy.end(c,c+1000,500)!=c+1500)throw new AssertionError("authorization end");
        System.out.println("SCC_SHARE_CONNECTIVITY_POLICY_JVM_PASS");
    }
}