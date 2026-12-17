package app.smartcarconnect.b00qualification;
/** Literal RFC1918 IPv4 only. No DNS, URL fragments, alternate ports or public addresses. */
public final class PrivateEndpoint {
 public static final int PORT=55434;
 public static String validate(String host){
  if(host==null||!host.matches("(0|[1-9][0-9]{0,2})(\\.(0|[1-9][0-9]{0,2})){3}"))throw new IllegalArgumentException("PRIVATE_IPV4_REQUIRED");
  String[] p=host.split("\\.");int[] a=new int[4];
  for(int i=0;i<4;i++){a[i]=Integer.parseInt(p[i]);if(a[i]>255)throw new IllegalArgumentException("INVALID_IPV4");}
  if(!(a[0]==10||a[0]==172&&a[1]>=16&&a[1]<=31||a[0]==192&&a[1]==168)||a[3]==0||a[3]==255)throw new IllegalArgumentException("PRIVATE_HOST_REQUIRED");
  return host;
 }
}
