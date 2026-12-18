package app.smartcarconnect.b00syntheticpair;

/** Local status for the foreground view. Never infer a server ACK from an intent or a generic denial. */
final class ProtectedControlPresentation {
    private enum State { NEUTRAL, STOP_PENDING, STOP_CONFIRMED, WITHDRAW_PENDING, WITHDRAW_CONFIRMED }
    private State state=State.NEUTRAL;

    synchronized void beginWork(){if(!withdrawing())state=State.NEUTRAL;}
    synchronized void newEnrollment(){state=State.NEUTRAL;}
    synchronized boolean withdrawing(){return state==State.WITHDRAW_PENDING||state==State.WITHDRAW_CONFIRMED;}
    synchronized boolean withdrawalPending(){return state==State.WITHDRAW_PENDING;}
    synchronized boolean pending(){return state==State.STOP_PENDING||withdrawalPending();}
    synchronized void finishStop(boolean serverAck){
        if(!withdrawing())state=serverAck?State.STOP_CONFIRMED:State.STOP_PENDING;
    }
    synchronized void requestWithdrawal(){if(state!=State.WITHDRAW_CONFIRMED)state=State.WITHDRAW_PENDING;}
    synchronized void withdrawalPendingOnDisk(){requestWithdrawal();}
    synchronized void finishWithdrawal(boolean serverAck){
        if(serverAck)state=State.WITHDRAW_CONFIRMED;
        else requestWithdrawal();
    }
    synchronized String label(String general){
        switch(state){
            case STOP_PENDING:return "หยุดเก็บตำแหน่งบนเครื่องแล้ว รอเซิร์ฟเวอร์ยืนยันการหยุดงาน";
            case STOP_CONFIRMED:return "หยุดงานแล้ว เซิร์ฟเวอร์ยืนยันแล้ว";
            case WITHDRAW_PENDING:return "ยังไม่ได้รับการยืนยันการถอนความยินยอมจากเซิร์ฟเวอร์";
            case WITHDRAW_CONFIRMED:return "เซิร์ฟเวอร์ยืนยันการถอนความยินยอมแล้ว หากต้องการเริ่มใหม่ให้ลงทะเบียนและยืนยันอีกครั้ง";
            default:return general;
        }
    }
}
