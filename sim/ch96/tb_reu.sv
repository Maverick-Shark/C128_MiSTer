`timescale 1ns/1ps
// Use the REU's CPU registers and the grants supplied by fpga64_sid_iec.
module tb_reu;
    reg clk=0, reset=1, cpu_we=0, cpu_cs=0, cpu_cycle=0;
    reg dma_cycle=0, dma_blocked=0, dma_late_ba=0, ram_cycle=0;
    reg [15:0] cpu_addr=0;
    reg [7:0] cpu_dout=0, dma_din=0, ram_din=0;
    wire [7:0] cpu_din, dma_dout, ram_dout;
    wire [15:0] dma_addr;
    wire [24:0] ram_addr;
    wire irq, dma_req, dma_final_write, dma_we, ram_req, ram_we;
    always #5 clk=!clk;
    reu #(.REU_ADDR(25'h1000000)) dut(.cfg(2'b11), .wrap(1'b0), .*);

    task tick;
        begin @(posedge clk); #1; end
    endtask
    task wr(input [4:0] regno, input [7:0] value);
        begin
            cpu_cycle=1; cpu_cs=1; cpu_we=1;
            cpu_addr=16'hdf00+regno; cpu_dout=value;
            tick;
            cpu_cycle=0; cpu_cs=0; cpu_we=0; tick;
        end
    endtask
    task ram_slot(input write, input [7:0] value);
        begin
            tick;
            if(ram_req!==1 || ram_we!==write || ram_addr!==25'h1ffffff)
                $fatal(1,"wrong REU slot");
            if(write && ram_dout!==value) $fatal(1,"wrong REU data");
            ram_cycle=1; ram_din=0;
            repeat(3) tick;
            if(!ram_req) $fatal(1,"early REU completion");
            ram_din=value; tick; ram_cycle=0;
            if(ram_req!==0 || ram_we!==0) $fatal(1,"late REU completion");
        end
    endtask
    task host_read(input [7:0] value);
        begin
            tick;
            if(ram_req!==0 || dma_addr!==16'hd020) $fatal(1,"wrong DMA read");
            dma_cycle=1; dma_din=0;
            repeat(15) tick;
            if(dma_we!==0 || dma_addr!==16'hd020) $fatal(1,"early DMA completion");
            dma_din=value; tick; dma_cycle=0;
        end
    endtask

    initial begin
        repeat(2) tick; reset=0;
        wr(2,'h20); wr(3,'hd0);
        wr(4,'hff); wr(5,'hff); wr(6,'hff);
        wr(7,1); wr(8,0);
        wr(1,'h82); // SWAP one byte, wait for a real CPU write to FF00.
        cpu_we=1; cpu_addr='hff00; repeat(4) tick;
        if(dma_req!==0) $fatal(1,"spurious FF00");
        cpu_cycle=1; tick; cpu_we=0; cpu_cycle=0;
        if(dma_req!==1 || ram_req!==0) $fatal(1,"missing FF00 trigger");
        ram_slot(0,'ha7);
        host_read('h3c);
        ram_slot(1,'h3c);
        tick;
        if(dma_final_write!==1 || dma_we!==0) $fatal(1,"ungranted SWAP write");
        dma_blocked=1; tick; dma_blocked=0;
        if(!dma_req || dma_final_write) $fatal(1,"blocked SWAP committed");
        host_read('h51);
        ram_slot(1,'h51);
        tick;
        dma_cycle=1;
        repeat(16) begin
            #1;
            if(dma_we!==1 || dma_dout!==8'ha7 || dma_addr!==16'hd020 ||
               dma_final_write!==1 || ram_req!==0) $fatal(1,"SWAP retry");
            tick;
        end
        dma_cycle=0; tick;
        if(dma_req!==0 || dma_we!==0) $fatal(1,"unfinished SWAP");
        cpu_cs=1; cpu_addr='hdf00; tick;
        if(cpu_din[6:5]!==2'b10) $fatal(1,"status after SWAP");
        tick;
        if(cpu_din[6:5]!==2'b10) $fatal(1,"repeated status read");
        cpu_cs=0; tick; cpu_cs=1; tick;
        if(cpu_din[6:5]!==0) $fatal(1,"status did not clear");
        $display("PASS REU FF00, 4/16-clock grants, blocked SWAP retry and status reads");
        $finish;
    end
endmodule
