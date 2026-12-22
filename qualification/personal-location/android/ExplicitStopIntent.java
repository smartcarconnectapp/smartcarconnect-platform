package app.smartcarconnect.releasebridge;
/** A stop request belongs to one exact server share; no scope-only replay. */
final class ExplicitStopIntent {
    static boolean matches(String requested,String journal){
        return PersonalLocationLease.uuid(requested)&&requested.equals(journal);
    }
    static boolean mayResume(String requested,String journal){return !matches(requested,journal);}
}
