package app.smartcarconnect.b00qualification;
import java.io.IOException;
import java.util.UUID;
import javax.net.ssl.SSLException;
public final class ResilientDeliveryTest {
 static final class Clock implements EphemeralFixQueue.Clock,ResilientDelivery.Time{
  long t=100000;public long utcMillis(){return 1797000000000L+t;}
  public long elapsedMillis(){return t;}public long elapsed(){return t;}public void sleep(long ms){t+=ms;}
 }
 static EphemeralFixQueue q(Clock c){EphemeralFixQueue q=new EphemeralFixQueue(UUID.randomUUID(),c,720000,true);if(!q.offer(true,false,c.utcMillis(),c.elapsed(),12.345679,45.123457,3.15))throw new AssertionError();return q;}
 static void eq(Object a,Object b){if(!a.equals(b))throw new AssertionError(a+" != "+b);}
 public static void main(String[] args)throws Exception{
  Clock c=new Clock();EphemeralFixQueue q=q(c);final EphemeralFixQueue.Event e=q.next();int[] calls={0};
  eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->{eq(body,e.body);calls[0]++;if(calls[0]==1)return new ResilientDelivery.Receipt(503,null,null);if(calls[0]==2)throw new IOException();return new ResilientDelivery.Receipt(200,e.id,"duplicate");}),ResilientDelivery.Result.DELIVERED);
  eq(calls[0],3);eq(q.size(),0);
  q=q(c);eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->new ResilientDelivery.Receipt(401,null,null)),ResilientDelivery.Result.DENIED);eq(q.size(),0);
  q=q(c);eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->{throw new SSLException("tls");}),ResilientDelivery.Result.DENIED);eq(q.size(),0);
  q=q(c);eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->new ResilientDelivery.Receipt(200,UUID.randomUUID(),"accepted")),ResilientDelivery.Result.INVALID_RECEIPT);eq(q.size(),0);
  q=q(c);eq(ResilientDelivery.deliver(q,c,()->false,(body,budget)->{throw new AssertionError();}),ResilientDelivery.Result.EXPIRED_OR_STOPPED);eq(q.size(),0);
  q=q(c);eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->new ResilientDelivery.Receipt(503,null,null)),ResilientDelivery.Result.PENDING);eq(q.size(),1);
  c.sleep(61000);eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->{throw new AssertionError();}),ResilientDelivery.Result.EXPIRED_OR_STOPPED);eq(q.size(),0);
  q=q(c);final EphemeralFixQueue stopped=q;eq(ResilientDelivery.deliver(q,c,()->true,(body,budget)->{stopped.stop();throw new IOException();}),ResilientDelivery.Result.EXPIRED_OR_STOPPED);eq(q.size(),0);
  System.out.println("B00 RESILIENT DELIVERY POLICY 8 SCENARIOS PASS");
 }
}
