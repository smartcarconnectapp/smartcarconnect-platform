package app.smartcarconnect.b00syntheticpair;

import java.util.UUID;

/** Only durable control metadata. Nothing here can store GPS, jobs, or secrets. */
final class ProtectedControlState {
    final UUID session;
    final long rev;
    final String action;
    ProtectedControlState(UUID session,long rev,String action){
        if(rev<0||rev>=1_000_000_000_000_000L||!action.matches("idle|start|stop|withdraw|withdrawn")
           ||(!"idle".equals(action)&&session==null))throw new IllegalArgumentException("Bad control state");
        this.session=session;this.rev=rev;this.action=action;
    }
    static ProtectedControlState idle(){return new ProtectedControlState(null,0,"idle");}
    static ProtectedControlState decode(String x){
        if(x==null)return idle();
        String[] a=x.split(":",-1);
        if(a.length!=3)throw new IllegalArgumentException("Bad control state");
        return new ProtectedControlState(a[2].isEmpty()?null:UUID.fromString(a[2]),Long.parseLong(a[1]),a[0]);
    }
    String encode(){return action+":"+rev+":"+(session==null?"":session.toString());}
    boolean pending(){return "stop".equals(action)||"withdraw".equals(action);}
    boolean withdrawn(){return "withdraw".equals(action)||"withdrawn".equals(action);}
    ProtectedControlState start(UUID id,long serverRev){
        if(withdrawn())throw new IllegalStateException("Consent withdrawn");
        if(serverRev<0)throw new IllegalArgumentException("Bad server fence");
        return new ProtectedControlState(id,Math.addExact(Math.max(rev,serverRev),1),"start");
    }
    ProtectedControlState stop(){
        return "start".equals(action)?new ProtectedControlState(session,Math.addExact(rev,1),"stop"):this;
    }
    ProtectedControlState withdraw(long serverRev){
        if(withdrawn())return this;
        return new ProtectedControlState(session==null?UUID.randomUUID():session,Math.addExact(Math.max(rev,serverRev),1),"withdraw");
    }
    ProtectedControlState confirm(long confirmedRevision){
        if(!pending()||confirmedRevision!=rev)return this;
        return "withdraw".equals(action)?new ProtectedControlState(session,rev,"withdrawn"):new ProtectedControlState(null,rev,"idle");
    }
}
