package app.smartcarconnect.b00qualification;
public final class PeriodicPairWindowTest {
 static int n;
 static void ok(boolean b){if(!b)throw new AssertionError();n++;}
 static void deny(long i,long e,long d,long w,long r){try{PeriodicPairWindow.remaining(i,e,d,w,r);throw new AssertionError();}catch(IllegalArgumentException expected){n++;}}
 public static void main(String[] args){
  long i=1760000000000L,e=i+720000;
  ok(PeriodicPairWindow.remaining(i,e,720000,i-1200,90)==718910);
  ok(PeriodicPairWindow.remaining(i,e,720000,i+3000,90)==718910);
  ok(PeriodicPairWindow.remaining(i,e,720000,i,0)==719000);
  deny(i,e,240000,i,90);deny(i,e+1,720000,i,90);deny(i,e,720000,i-6000,90);deny(i,e,720000,i+6000,90);deny(i,e,720000,i,10001);
  System.out.println("TOTAL PAIR WINDOW "+n+" PASS");
 }
}
