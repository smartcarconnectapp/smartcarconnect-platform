package app.smartcarconnect.releasebridge;
import android.app.Activity;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;

/** Native same-device owner history. No raw data is returned to the web, transmitted or exported. */
final class EdgeLocalHistoryView implements AutoCloseable {
 private final Activity activity;
 private final Handler ui=new Handler(Looper.getMainLooper());
 private volatile boolean closed;
 private volatile ProtectedTransport wire;
 private long deadline,from,through;
 private String scopeHash,devicePrefix;
 private LinearLayout panel;
 private JSONArray rounds;private int offset;
 private final DateTimeFormatter fmt=DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm").withZone(ZoneId.of("Asia/Bangkok"));
 EdgeLocalHistoryView(Activity a,String request){
  activity=a;showMessage("กำลังตรวจสิทธิ์ประวัติบนโทรศัพท์");
  new Thread(()->{
   ProtectedTransport t=new ProtectedTransport();wire=t;
   try{
    String credential=new ProtectedDeviceVault(a).readDurable();
    String prefix=DurableDeviceRenewal.prefix(credential);
    if(prefix==null)throw new SecurityException("No device");
    long began=SystemClock.elapsedRealtime();
    ProtectedTransport.Reply r=t.claimEdgeArchive(request,credential);
    if(!r.ok())throw new SecurityException("No history authority");
    JSONObject body=r.data,s=body.getJSONObject("scope");
    String kind=s.getString("kind");
    int seconds=body.getInt("viewSeconds");
    if(!("PERSONAL".equals(kind)||"COMPANY".equals(kind))||seconds<1||seconds>120)throw new SecurityException("Invalid history scope");
    long lo=Instant.parse(body.getString("from")).toEpochMilli(),hi=Instant.parse(body.getString("through")).toEpochMilli();
    if(lo>hi||hi-lo>EdgeGpsArchive.RETENTION_MS)throw new SecurityException("Invalid history time");
    String hash=EdgeArchiveScope.hash(prefix,kind,s.getString("vehicleId"),s.getString("periodId"),s.getString("scopeId"));
    long until=began+seconds*1000L;
    JSONArray list=new JSONArray();
    if(EdgeGpsArchive.exists(a)){try(EdgeGpsArchive archive=new EdgeGpsArchive(a)){list=archive.ownerRounds(hash,lo,hi,System.currentTimeMillis(),0);}}
    final JSONArray result=list;
    ui.post(()->{
     if(closed||activity.isFinishing()||activity.isDestroyed()||SystemClock.elapsedRealtime()>=until)return;
     deadline=until;from=lo;through=hi;scopeHash=hash;devicePrefix=prefix;rounds=result;
     ui.postDelayed(()->{close();activity.finish();},Math.max(1,deadline-SystemClock.elapsedRealtime()));
     showRounds();
    });
   }catch(Exception denied){ui.post(()->{if(!closed&&!activity.isFinishing())showMessage("เปิดประวัติไม่ได้ กรุณาเข้าสู่บัญชีเจ้าของรถบนโทรศัพท์เครื่องที่บันทึก แล้วลองใหม่");});}
   finally{t.close();wire=null;}
  },"scc-owner-archive-claim").start();
 }
 private boolean allowed(){return !closed&&!activity.isFinishing()&&!activity.isDestroyed()&&SystemClock.elapsedRealtime()<deadline;}
 private void screen(){
  panel=new LinearLayout(activity);panel.setOrientation(LinearLayout.VERTICAL);
  int px=(int)(16*activity.getResources().getDisplayMetrics().density);panel.setPadding(px,px,px,px);
  ScrollView scroll=new ScrollView(activity);scroll.addView(panel);activity.setContentView(scroll);
  TextView title=new TextView(activity);title.setTextSize(20);title.setText("ประวัติบนโทรศัพท์");panel.addView(title);
 }
 private void line(String s){TextView text=new TextView(activity);text.setText(s);text.setTextSize(15);panel.addView(text);}
 private void button(String text,Runnable action){Button b=new Button(activity);b.setText(text);b.setOnClickListener(v->action.run());panel.addView(b);}
 private void showMessage(String text){screen();line(text);button("กลับ",activity::finish);}
 private void showRounds(){
  if(!allowed())return;screen();
  line("เก็บในเครื่องไม่เกิน 30 วัน เฉพาะรอบที่บันทึกด้วยโทรศัพท์นี้");
  if(rounds.length()==0)line("ยังไม่มีประวัติในเครื่องสำหรับรถที่เลือก");
  for(int i=0;i<rounds.length();i++){
   JSONObject r=rounds.optJSONObject(i);if(r==null)continue;
   final String share=r.optString("share");
   if(!PersonalLocationLease.uuid(share))continue;
   String tag=fmt.format(Instant.ofEpochMilli(r.optLong("first")))+" • "+r.optInt("points")+" จุด";
   button(tag,()->loadRound(share));
  }
  if(rounds.length()>=100)button("รอบก่อนหน้า",()->loadRounds(offset+100));
  if(offset>0)button("รอบล่าสุด",()->loadRounds(0));
  if(!PersonalLocationService.isSharing())button("เปลี่ยนการเก็บบนเครื่อง",()->{
   if(!allowed()||PersonalLocationService.isSharing())return;
   new android.app.AlertDialog.Builder(activity).setTitle("เก็บพิกัดรอบต่อไปบนเครื่องไหม")
     .setMessage("เปลี่ยนเฉพาะการแชร์ครั้งต่อไป ไม่ลบประวัติที่มีอยู่")
     .setPositiveButton("เก็บ 30 วัน",(d,w)->{if(allowed())EdgeArchiveConsent.save(activity,devicePrefix,true);})
     .setNegativeButton("แชร์แบบเดิม",(d,w)->{if(allowed())EdgeArchiveConsent.save(activity,devicePrefix,false);}).show();
  });
  button("กลับ",activity::finish);
 }
 private void loadRounds(int next){
  if(!allowed())return;screen();line("กำลังอ่านประวัติในเครื่อง");
  new Thread(()->{
   JSONArray list=null;try(EdgeGpsArchive archive=new EdgeGpsArchive(activity)){list=archive.ownerRounds(scopeHash,from,through,System.currentTimeMillis(),next);}
   catch(Exception unavailable){}
   final JSONArray result=list;
   ui.post(()->{if(!allowed())return;if(result==null){line("ไม่สามารถอ่านรอบเพิ่มเติม");button("กลับ",this::showRounds);return;}offset=next;rounds=result;showRounds();});
  },"scc-owner-archive-rounds").start();
 }
 private void loadRound(String share){
  if(!allowed())return;screen();line("กำลังอ่านข้อมูลในเครื่อง");
  new Thread(()->{
   JSONArray points=null;
   try(EdgeGpsArchive archive=new EdgeGpsArchive(activity)){points=archive.ownerPoints(scopeHash,share,from,through,System.currentTimeMillis());}
   catch(Exception unavailable){}
   final JSONArray result=points;
   ui.post(()->{
    if(!allowed())return;screen();
    if(result==null){line("ไม่สามารถอ่านข้อมูลที่เข้ารหัสได้");button("กลับ",this::showRounds);return;}
    int good=0;for(int i=0;i<result.length()&&i<2500;i++){JSONObject p=result.optJSONObject(i);if(p!=null&&p.optDouble("accuracyMeters",999)>0&&p.optDouble("accuracyMeters",999)<=30)good++;}
    line(Math.min(2500,result.length())+" จุด • จุดแม่นยำไม่เกิน 30 ม. "+good+" จุด");
    java.util.ArrayList<EdgeTripSummary.Fix> samples=new java.util.ArrayList<>();
    for(int i=0;i<Math.min(result.length(),2500);i++){
        JSONObject p=result.optJSONObject(i);if(p==null)continue;
        try{samples.add(new EdgeTripSummary.Fix(Instant.parse(p.getString("occurredAt")).toEpochMilli(),p.getDouble("latitude"),p.getDouble("longitude"),p.getDouble("accuracyMeters")));}
        catch(Exception invalid){samples.add(null);}
    }
    EdgeTripSummary.Result summary=EdgeTripSummary.analyze(samples);
    line("เวลาระหว่างพิกัดแรก–สุดท้าย: "+summary.coveredMs/60000+" นาที");
    line("ระยะจากพิกัดที่ตรวจสอบได้: "+(summary.usableLegs==0?"ข้อมูลไม่พอ":String.format(java.util.Locale.US,"%.2f กม. (ประมาณ)",summary.measuredMeters/1000)));
    line("ประเมินช่วงเคลื่อนที่ "+summary.movingMs/60000+" นาที | อยู่บริเวณเดิม "+summary.nearMs/60000+" นาที | ไม่ทราบ "+summary.unknownMs/60000+" นาที");
    line("ประมวลผลบนโทรศัพท์ ไม่ใช่เลขไมล์รถหรือการยืนยันสถานะจากเครื่องยนต์");
    if(result.length()>2500)line("แสดงบางส่วนของรอบนี้");
    line("แนวเส้นจากพิกัดจริงในเครื่อง ไม่ใช่แผนที่ถนน และไม่ลากผ่านจุดที่คลาดเคลื่อน");
    if(good>0){Trace view=new Trace(activity,result);panel.addView(view,new LinearLayout.LayoutParams(-1,(int)(300*activity.getResources().getDisplayMetrics().density)));}
    else line("ไม่พบจุดแม่นยำเพียงพอสำหรับวาดแนวเส้น");
    button("เลือกรอบอื่น",this::showRounds);button("กลับ",activity::finish);
   });
  },"scc-owner-archive-read").start();
 }
 @Override public void close(){
  closed=true;ui.removeCallbacksAndMessages(null);
  ProtectedTransport t=wire;if(t!=null)t.close();rounds=null;scopeHash=null;devicePrefix=null;
 }
 private static final class Trace extends View {
  private final JSONArray points;private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
  Trace(Activity a,JSONArray p){super(a);points=p;}
  private static boolean good(JSONObject p){return p!=null&&Double.isFinite(p.optDouble("latitude"))&&Double.isFinite(p.optDouble("longitude"))&&p.optDouble("accuracyMeters",999)>0&&p.optDouble("accuracyMeters",999)<=30;}
  @Override protected void onDraw(Canvas c){
   super.onDraw(c);c.drawColor(Color.rgb(239,249,246));
   double minX=180,maxX=-180,minY=90,maxY=-90;
   for(int i=0;i<Math.min(points.length(),2500);i++){JSONObject p=points.optJSONObject(i);if(!good(p))continue;double x=p.optDouble("longitude"),y=p.optDouble("latitude");minX=Math.min(minX,x);maxX=Math.max(maxX,x);minY=Math.min(minY,y);maxY=Math.max(maxY,y);}
   if(maxX<minX||maxY<minY)return;
   double aspect=Math.max(0.01,Math.cos(Math.toRadians((minY+maxY)/2)));
   double sx=Math.max(0.00002,(maxX-minX)*aspect),sy=Math.max(0.00002,maxY-minY);
   float pad=18f,scale=(float)Math.min((getWidth()-2*pad)/sx,(getHeight()-2*pad)/sy);
   if(scale<=0)return;
   float ox=(getWidth()-(float)sx*scale)/2,oy=(getHeight()-(float)sy*scale)/2;
   float px=0,py=0;long last=-1;boolean prior=false;
   paint.setColor(Color.rgb(0,127,103));paint.setStrokeWidth(3f);
   for(int i=0;i<Math.min(points.length(),2500);i++){
    JSONObject p=points.optJSONObject(i);if(!good(p)){prior=false;continue;}
    long time;try{time=Instant.parse(p.getString("occurredAt")).toEpochMilli();}catch(Exception bad){prior=false;continue;}
    float x=ox+(float)((p.optDouble("longitude")-minX)*aspect)*scale,y=oy+(float)(maxY-p.optDouble("latitude"))*scale;
    if(prior&&time>last&&time-last<=180000L)c.drawLine(px,py,x,y,paint);
    c.drawCircle(x,y,2.5f,paint);px=x;py=y;last=time;prior=true;
   }
  }
 }
}
