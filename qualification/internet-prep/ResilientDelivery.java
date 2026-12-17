package app.smartcarconnect.b00qualification;
import java.io.IOException;
import java.util.UUID;
import java.util.function.BooleanSupplier;
import javax.net.ssl.SSLException;

/** Reusable bounded delivery policy; caller supplies network-bound trusted HTTPS and consent checks. */
public final class ResilientDelivery {
 public interface Time { long elapsed(); void sleep(long ms)throws InterruptedException; }
 public interface Exchange { Receipt send(String immutableBody,long remainingMs)throws IOException; }
 public static final class Receipt {
  public final int http; public final UUID eventId; public final String status;
  public Receipt(int http,UUID eventId,String status){this.http=http;this.eventId=eventId;this.status=status;}
 }
 public enum Result { DELIVERED, PENDING, EXPIRED_OR_STOPPED, DENIED, INVALID_RECEIPT }
 public static Result deliver(EphemeralFixQueue queue,Time time,BooleanSupplier allowed,Exchange exchange)throws InterruptedException{
  EphemeralFixQueue.Event e=queue.next();if(e==null)return Result.EXPIRED_OR_STOPPED;
  long start=time.elapsed();
  for(int attempt=0;attempt<4;attempt++){
   if(!allowed.getAsBoolean()){queue.stop();return Result.EXPIRED_OR_STOPPED;}
   if(queue.next()!=e)return Result.EXPIRED_OR_STOPPED;
   long elapsed=time.elapsed()-start;
   if(elapsed<0){queue.stop();return Result.EXPIRED_OR_STOPPED;}
   if(elapsed>=45000)return Result.PENDING;
   try{
    Receipt r=exchange.send(e.body,45000-elapsed);
    if(!allowed.getAsBoolean()){queue.stop();return Result.EXPIRED_OR_STOPPED;}
    if(queue.next()!=e)return Result.EXPIRED_OR_STOPPED;
    if(r==null){queue.stop();return Result.INVALID_RECEIPT;}
    if(r.http==200){
     if(!e.id.equals(r.eventId)||!("accepted".equals(r.status)||"duplicate".equals(r.status))){queue.stop();return Result.INVALID_RECEIPT;}
     return queue.acknowledge(e.id,r.status)?Result.DELIVERED:Result.EXPIRED_OR_STOPPED;
    }
    if(r.http!=408&&r.http!=429&&r.http!=502&&r.http!=503&&r.http!=504){queue.stop();return Result.DENIED;}
   }catch(SSLException e1){queue.stop();return Result.DENIED;}
   catch(IOException transientFailure){/* lost response: preserve immutable event for retry */}
   if(attempt==3)return Result.PENDING;
   long delay=1000L<<attempt;
   if(time.elapsed()-start+delay>=45000)return Result.PENDING;
   time.sleep(delay);
  }
  return Result.PENDING;
 }
}
