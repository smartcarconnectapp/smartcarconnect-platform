package app.smartcarconnect.releasebridge;
final class EdgeSpeedBufferTest {
 static void check(boolean x){if(!x)throw new AssertionError();}
 public static void main(String[] args){
  EdgeSpeedBuffer b=new EdgeSpeedBuffer();
  b.remember("a",true,true,36,0.5f,5);check(b.get("a")==null);
  b.enable(true);b.remember("a",true,true,36,0.5f,5);check(b.get("a").speed==36);
  b.remember("bad",true,true,36,4,5);check(b.get("bad")==null);
  b.remember("missing",false,true,0,0.5f,5);check(b.get("missing")==null);
  b.remember("poor",true,true,36,0.5f,40);check(b.get("poor")==null);
  b.remove("a");check(b.get("a")==null);
  for(int i=0;i<65;i++)b.remember("id"+i,true,true,35,0.5f,5);
  check(b.get("id0")==null&&b.get("id64")!=null);
  b.enable(false);b.enable(true);check(b.get("id64")==null);
  System.out.println("EDGE_SPEED_BUFFER_PASS");
 }
}
