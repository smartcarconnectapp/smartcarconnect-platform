package app.smartcarconnect.b00syntheticpair;

import java.io.InputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

final class WifiTrialNetwork {
    static boolean request(String path, JSONObject payload) {
        if (!(("/healthz".equals(path) && payload == null) ||
              ("/fixture/pair".equals(path) && payload != null))) return false;
        HttpsURLConnection c = null;
        try {
            c = (HttpsURLConnection) new URL(ProtectedTransport.ORIGIN + path).openConnection();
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
            if (c.getResponseCode() != 200) return false;
            try (InputStream in = c.getInputStream(); java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream()) {
                byte[] bytes = new byte[256];
                for (int n; (n = in.read(bytes)) >= 0; ) {
                    if (out.size() + n > 1024) return false;
                    out.write(bytes, 0, n);
                }
                return "ready".equals(new JSONObject(out.toString("UTF-8")).optString("status"));
            }
        } catch (Exception ignored) { return false; }
        finally { if (c != null) c.disconnect(); }
    }
}
