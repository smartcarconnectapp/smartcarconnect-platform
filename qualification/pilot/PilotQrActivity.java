package app.smartcarconnect.b00syntheticpair;
import android.app.Activity;
import android.os.Bundle;
import android.content.Intent;
import android.hardware.Camera;
import android.view.*;
import android.widget.*;
import com.google.zxing.*;
import com.google.zxing.common.HybridBinarizer;
import java.util.Collections;
import java.util.EnumMap;
/** Owner-controlled foreground camera; preview frames never stored or sent. */
public final class PilotQrActivity extends Activity implements SurfaceHolder.Callback{
 private Camera camera;private boolean done;private SurfaceView preview;private final MultiFormatReader reader=new MultiFormatReader();
 @Override public void onCreate(Bundle b){
  super.onCreate(b);getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
  LinearLayout l=new LinearLayout(this);l.setOrientation(1);TextView t=new TextView(this);t.setText("สแกน QR รอบทดลองจาก Windows เท่านั้น");l.addView(t);
  preview=new SurfaceView(this);l.addView(preview,new LinearLayout.LayoutParams(-1,0,1));Button back=new Button(this);back.setText("ยกเลิก");back.setOnClickListener(v->finish());l.addView(back);setContentView(l);
  EnumMap<DecodeHintType,Object> hints=new EnumMap<>(DecodeHintType.class);hints.put(DecodeHintType.POSSIBLE_FORMATS,Collections.singletonList(BarcodeFormat.QR_CODE));hints.put(DecodeHintType.TRY_HARDER,Boolean.TRUE);reader.setHints(hints);
  preview.getHolder().addCallback(this);
 }
 @Override public void surfaceCreated(SurfaceHolder holder){
  if(done)return;
  try{camera=Camera.open();camera.setDisplayOrientation(90);Camera.Parameters p=camera.getParameters();if(p.getSupportedFocusModes().contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE))p.setFocusMode(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE);
   camera.setParameters(p);camera.setPreviewDisplay(holder);camera.startPreview();next();
  }catch(Exception e){close();Toast.makeText(this,"เปิดกล้องไม่สำเร็จ",Toast.LENGTH_LONG).show();finish();}
 }
 private void next(){if(!done&&camera!=null)camera.setOneShotPreviewCallback((data,c)->{
  if(done||camera==null)return;
  try{Camera.Size s=c.getParameters().getPreviewSize();PlanarYUVLuminanceSource y=new PlanarYUVLuminanceSource(data,s.width,s.height,0,0,s.width,s.height,false);
   Result r=reader.decodeWithState(new BinaryBitmap(new HybridBinarizer(y)));String raw=r.getText();
   if(PilotPair.parse(raw)!=null){done=true;close();Intent out=new Intent();out.putExtra("pair",raw);setResult(RESULT_OK,out);finish();return;}
  }catch(ReaderException ignored){}catch(RuntimeException ignored){}finally{reader.reset();}
  if(!done)preview.postDelayed(this::next,125);
 });}
 private void close(){Camera c=camera;camera=null;if(c!=null){try{c.setPreviewCallback(null);c.stopPreview();}catch(RuntimeException ignored){}finally{c.release();}}}
 @Override public void surfaceChanged(SurfaceHolder h,int f,int w,int he){}
 @Override public void surfaceDestroyed(SurfaceHolder h){close();}
 @Override protected void onPause(){done=true;close();super.onPause();if(!isFinishing())finish();}
}
