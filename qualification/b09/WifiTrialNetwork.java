package app.smartcarconnect.b00syntheticpair;

import java.io.InputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

final class WifiTrialNetwork {
    static String check() {
        String result = attempt("/healthz", null);
        android.util.Log.i("SccB09Wifi", "connectivity=" + result);
        return result;
    }

    static boolean request(String path, JSONObject payload) {
        return "READY".equals(attempt(path, payload));
    }

    private static String attempt(String path, JSONObject payload) {
        if (!(("/healthz".equals(path) && payload == null) ||
              ("/fixture/pair".equals(path) && payload != null))) return "INVALID_RESPONSE";
        HttpsURLConnection c = null;
        try {
            c = (HttpsURLConnection) new URL(ProtectedTransport.ORIGIN + path).openConnection(java.net.Proxy.NO_PROXY);
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setConnectTimeout(4000);
            c.setReadTimeout(6000);
            if (payload != null) {
                byte[] bytes = payload.toString().getBytes(StandardCharsets.UTF_8);
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setFixedLengthStreamingMode(bytes.length);
                c.setRequestProperty("Content-Type", "application/json");
                try (java.io.OutputStream out = c.getOutputStream()) { out.write(bytes); }
            }
            if (c.getResponseCode() != 200) return "INVALID_RESPONSE";
            try (InputStream in = c.getInputStream(); java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream()) {
                byte[] bytes = new byte[256];
                for (int n; (n = in.read(bytes)) >= 0; ) {
                    if (out.size() + n > 1024) return "INVALID_RESPONSE";
                    out.write(bytes, 0, n);
                }
                return "ready".equals(new JSONObject(out.toString("UTF-8")).optString("status")) ? "READY" : "INVALID_RESPONSE";
            }
                } catch (javax.net.ssl.SSLException e) { return "TLS"; }
        catch (java.net.SocketTimeoutException e) { return "TIMEOUT"; }
        catch (java.net.ConnectException | java.net.NoRouteToHostException e) { return "NETWORK"; }
        catch (Exception ignored) { return "INVALID_RESPONSE"; }
        finally { if (c != null) c.disconnect(); }
    }
}
