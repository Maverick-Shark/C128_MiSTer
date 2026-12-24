`timescale 1ns/1ps
// Exhaustively compare the interlaced field position with the original
// expression. HT=0 is the only undefined case in the original divider.
module tb_vdc;
    reg [7:0] total, sync_pos, column;
    reg end_col;
    vdc_signals dut(.reg_ht(total), .reg_hp(sync_pos));
    integer hp, expected;
    initial begin
        force dut.col=column;
        force dut.endCol=end_col;
        for (integer ht=0;ht<256;ht=ht+1) begin
            for (integer pos=0;pos<256;pos=pos+1) begin
                total=ht; sync_pos=pos;
                hp=pos ? pos-1 : ht;
                expected=ht==0 ? 0 : (hp+(ht>>1)-1)%ht;
                column=expected; end_col=1;
                #1;
                if(dut.vSyncStartF1!==(ht!=0)) $fatal(1,"HT=%0d HP=%0d col=%0d",ht,pos,expected);
                end_col=0; #1;
                if(dut.vSyncStartF1!==0) $fatal(1,"mid-column sync");
                column=expected+1; end_col=1; #1;
                if(dut.vSyncStartF1!==0) $fatal(1,"wrong field column");
            end
        end
        $display("PASS all 65536 VDC interlaced sync position and total combinations");
        $finish;
    end
endmodule
