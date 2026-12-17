package app.smartcarconnect.b00qualification;
public final class PrivateEndpointTest {
 public static void main(String[] args){
  int n=0;for(String h:new String[]{"10.0.0.1","172.16.1.1","172.31.1.254","192.168.1.2"}){if(!PrivateEndpoint.validate(h).equals(h))throw new AssertionError();n++;}
  for(String h:new String[]{"127.0.0.1","0.0.0.0","8.8.8.8","169.254.1.1","100.64.1.1","172.15.1.1","172.32.1.1","192.169.1.1","192.168.1.255","192.168.1.0","192.168.1.256","192.168.01.2","192.168.1.2:55434","https://192.168.1.2","example.com","::1","192.168.1.2/path",null}){try{PrivateEndpoint.validate(h);throw new AssertionError("accepted invalid host");}catch(IllegalArgumentException expected){n++;}}
  System.out.println("TOTAL PRIVATE ENDPOINT "+n+" PASS");
 }
}
