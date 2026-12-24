package app.smartcarconnect.releasebridge;

import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;

/** Default platform TLS validation; no redirects, arbitrary host entry, or secret logging. */
final class ProtectedTransport {
    static final String ORIGIN="https://smartcarconnect.vercel.app";
    private HttpsURLConnection active;
    private boolean closed;
    static final class Reply {
        final int code; final JSONObject data;
        Reply(int code,JSONObject data){this.code=code;this.data=data;}
        boolean ok(){return code==200&&"ready".equals(data.optString("status"));}
        boolean retry(){return ShareConnectivityPolicy.temporary(code);}
    }
    Reply claimDurableEnrollment(String body)throws Exception{
        return request("/api/b09/durable-device/claim",null,body);
    }
    Reply claimHomeShare(String id,String bearer)throws Exception{
        if(!PersonalLocationLease.uuid(id)||DurableDeviceRenewal.prefix(bearer)==null)throw new IOException("Invalid home share request");
        return request("/api/b09/home-share/claim",bearer,new JSONObject().put("requestId",id).toString());
    }
    Reply claimEdgeArchive(String requestId,String bearer)throws Exception{
        if(!PersonalLocationLease.uuid(requestId)||DurableDeviceRenewal.prefix(bearer)==null)throw new IOException("Invalid archive request");
        return request("/api/vehicles/owner-edge-archive-claim",bearer,new JSONObject().put("requestId",requestId).toString());
    }
    Reply phoneGps(PhoneLocationKind kind,String bearer,JSONObject body)throws Exception{
        return phoneGps(kind,bearer,body,null);
    }
    Reply phoneGps(PhoneLocationKind kind,String bearer,JSONObject body,String diagnostic)throws Exception{
        boolean permit="permit".equals(body.optString("action"));
        return request(kind.endpoint,bearer,body.toString(),permit,permit?diagnostic:null);
    }
    DurableDeviceRenewal.Wire durableDeviceWire(){
        return new DurableDeviceRenewal.Wire(){
            public long verify(String credential)throws Exception{return expiry(request("/api/b09/durable-device/verify",credential,"{}"));}
            public long rotate(String active,String replacement)throws Exception{
                byte[] digest=java.security.MessageDigest.getInstance("SHA-256").digest(replacement.getBytes(StandardCharsets.UTF_8));
                StringBuilder hex=new StringBuilder(64);
                for(byte x:digest){hex.append(Character.forDigit((x>>4)&15,16));hex.append(Character.forDigit(x&15,16));}
                return expiry(request("/api/b09/durable-device/rotate",active,new JSONObject().put("nextDigest",hex.toString()).toString()));
            }
            private long expiry(Reply r)throws Exception{
                if(r.retry())throw new IOException("Device permission temporarily unavailable");
                return r.ok()?java.time.Instant.parse(r.data.getString("validUntil")).toEpochMilli():0L;
            }
        };
    }
    private Reply request(String path,String bearer,String json)throws Exception{return request(path,bearer,json,false,null);}
    private Reply request(String path,String bearer,String json,boolean liveCapable,String diagnostic)throws Exception{
        HttpsURLConnection c=(HttpsURLConnection)new URL(ORIGIN+path).openConnection();
        synchronized(this){if(closed)throw new IOException("Connection closed");if(active!=null)throw new IOException("Request in flight");active=c;}
        try{
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setConnectTimeout(4500);c.setReadTimeout(5500);
            c.setRequestMethod("POST");c.setDoOutput(true);
            if(bearer!=null)c.setRequestProperty("Authorization","Bearer "+bearer);
            c.setRequestProperty("Content-Type","application/json");
            if(liveCapable)c.setRequestProperty("X-SCC-Edge-Live-Capable","1");
            if(diagnostic!=null&&diagnostic.length()<=96)c.setRequestProperty("X-SCC-Edge-Diagnostic",diagnostic);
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
                try{return new Reply(code,new JSONObject(result.toString("UTF-8")));}
                catch(org.json.JSONException invalid){
                    if(code==200)throw new IOException("Invalid success response",invalid);
                    return new Reply(code,new JSONObject());
                }
            }
        }finally{c.disconnect();synchronized(this){if(active==c)active=null;}}
    }
    synchronized void close(){closed=true;if(active!=null)active.disconnect();}
}
