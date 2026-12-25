package app.smartcarconnect.releasebridge;
public final class DeliveryHealthTest {
 public static void main(String[] args){
  DeliveryHealth h=new DeliveryHealth(500L);
  if(h.warnOnce(300499L)||!h.warnOnce(300500L)||h.warnOnce(610500L))throw new AssertionError("first no-delivery incident");
  h.acknowledge(640000L);
  if(h.warnOnce(939999L)||!h.warnOnce(940000L)||h.warnOnce(1240000L))throw new AssertionError("recovery and second incident");
  h.pauseForStationary(1_250_000L);
  if(h.warnOnce(1_549_999L)||!h.warnOnce(1_550_000L))throw new AssertionError("pause is not a missed delivery");
  DeliveryHealth early=new DeliveryHealth(0);
  if(early.warning(149999,true,90000,-1)!=DeliveryHealth.Warning.NONE||
     early.warning(150000,true,90000,-1)!=DeliveryHealth.Warning.NO_FRESH_FIX||
     early.warning(260000,true,180000,-1)!=DeliveryHealth.Warning.NONE)throw new AssertionError("one warning after actual recovery and grace");
  early.acknowledge(260000);
  if(early.warning(310000,true,180000,-1)!=DeliveryHealth.Warning.NONE)throw new AssertionError("old recovery cannot alert again");
  DeliveryHealth stationary=new DeliveryHealth(0);
  if(stationary.warning(180000,true,90000,179000)!=DeliveryHealth.Warning.NONE||
     stationary.warning(299999,true,90000,299000)!=DeliveryHealth.Warning.NONE||
     stationary.warning(300000,true,90000,299000)!=DeliveryHealth.Warning.NO_UPLOAD_RECEIPT)throw new AssertionError("healthy GNSS stationary cadence versus missing receipt");
  stationary.acknowledge(300001);
  if(stationary.warning(300002,true,90000,299000)!=DeliveryHealth.Warning.NONE)throw new AssertionError("receipt resets outage");
  DeliveryHealth unknown=new DeliveryHealth(0);
  if(unknown.warning(150000,false,90000,-1)!=DeliveryHealth.Warning.NONE||
     unknown.warning(300000,false,90000,-1)!=DeliveryHealth.Warning.UNKNOWN)throw new AssertionError("unobserved cause is unknown");
  System.out.println("SCC_DELIVERY_HEALTH_JVM_PASS");
 }
}
