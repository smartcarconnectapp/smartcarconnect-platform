package app.smartcarconnect.releasebridge;
public final class DeliveryHealthTest {
 public static void main(String[] args){
  DeliveryHealth h=new DeliveryHealth(500L);
  if(h.warnOnce(300499L)||!h.warnOnce(300500L)||h.warnOnce(610500L))throw new AssertionError("first no-delivery incident");
  h.acknowledge(640000L);
  if(h.warnOnce(939999L)||!h.warnOnce(940000L)||h.warnOnce(1240000L))throw new AssertionError("recovery and second incident");
  h.pauseForStationary(1_250_000L);
  if(h.warnOnce(1_549_999L)||!h.warnOnce(1_550_000L))throw new AssertionError("pause is not a missed delivery");
  System.out.println("SCC_DELIVERY_HEALTH_JVM_PASS");
 }
}
