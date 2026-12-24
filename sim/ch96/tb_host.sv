`timescale 1ns/1ps
// Exercise the real emu file loader. Other peripherals are uninstantiated.
module tb_host;
    reg clk=0, download=0, upload=0, wr=0, rd=0, cart_busy=0;
    reg [26:0] offset=0;
    reg [15:0] index=0;
    reg [7:0] data=0, incoming=0;
    reg [3:0] step=0;
    wire slot=step<4 || (step>=8 && step<12);
    always #5 clk=!clk;
    always @(posedge clk) step<=step+1'd1;
    emu dut(.RESET(1'b0));
    integer writes=0, reads=0;
    reg [24:0] last_addr;
    reg [7:0] last_data;
    always @(posedge clk) if(dut.io_issue && dut.io_cycle_ce) begin
        last_addr<=dut.io_cycle_addr;
        if(dut.io_cycle_we) begin
            writes<=writes+1;
            last_data<=dut.io_cycle_data;
        end else begin
            reads<=reads+1;
            incoming<=dut.io_cycle_addr[7:0]+8'h37;
        end
    end
    task tick;
        begin @(posedge clk); #1; end
    endtask
    task settle;
        begin
            while(dut.io_pending || dut.ioctl_req_wr || dut.ioctl_req_rd) tick;
        end
    endtask
    task send(input [26:0] pos, input [7:0] value);
        begin
            offset=pos; data=value; wr=1; tick; wr=0; settle;
        end
    endtask
    initial begin
        force dut.clk_sys=clk;
        force dut.io_cycle=slot;
        force dut.cart_mem_req=cart_busy;
        force dut.ioctl_index=index;
        force dut.ioctl_download=download;
        force dut.ioctl_upload=upload;
        force dut.ioctl_wr=wr;
        force dut.ioctl_rd=rd;
        force dut.ioctl_data=data;
        force dut.ioctl_addr=offset;
        force dut.sdram_data=incoming;
        force dut.status=0;
        force dut.reset_n=1;
        force dut.cass_finish=0;
        force dut.cass_run=1;
        force dut.tap_wrfull=1;
        dut.erasing=0; dut.force_erase=0; dut.prg_reset=0;
        dut.ioctl_req_wr=0; dut.ioctl_req_rd=0;
        repeat(24) tick;
        index=194; download=1; tick;
        cart_busy=1; offset=0; data=8'ha0; wr=1; tick; wr=0;
        repeat(24) tick;
        if(!dut.io_pending || writes!=0) $fatal(1,"lost queued TAP write");
        cart_busy=0; settle;
        if(writes!=1 || last_addr!=='h400000 || last_data!==8'ha0) $fatal(1,"first byte");
        for(integer i=1;i<32;i=i+1) begin
            send(i,i);
            if(last_addr!=='h400000+i || last_data!==i) $fatal(1,"TAP offset %d",i);
        end
        download=0; tick;
        if(!dut.tap_loaded || writes!=32) $fatal(1,"TAP load");
        index=130; download=1; tick;
        send('hffffff,'h66);
        if(last_addr!=='h1ffffff || last_data!=='h66) $fatal(1,"REU end");
        send('h1000000,0);
        if(writes!=33) $fatal(1,"oversized REU");
        download=0; tick;
        index=66; offset=0; upload=1; tick; settle;
        if(dut.ioctl_din!==8'h37 || last_addr!=='h200000 || reads!=1) $fatal(1,"first read");
        for(integer i=1;i<=16;i=i+1) begin
            rd=1; offset=i; tick; rd=0; settle;
            if(dut.ioctl_din!==8'h37+i || last_addr!=='h200000+i || reads!=i+1) $fatal(1,"upload");
        end
        $display("PASS host slots under cartridge contention, TAP and REU writes, EasyFlash first byte");
        $finish;
    end
    initial #100000 $fatal(1,"host timeout");
endmodule
