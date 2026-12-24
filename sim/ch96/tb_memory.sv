`timescale 1ns/1ps
module tb_memory #(parameter RETRY=0, FULL=0);
    reg clk_ram=0, scanclk=0, clk_cap=0, pll_locked=0;
    reg clk64=0, clk_raw=0, clk_video=0, run=1;
    always #5 clk_ram = !clk_ram;
    always #10 scanclk = !scanclk;
    always #7.93 clk64 = !clk64;
    always #6.6 clk_video = !clk_video;
    always @(posedge clk64) clk_raw <= !clk_raw;
    wire core_enable, memory_ready;
    // Behaviour of altclkctrl with falling-edge registered enable.
    always @(negedge clk_raw) run <= core_enable;
    wire clk_sys = clk_raw && run;
    wire phase_en, updn, calibrated;
    wire [4:0] cntsel;
    wire phase_done = !phase_en;
    real phase=1.5625;
    always @(posedge phase_en) begin
        if (cntsel !== 1) $fatal(1,"wrong DPS counter");
        phase=phase+(updn ? 0.15625 : -0.15625);
    end
    always @(clk_ram) clk_cap <= #(phase) clk_ram;
    wire PSRAM_CE_N, PSRAM2_CE_N;
    tri0 [3:0] PSRAM_SIO_IN, PSRAM2_SIO_IN;
    wire [3:0] PSRAM_SIO_OUT, PSRAM2_SIO_OUT;
    wire [3:0] PSRAM_SIO_OE, PSRAM2_SIO_OE;
    for (genvar i=0; i<4; i=i+1) begin
        assign PSRAM_SIO_IN[i] = PSRAM_SIO_OE[i] ? PSRAM_SIO_OUT[i] : 1'bz;
        assign PSRAM2_SIO_IN[i] = PSRAM2_SIO_OE[i] ? PSRAM2_SIO_OUT[i] : 1'bz;
    end
    // Use the model's high impedance idle level with the board pull-downs
    // modelled by tri0, so a command can override them as soon as CE falls.
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(2.0),.MISS_35(RETRY)) chip1 (
        .sclk(clk_ram), .ce_n(PSRAM_CE_N), .sio(PSRAM_SIO_IN));
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(5.5),.START_QPI(1)) chip2 (
        .sclk(clk_ram), .ce_n(PSRAM2_CE_N), .sio(PSRAM2_SIO_IN));

    wire [22:0] ps_addr;
    wire [7:0] ps_din, ps_dout1, ps_dout2;
    wire [1:0] ps_we, ps_rd, ps_ready;
    ch96_psram phy(.clk(clk_ram), .addr(ps_addr), .din(ps_din), .rd(ps_rd),
        .we(ps_we), .ready(ps_ready), .q1(ps_dout1), .q2(ps_dout2), .*);
    defparam phy.cal.PASSES = FULL ? 4 : 1;
    defparam phy.cal.N_WORDS = FULL ? 16 : 4;
    reg [24:0] addr;
    reg [7:0] din;
    wire [7:0] dout, stream_data;
    reg ce=0, we=0, drv_req=0, tap_req=0;
    reg [18:0] drv_addr=0;
    reg [22:0] tap_addr=0;
    wire drv_valid, tap_valid;
    wire [28:0] ddr_addr;
    wire [7:0] ddr_be;
    wire [63:0] ddr_din;
    wire ddr_rd, ddr_we, ddr_busy, ddr_ready;
    reg [63:0] ddr_dout=0;
    ch96_memory dut(.*);

    // Share the real arbiter with an active side-by-side video read and
    // both drive ports. The memory model supplies wait states and gaps.
    reg video_rd=0;
    reg [1:0] drive_rd=0;
    wire video_busy, video_ready;
    wire [1:0] drive_busy, drive_ready;
    reg busy=1, ready=0;
    wire rd, wr;
    wire [28:0] word_addr;
    wire [7:0] burst, be;
    wire [63:0] wdata;
    iec_ddram_arbiter #(.DRIVES(3)) arb(
        .clk(clk_video), .video_rd(video_rd), .video_we(1'b0),
        .video_addr(29'h03500000), .video_burst(8'd64), .video_be(8'hff),
        .video_data(64'b0), .video_busy(video_busy), .video_ready(video_ready),
        .drive_rd({ddr_rd,drive_rd}), .drive_we({ddr_we,2'b0}),
        .drive_addr({ddr_addr,29'h03740000,29'h03700000}),
        .drive_be({ddr_be,16'hffff}), .drive_burst({8'd1,8'd32,8'd32}),
        .drive_data({ddr_din,128'b0}), .drive_busy({ddr_busy,drive_busy}),
        .drive_ready({ddr_ready,drive_ready}), .ddr_busy(busy), .ddr_ready(ready),
        .ddr_rd(rd), .ddr_we(wr), .ddr_addr(word_addr), .ddr_burst(burst),
        .ddr_be(be), .ddr_data(wdata));

    integer cycle=0, remain=0, vs=0, d0=0, d1=0, ops=0;
    reg [3:0] owner=0;
    reg [63:0] first=0, last=0;
    reg [31:0] prev;
    reg held=0;
    wire [31:0] phys={word_addr,3'd0};
    always @(posedge clk_video) begin
        cycle<=cycle+1;
        busy<=cycle[2:0]<4;
        if (held && (phys!==prev || !(rd||wr))) $fatal(1,"unstable command");
        held<=(wr||rd)&&busy;
        prev<=phys;
        ready<=0;
        if (ready && {video_ready,drive_ready,ddr_ready}!==owner) $fatal(1,"wrong read owner");
        if (video_ready) vs<=vs+1;
        if (drive_ready[0]) d0<=d0+1;
        if (drive_ready[1]) d1<=d1+1;
        if (remain && cycle[1:0]!=0) begin
            ready<=1;
            remain<=remain-1;
        end
        if ((wr||rd) && !busy) begin
            if (remain || ready || (rd && wr)) $fatal(1,"overlap");
            if (rd) remain<=burst;
            case (phys)
                32'h1a800000: begin video_rd<=0; owner<=8; if(!rd || burst!=64) $fatal; end
                32'h1b800000: begin drive_rd[0]<=0; owner<=2; if(!rd || burst!=32) $fatal; end
                32'h1ba00000: begin drive_rd[1]<=0; owner<=4; if(!rd || burst!=32) $fatal; end
                32'h18000000,32'h18fffff8: begin
                    owner<=1;
                    ops<=ops+1;
                    if (burst!=1 || (rd && be!=8'hff)) $fatal(1,"REU burst or mask");
                    if (wr) begin
                        if (be!==8'h1<<addr[2:0] || wdata!=={8{din}}) $fatal(1,"REU byte lane");
                        for (integer k=0;k<8;k=k+1) if(be[k]) begin
                            if(phys[3]) last[k*8+:8]<=wdata[k*8+:8];
                            else first[k*8+:8]<=wdata[k*8+:8];
                        end
                    end else ddr_dout<=phys[3]?last:first;
                end
                default: $fatal(1,"unmapped DDR %h",phys);
            endcase
        end
    end

    task automatic access(input bit store, input [24:0] a, input [7:0] value);
        time stamp;
        begin
            @(negedge clk_sys);
            ce=1; we=store; addr=a; din=value;
            @(posedge clk_sys); stamp=$time;
            @(negedge clk_sys); ce=0;
            repeat(3) @(posedge clk_sys);
            if(!store && dout!==value) $fatal(1,"read %h expected %h got %h",a,value,dout);
            if((a<25'h20000 || (a>=25'h60000 && a<25'h72000)) && $time-stamp>97)
                $fatal(1,"local memory stalled");
        end
    endtask
    reg [24:0] locations[0:19];
    integer failed=0, i;
    always @(posedge phy.cal_fail) failed=failed+1;
    always @(posedge clk_ram) if(calibrated && |(ps_rd|ps_we) && ps_addr<32)
        $fatal(1,"guest touched calibration page");
    initial begin
        locations[0]=0; locations[1]='hffff; locations[2]='h10000;
        locations[3]='h1ffff; locations[4]='h20000; locations[5]='h3ffff;
        locations[6]='h40000; locations[7]='h4ffff; locations[8]='h60000;
        locations[9]='h6ffff; locations[10]='h70000; locations[11]='h71fff;
        locations[12]='h80000; locations[13]='h100000; locations[14]='h200000;
        locations[15]='h7fffff; locations[16]='h800000; locations[17]='h80ffff;
        locations[18]='h810000; locations[19]='hffffff;
        #100; pll_locked=1;
        wait(memory_ready);
        if(failed!=RETRY) $fatal(1,"unexpected calibration retries");
        $display("PASS dual-chip calibration, retries=%d, capture=%d",failed,phy.cap_c);
        // All 25 pages share a row index. Verify each of the 5 byte
        // lanes in each bank survives writes to the other four lanes.
        for (i=0;i<25;i=i+1) begin
            access(1,(i<16 ? i : i+32)*8192,8'h10+i);
            access(1,(i<16 ? i : i+32)*8192+8191,8'h90+i);
        end
        for (i=0;i<25;i=i+1) begin
            access(0,(i<16 ? i : i+32)*8192,8'h10+i);
            access(0,(i<16 ? i : i+32)*8192+8191,8'h90+i);
        end
        // SDRAM CE is rising-edge triggered. Holding CE cannot cause
        // a second write, even if the decoder changes address.
        @(negedge clk_sys); ce=1; we=1; addr=1; din='h55;
        @(negedge clk_sys); addr=0; din='h44;
        repeat(3) @(negedge clk_sys); ce=0;
        access(0,0,'h10);
        access(0,1,'h55);
        $display("PASS 25 local pages, byte write isolation and held CE");
        for (i=0;i<20;i=i+1) access(1,locations[i],8'ha0+i);
        for (i=0;i<20;i=i+1) access(0,locations[i],8'ha0+i);
        access(1,'h3fffff,'h3f);
        access(1,'h400000,'h40);
        access(1,'hbfffff,'hbf);
        access(1,'hc00000,'hc0);
        if(chip1.mem['h50000]!==8'hb0 || chip2.mem['h10000]!==8'hb2 ||
           chip1.mem['h400000]!==8'h40 || chip2.mem['h400000]!==8'hc0)
            $fatal(1,"chip or page mapping");
        $display("PASS local RAM, ROM, cartridge, drive, tape and GeoRAM banking");
        // Request stream bytes while reading the local bus and the REU.
        @(negedge clk_sys);
        drv_req=1; tap_req=1; tap_addr='h7fffff;
        fork
            begin
                do @(posedge clk_sys); while (!drv_valid); if(stream_data!==8'hac) $fatal(1,"drive q=%h valid=%b bg=%x physical=%h",stream_data,drv_valid,dut.bg_addr,dut.physical);
                #1; drv_req=0;
                do @(posedge clk_sys); while (!tap_valid); if(stream_data!==8'hbf) $fatal(1,"tape");
                #1; tap_req=0;
            end
            begin
                repeat(6) access(0,'h1ffff,'ha3);
                @(negedge clk_video); video_rd=1; drive_rd=3;
                for (i=0;i<8;i=i+1) begin
                    access(1,'h1000000+i,8'h80+i);
                    access(1,'h1fffff8+i,8'h20+i);
                end
                for (i=0;i<8;i=i+1) begin
                    access(0,'h1000000+i,8'h80+i);
                    access(0,'h1fffff8+i,8'h20+i);
                end
            end
        join
        if(vs!=64 || d0!=32 || d1!=32 || ops!=32) $fatal(1,"incomplete DDR traffic");
        if(chip1.tsp_fails || chip2.tsp_fails || chip1.thd_fails || chip2.thd_fails)
            $fatal(1,"PSRAM timing");
        $display("PASS 64 video beats, 2 x 32 drive beats and all REU lanes with wait states");
        $finish;
    end
    initial #50000000 $fatal(1,"timeout");
endmodule
