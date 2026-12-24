`timescale 1ns/1ps
module tb_tape;
    reg clk=0, reset=1, download=0, wr=0, full=0, eject=0, finished=0;
    reg motor_off=1, autoplay=1, valid=0;
    reg [26:0] offset=0;
    reg [7:0] data=0, q=0;
    wire accept, loaded, restart, req, fifo_we, start;
    wire [7:0] fifo_data;
    wire [22:0] addr;
    wire [1:0] version;
    ch96_tape dut(.*);
    always #5 clk=!clk;
    task tick;
        begin @(posedge clk); #1; end
    endtask
    task send(input [26:0] index, input bit good);
        begin
            wr=1; offset=index; data=index==12 ? 2 : index;
            #1; if (accept!==good) $fatal(1,"accept %h",index);
            tick; wr=0;
        end
    endtask
    task mount(input integer size, input bit ok);
        begin
            download=1;
            for(integer i=0;i<size;i=i+1) send(i,1);
            download=0; tick;
            if(loaded!==ok || restart===ok || start!==(ok && autoplay)) $fatal(1,"mount");
            if(ok && version!==2) $fatal(1,"TAP version");
        end
    endtask
    initial begin
        tick; reset=0;
        mount(20,0);
        mount(27,1);
        for(integer i=0;i<27;i=i+1) begin
            tick;
            if(start || !req || addr!==i || fifo_we) $fatal(1,"pending read");
            full=1; valid=1; q=i;
            #1; if(req || fifo_we) $fatal(1,"FIFO full");
            tick; full=0;
            #1; if(!fifo_we || addr!==i || fifo_data!==i) $fatal(1,"wrong byte");
            tick; valid=0;
        end
        full=1; tick; if(req || fifo_we) $fatal(1,"early lookahead");
        full=0; #1; if(!fifo_we || req || fifo_data!==0) $fatal(1,"missing pad");
        tick; repeat(12) tick;
        if(!loaded || req || fifo_we) $fatal(1,"premature eject");
        motor_off=0; tick; motor_off=1; tick;
        if(loaded || !restart) $fatal(1,"end of tape");
        autoplay=0; mount(70,1);
        eject=1; tick; eject=0;
        if(loaded || req) $fatal(1,"eject");
        mount(70,1); finished=1; tick; finished=0;
        if(loaded || req) $fatal(1,"finished");
        download=1; send(0,1); send(2,0); send(1,0); download=0; tick;
        if(loaded) $fatal(1,"nonsequential TAP accepted");
        download=1; tick;
        // Skip over the middle of the file to exercise the exact 8 MiB limit.
        dut.length='h7fffff;
        send('h7fffff,1); download=0; tick;
        dut.pos='h7fffff; valid=1; #1;
        if(!req || addr!=='h7fffff || !fifo_we) $fatal(1,"last byte");
        tick; valid=0;
        if(req || !fifo_we || fifo_data!==0) $fatal(1,"read past TAP region");
        download=1; tick; dut.length='h800000;
        send('h800000,0); download=0; tick;
        if(loaded) $fatal(1,"oversized TAP accepted");
        $display("PASS TAP version, prefill, FIFO stalls, autoplay, eject, malformed and 8 MiB bounds");
        $finish;
    end
endmodule
