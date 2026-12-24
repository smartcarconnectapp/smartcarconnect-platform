package app.smartcarconnect.releasebridge;
final class EdgeArchiveScopeTest {
 static void check(boolean b){if(!b)throw new AssertionError("archive scope");}
 public static void main(String[]args)throws Exception{
  String id="00000000-0000-4000-8000-000000000001",other="00000000-0000-4000-8000-000000000002";
  String p="sccad1."+id+".",q="sccad1."+other+".";
  check(!EdgeArchiveScope.hash(p,"PERSONAL",id,id,id).equals(EdgeArchiveScope.hash(q,"PERSONAL",id,id,id)));
  check(!EdgeArchiveScope.hash(p,"PERSONAL",id,id,id).equals(EdgeArchiveScope.hash(p,"PERSONAL_GUEST",id,id,id)));
  check(!EdgeArchiveScope.hash(p,"PERSONAL",id,id,id).equals(EdgeArchiveScope.hash(p,"PERSONAL",id,other,id)));
  String url="https://smartcarconnect.vercel.app/gps/phone.html?historyRequest="+id;
  check(id.equals(EdgeArchiveScope.request(url)));check(EdgeArchiveScope.request(url+"&extra=1")==null);
  check(EdgeArchiveScope.request(url.replace("https:","http:"))==null);
  check(EdgeArchiveScope.request(url.replace("smartcarconnect.vercel.app","other.com"))==null);
  System.out.println("EDGE_ARCHIVE_SCOPE_PASS 7");
 }
}
