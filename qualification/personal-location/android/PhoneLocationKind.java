package app.smartcarconnect.releasebridge;

/** Server route selector, never sent in the request body. Missing legacy Stop marker is PERSONAL. */
enum PhoneLocationKind {
    PERSONAL("/api/vehicles/personal-phone-location"),
    COMPANY("/api/vehicles/company-phone-location"),
    PERSONAL_GUEST("/api/vehicles/personal-guest-phone-location");

    static final String JOURNAL_FIELD="scopeKind";
    final String endpoint;
    PhoneLocationKind(String endpoint){this.endpoint=endpoint;}

    static PhoneLocationKind fromJournal(boolean fieldPresent,Object marker){
        if(!fieldPresent)return PERSONAL;
        if("COMPANY".equals(marker))return COMPANY;
        if("PERSONAL".equals(marker))return PERSONAL;
        if("PERSONAL_GUEST".equals(marker))return PERSONAL_GUEST;
        // Never send a mislabelled interrupted session to the personal endpoint.
        throw new IllegalArgumentException("Invalid phone location scope");
    }
    String scopeKey(String vehicle,String period,String scope){return name()+":"+vehicle+":"+period+":"+scope;}

    static boolean matchesStopJournal(PhoneLocationKind selected,boolean fieldPresent,Object marker,String shareId,
        String vehicle,String period,String scope,String journalVehicle,String journalPeriod,String journalScope){
        if(selected==null||!PersonalLocationLease.uuid(shareId)||!PersonalLocationLease.uuid(vehicle)||
            !PersonalLocationLease.uuid(period)||!PersonalLocationLease.uuid(scope))return false;
        try{return selected==fromJournal(fieldPresent,marker)&&vehicle.equals(journalVehicle)&&
            period.equals(journalPeriod)&&scope.equals(journalScope);}
        catch(IllegalArgumentException malformed){return false;}
    }
    static boolean confirmedStop(int code,String status,String sharingState){
        return code==200&&"ready".equals(status)&&"stopped".equals(sharingState);
    }
}
