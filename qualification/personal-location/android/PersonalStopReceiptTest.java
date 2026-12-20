package app.smartcarconnect.releasebridge;

final class PersonalStopReceiptTest {
    private static void check(boolean ok){if(!ok)throw new AssertionError("Invalid Stop receipt presentation");}
    public static void main(String[] args){
        String vehicle="00000000-0000-4000-8000-000000000001";
        String period="00000000-0000-4000-8000-000000000002";
        String garage="00000000-0000-4000-8000-000000000003";
        String selected=PhoneLocationKind.PERSONAL.scopeKey(vehicle,period,garage);
        PersonalStopReceipt proof=PersonalStopReceipt.accept(selected,200,"ready","stopped",500L);
        check(proof!=null&&proof.matches(selected,501L));
        check(!proof.matches(selected,499L)&&!proof.matches(selected,120_500L));
        check(!proof.matches(PhoneLocationKind.COMPANY.scopeKey(vehicle,period,garage),501L));
        check(!proof.matches(PhoneLocationKind.PERSONAL.scopeKey(vehicle,garage,period),501L));
        check(!proof.matches(PhoneLocationKind.PERSONAL.scopeKey(period,vehicle,garage),501L));
        check(PersonalStopReceipt.accept(selected,403,"denied","stopped",500L)==null);
        check(PersonalStopReceipt.accept(selected,200,"ready","sharing",500L)==null);
        check(PersonalStopReceipt.accept(selected,503,"unavailable","",500L)==null);
        System.out.println("PERSONAL_STOP_RECEIPT_PASS");
    }
}
