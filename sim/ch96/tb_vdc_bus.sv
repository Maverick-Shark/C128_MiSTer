`timescale 1ns/1ps
// Only the register interface is needed. Leave video and RAM unconnected.
module tb_vdc_bus;
    reg clk=0, reset=1, enable=0, rs=0, we=0;
    reg [7:0] data=0;
    wire [7:0] q;
    always #5 clk=!clk;
    vdc_top dut(.clk(clk), .enableBus(enable), .reset(reset), .init(1'b0),
        .cs(1'b1), .rs(rs), .we(we), .db_in(data), .db_out(q), .lp_n(1'b1));
    task tick;
        begin @(posedge clk); #1; end
    endtask
    initial begin
        repeat(3) tick; reset=0;
        enable=1; we=1; rs=0; data=0; tick;
        rs=1; data=8'h7e; tick;
        we=0; tick;
        if(q!==8'h7e) $fatal(1,"register read");
        we=1; data=8'h65; tick;
        enable=0; we=0; repeat(8) tick;
        if(q!==8'h7e) $fatal(1,"unstrobed read changed held response");
        enable=1; tick;
        if(q!==8'h65) $fatal(1,"next read");
        $display("PASS VDC held register response between bus strobes");
        $finish;
    end
endmodule
