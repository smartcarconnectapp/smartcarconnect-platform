package app.smartcarconnect.b00syntheticpair;

final class ProtectedControlPresentationTest {
    private static void check(boolean actual,String reason){if(!actual)throw new AssertionError(reason);}
    public static void main(String[] args){
        ProtectedControlPresentation ui=new ProtectedControlPresentation();
        ui.finishStop(false);
        check(ui.pending()&&ui.label("ready").contains("รอเซิร์ฟเวอร์ยืนยัน"),"offline Stop falsely confirmed");
        ui.finishStop(true);
        check(!ui.pending()&&ui.label("ready").contains("หยุดงานแล้ว เซิร์ฟเวอร์ยืนยันแล้ว"),"Stop ACK not shown after reconnect");
        ui.requestWithdrawal();
        ui.finishStop(true);
        ui.finishWithdrawal(false);
        check(ui.withdrawing()&&ui.pending()&&ui.label("ready").contains("ยังไม่ได้รับการยืนยันการถอน"),"Stop or failed withdrawal overwrote pending");
        ui.finishWithdrawal(true);
        ui.finishStop(false);
        ui.beginWork();
        check(ui.withdrawing()&&!ui.pending()&&ui.label("ready").contains("ยืนยันการถอนความยินยอมแล้ว"),"service finalization or Start overwrote confirmed withdrawal");
        ui.newEnrollment();
        check(!ui.withdrawing()&&ui.label("ready").equals("ready"),"new enrollment did not clear old consent status");
        ProtectedControlPresentation reopened=new ProtectedControlPresentation();
        reopened.withdrawalPendingOnDisk();
        check(reopened.pending()&&reopened.withdrawing(),"reopen lost durable withdrawal intent");
        System.out.println("PASS B01 UI: Stop pending/ACK, withdrawal pending/ACK, late service finalization, reconnect/reopen, new enrollment");
    }
}
