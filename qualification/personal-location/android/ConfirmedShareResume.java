package app.smartcarconnect.releasebridge;
/** A system restart may resume only the same confirmed consent on the same boot. */
final class ConfirmedShareResume {
    static boolean usable(String journalId,String savedId,int currentBoot,int savedBoot,long now,long deadline){
        return journalId!=null&&!journalId.isEmpty()&&journalId.equals(savedId)&&currentBoot>=0&&currentBoot==savedBoot
            &&now>=0&&deadline>now&&deadline-now<=ShareConnectivityPolicy.MAX_SHARE_MS;
    }
}