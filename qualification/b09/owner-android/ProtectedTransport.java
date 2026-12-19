package app.smartcarconnect.b00syntheticpair;

import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;

/** Default platform TLS validation; no redirects, arbitrary host entry, or secret logging. */
final class ProtectedTransport {
    static final String ORIGIN="https://scc-b09-online-field-staging.onrender.com";
    private HttpsURLConnection active;
    private boolean closed;
    static final class Reply {
        final int code; final JSONObject data;
        Reply(int code,JSONObject data){this.code=code;this.data=data;}
        boolean ok(){return code==200&&"ready".equals(data.optString("status"));}
        boolean retry(){return code>=500||code==429;}
    }
    Reply post(String action,String bearer,String json) throws Exception {
        if(!action.matches("verify|switch_check|start|permit|ingest|stop|rotate|withdraw")||bearer==null||bearer.length()>12000)
            throw new IOException("Invalid request state");
        return request("/api/b09/owner-work/"+action,bearer,json);
    }
    Reply redeemAccount(String json)throws Exception{return request("/api/b09/owner-trial/redeem",null,json);}
    Reply claimAccount(String json)throws Exception{return request("/api/b09/owner-trial/claim",null,json);}
    private Reply request(String path,String bearer,String json)throws Exception{
        HttpsURLConnection c=(HttpsURLConnection)new URL(ORIGIN+path).openConnection();
        synchronized(this){if(closed)throw new IOException("Connection closed");if(active!=null)throw new IOException("Request in flight");active=c;}
        try{
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setConnectTimeout(4500);c.setReadTimeout(5500);
            c.setRequestMethod("POST");c.setDoOutput(true);
            if(bearer!=null)c.setRequestProperty("Authorization","Bearer "+bearer);
            c.setRequestProperty("Content-Type","application/json");
            byte[] body=json.getBytes(StandardCharsets.UTF_8);
            c.setFixedLengthStreamingMode(body.length);
            try(OutputStream stream=c.getOutputStream()){stream.write(body);}
            int code=c.getResponseCode();
            if(code!=200&&code!=400&&code!=401&&code!=403&&code!=409)return new Reply(code,new JSONObject());
            InputStream raw=code==200?c.getInputStream():c.getErrorStream();
            if(raw==null)return new Reply(code,new JSONObject());
            try(InputStream in=raw; ByteArrayOutputStream result=new ByteArrayOutputStream()){
                byte[] chunk=new byte[1024];
                for(int n;(n=in.read(chunk))!=-1;){if(result.size()+n>8192)throw new IOException("Invalid response");result.write(chunk,0,n);}
                return new Reply(code,new JSONObject(result.toString("UTF-8")));
            }
        }finally{c.disconnect();synchronized(this){if(active==c)active=null;}}
    }
    synchronized void close(){closed=true;if(active!=null)active.disconnect();}
}
