package app.smartcarconnect.releasebridge;

import android.content.Context;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import org.json.JSONArray;
import org.json.JSONObject;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;

/** Private, bounded archive. No exported read interface; upload accessor is active-share only. */
final class EdgeGpsArchive extends SQLiteOpenHelper {
    static final long RETENTION_MS=30L*24*60*60*1000, MAX_ROWS=65_000L, MAX_PAYLOAD_BYTES=1024L;
    private static final String NAME="scc_edge_gps_v1.db", ALIAS="scc-edge-gps-v1";
    EdgeGpsArchive(Context context){super(context,NAME,null,1);}
    @Override public void onCreate(SQLiteDatabase db){
        db.execSQL("CREATE TABLE point (event TEXT PRIMARY KEY, share TEXT NOT NULL, scope_hash TEXT NOT NULL, captured INTEGER NOT NULL, pending INTEGER NOT NULL CHECK(pending IN (0,1)), sealed BLOB NOT NULL)");
        db.execSQL("CREATE INDEX point_share_pending_time ON point(share,pending,captured)");
        db.execSQL("CREATE INDEX point_captured ON point(captured)");
        db.execSQL("CREATE INDEX point_owner_time ON point(scope_hash,captured,share)");
    }
    @Override public void onUpgrade(SQLiteDatabase db,int a,int b){throw new IllegalStateException("Unexpected GPS archive version");}
    private static SecretKey key(boolean create)throws Exception{
        KeyStore ks=KeyStore.getInstance("AndroidKeyStore");ks.load(null);
        if(ks.containsAlias(ALIAS))return (SecretKey)ks.getKey(ALIAS,null);
        if(!create)throw new IllegalStateException("GPS archive key unavailable");
        KeyGenerator g=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
        g.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true).build());
        return g.generateKey();
    }
    private static String binding(String hash,String share,String event,long captured){return "scc-edge-v1:"+hash+":"+share+":"+event+":"+captured;}
    private static void prune(SQLiteDatabase db,long now){
        db.delete("point","captured<=?",new String[]{Long.toString(now-RETENTION_MS)});
        db.execSQL("UPDATE point SET pending=0 WHERE pending=1 AND captured<=?",new Object[]{now-EdgeCapturePolicy.UPLOAD_MAX_AGE_MS});
        // Check a cheap row-id span first; only scan oldest rows when quota can be exceeded.
        long span;
        try(Cursor c=db.rawQuery("SELECT coalesce((SELECT max(rowid) FROM point)-(SELECT min(rowid) FROM point)+1,0)",null)){c.moveToFirst();span=c.getLong(0);}
        if(span>MAX_ROWS)db.execSQL("DELETE FROM point WHERE event IN (SELECT event FROM point ORDER BY captured DESC,event DESC LIMIT -1 OFFSET "+MAX_ROWS+")");
    }
    synchronized void append(String hash,String share,String event,long captured,long now,JSONObject packet)throws Exception{
        if(hash==null||!hash.matches("[0-9a-f]{64}")||!PersonalLocationLease.uuid(share)||!PersonalLocationLease.uuid(event)||captured>now||
          now-captured>=RETENTION_MS||!event.equals(packet.optString("eventId"))||!share.equals(packet.optString("shareId")))
            throw new IllegalArgumentException("Invalid archive binding");
        byte[] clear=packet.toString().getBytes(StandardCharsets.UTF_8);
        if(clear.length>MAX_PAYLOAD_BYTES-28)throw new IllegalArgumentException("Oversize archive event");
        SQLiteDatabase db=getWritableDatabase();
        db.beginTransaction();
        try{
            // Never regenerate a lost key over archived ciphertext or fall back to cleartext.
            boolean empty;
            try(Cursor c=db.rawQuery("SELECT 1 FROM point LIMIT 1",null)){empty=!c.moveToFirst();}
            byte[] sealed=EdgeArchiveCipher.seal(key(empty),binding(hash,share,event,captured),clear);
            ContentValues cv=new ContentValues();
            cv.put("event",event);cv.put("share",share);cv.put("scope_hash",hash);cv.put("captured",captured);cv.put("pending",1);cv.put("sealed",sealed);
            db.insertOrThrow("point",null,cv);
            prune(db,now);db.setTransactionSuccessful();
        } finally {db.endTransaction();}
    }
    synchronized JSONArray pendingForActiveShare(String hash,String share,long now,boolean offline,boolean history,long watermark)throws Exception{
        if(!PersonalLocationLease.uuid(share))throw new IllegalArgumentException("Invalid share");
        SQLiteDatabase db=getWritableDatabase();prune(db,now);
        JSONArray events=new JSONArray();
        long oldest=now-(offline?(history?OfflineShare.MAX:OfflineShare.LIVE):EdgeCapturePolicy.UPLOAD_MAX_AGE_MS);
        long newest=history?Math.min(now,watermark-1):now;
        if(offline&&!history)oldest=Math.max(oldest,watermark);
        try(Cursor c=db.rawQuery("SELECT event,captured,sealed FROM point WHERE scope_hash=? AND share=? AND pending=1 AND captured>? AND captured<=? ORDER BY captured,event LIMIT 16",
                new String[]{hash,share,Long.toString(oldest),Long.toString(newest)})){
            while(c.moveToNext()){
                String event=c.getString(0);long captured=c.getLong(1);
                JSONObject p=new JSONObject(new String(EdgeArchiveCipher.open(key(false),binding(hash,share,event,captured),c.getBlob(2)),StandardCharsets.UTF_8));
                if(!event.equals(p.optString("eventId"))||!share.equals(p.optString("shareId")))throw new IllegalStateException("Archive binding mismatch");
                JSONObject e=new JSONObject();
                for(String field:new String[]{"eventId","occurredAt","latitude","longitude","accuracyMeters"})e.put(field,p.get(field));
                events.put(e);
            }
        }
        return events;
    }
    synchronized void acknowledge(String share,JSONArray ids)throws Exception{
        if(!PersonalLocationLease.uuid(share)||ids.length()>16)throw new IllegalArgumentException("Invalid receipt");
        SQLiteDatabase db=getWritableDatabase();db.beginTransaction();
        try{
            ContentValues cv=new ContentValues();cv.put("pending",0);
            for(int i=0;i<ids.length();i++){String id=ids.getString(i);if(!PersonalLocationLease.uuid(id))throw new IllegalArgumentException("Invalid event");
                db.update("point",cv,"share=? AND event=?",new String[]{share,id});}
            db.setTransactionSuccessful();
        }finally{db.endTransaction();}
    }
    synchronized void endShare(String share){
        ContentValues cv=new ContentValues();cv.put("pending",0);
        getWritableDatabase().update("point",cv,"share=?",new String[]{share});
    }
    synchronized JSONArray ownerRounds(String hash,long from,long through,long now,int offset){
        if(offset<0||offset>MAX_ROWS)throw new IllegalArgumentException("Archive page");
        JSONArray rows=new JSONArray();
        SQLiteDatabase db=getWritableDatabase();prune(db,now);
        long lower=Math.max(from,now-RETENTION_MS);
        try(Cursor c=db.rawQuery("SELECT share,min(captured),max(captured),count(*) FROM point WHERE scope_hash=? AND captured>=? AND captured<=? GROUP BY share ORDER BY max(captured) DESC,share LIMIT 100 OFFSET ?",
                new String[]{hash,Long.toString(lower),Long.toString(Math.min(now,through)),Integer.toString(offset)})){
            while(c.moveToNext())try{rows.put(new JSONObject().put("share",c.getString(0)).put("first",c.getLong(1)).put("last",c.getLong(2)).put("points",c.getInt(3)));}
            catch(org.json.JSONException invalid){throw new IllegalStateException("Archive round parse failed");}
        }
        return rows;
    }
    synchronized JSONArray ownerPoints(String hash,String share,long from,long through,long now)throws Exception{
        JSONArray rows=new JSONArray();SQLiteDatabase db=getWritableDatabase();prune(db,now);
        try(Cursor c=db.rawQuery("SELECT event,captured,sealed FROM point WHERE scope_hash=? AND share=? AND captured>=? AND captured<=? ORDER BY captured,event LIMIT 2501",
                new String[]{hash,share,Long.toString(Math.max(from,now-RETENTION_MS)),Long.toString(Math.min(now,through))})){
            while(c.moveToNext()){
                String event=c.getString(0);long captured=c.getLong(1);
                JSONObject row=new JSONObject(new String(EdgeArchiveCipher.open(key(false),binding(hash,share,event,captured),c.getBlob(2)),StandardCharsets.UTF_8));
                if(!event.equals(row.optString("eventId"))||!share.equals(row.optString("shareId")))throw new IllegalStateException("Archive binding mismatch");
                rows.put(new JSONObject().put("occurredAt",row.getString("occurredAt")).put("latitude",row.getDouble("latitude")).put("longitude",row.getDouble("longitude")).put("accuracyMeters",row.getDouble("accuracyMeters")));
            }
        }
        return rows;
    }
    static boolean exists(Context c){return c.getDatabasePath(NAME).exists();}
    synchronized void maintain(long now){prune(getWritableDatabase(),now);}
    static void maintainExisting(Context c){if(!c.getDatabasePath(NAME).exists())return;try(EdgeGpsArchive a=new EdgeGpsArchive(c)){a.maintain(System.currentTimeMillis());}catch(Exception ignored){/* Never create a new archive during maintenance or log raw data. */}}
}
