package app.smartcarconnect.b00qualification;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;

public final class SingleFixGateTest {
 static class Clock implements EphemeralFixQueue.Clock {long w=1760000000000L,m=1000;public long utcMillis(){return w;} public long elapsedMillis(){return m;}}
 static int n;
 static void ok(boolean x,String s){if(!x)throw new AssertionError(s);System.out.println("PASS "+s);n++;}
 static EphemeralFixQueue q(Clock c){return new EphemeralFixQueue(UUID.randomUUID(),c,240000,true);}
 static boolean put(SingleFixGate g,Clock c){return g.offer(true,true,false,true,c.m,c.m,c.w,12.3456789,45.1234567,3.145);}
 public static void main(String[] args)throws Exception{
  Clock c=new Clock();EphemeralFixQueue q=q(c);
  try{new SingleFixGate(q,c.m,false,true);throw new AssertionError();}catch(IllegalArgumentException expected){ok(true,"consent denial");}
  try{new SingleFixGate(q,c.m,true,false);throw new AssertionError();}catch(IllegalArgumentException expected){ok(true,"permission denial");}
  SingleFixGate g=new SingleFixGate(q,c.m,true,true);
  ok(!g.offer(true,true,true,true,c.m,c.m,c.w,0,0,1),"mock denial");
  ok(!g.offer(true,true,false,false,c.m,c.m,c.w,0,0,1),"missing accuracy denial");
  ok(!g.offer(true,true,false,true,c.m,c.m-1,c.w,0,0,1),"pre-request fix denial");
  ok(!g.offer(true,true,false,true,c.m,c.m+1,c.w,0,0,1),"future fix denial");
  ok(put(g,c)&&q.size()==1,"accepted V1-shaped fix produces one event");
  ok(!put(g,c)&&q.size()==1,"single fix cap");
  EphemeralFixQueue.Event e=g.next(true,true);ok(e!=null&&g.next(true,true)==e,"immutable retry");
  ok(g.next(false,true)==null&&q.size()==0,"permission revoked before retry");
  q=q(c);g=new SingleFixGate(q,c.m,true,true);put(g,c);ok(g.next(true,false)==null&&q.size()==0,"GPS disabled before retry");
  q=q(c);g=new SingleFixGate(q,c.m,true,true);g.stop();ok(!put(g,c)&&g.next(true,true)==null,"Stop before callback");
  q=q(c);g=new SingleFixGate(q,c.m,true,true);put(g,c);g.stop();ok(g.next(true,true)==null&&q.size()==0,"Stop after offer");
  q=q(c);final SingleFixGate racing=new SingleFixGate(q,c.m,true,true);final CountDownLatch first=new CountDownLatch(1),done=new CountDownLatch(1);
  Thread t=new Thread(()->{try{put(racing,c);first.countDown();done.await();}catch(InterruptedException x){Thread.currentThread().interrupt();}});t.start();first.await();racing.stop();done.countDown();t.join();ok(racing.next(true,true)==null&&q.size()==0,"cross-thread stop closes pending send");
  q=q(c);g=new SingleFixGate(q,c.m,true,true);c.m+=60001;c.w+=60001;ok(!put(g,c),"first-slot timeout");
  System.out.println("TOTAL "+n+" PASS");
 }
}
