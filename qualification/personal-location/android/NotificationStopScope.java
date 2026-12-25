package app.smartcarconnect.releasebridge;
/** A notification must stop its exact live or persisted share, never another share. */
final class NotificationStopScope {
    static boolean matches(String requested,String activeId,String journalId){
        if(!PersonalLocationLease.uuid(requested))return false;
        return requested.equals(activeId!=null?activeId:journalId);
    }
}