// Tape bytes include the 20-byte header. The next guest region is GeoRAM,
// so the final C1530 lookahead byte is generated here instead of read.
module ch96_tape (
    input clk, reset, download, wr, full, eject, finished, motor_off, autoplay,
    input [26:0] offset,
    input [7:0] data,
    input valid,
    input [7:0] q,
    output accept, loaded, restart, req, fifo_we,
    output [7:0] fifo_data,
    output [22:0] addr,
    output reg start = 0,
    output reg [1:0] version
);
    reg downloading = 0, invalid = 0, mounted = 0, motor_seen = 0;
    reg [23:0] length = 0, pos = 0;
    wire [23:0] expected = downloading ? length : 24'd0;
    assign accept = download && wr && offset < 27'h0800000 &&
                    offset == expected && (!downloading || !invalid);
    assign loaded = mounted && !download;
    assign restart = reset || !loaded || eject || finished;
    assign req = !restart && !full && pos < length;
    assign addr = pos[22:0];
    wire pad = !restart && !full && pos == length;
    assign fifo_we = (req && valid) || pad;
    assign fifo_data = pad ? 8'd0 : q;

    always @(posedge clk) begin
        downloading <= download;
        start <= 0;
        if (restart) motor_seen <= 0;
        else if (!motor_off) motor_seen <= 1;
        if (download) begin
            mounted <= 0;
            pos <= 0;
            if (!downloading) begin
                length <= 0;
                invalid <= 0;
            end
            if (accept) begin
                length <= expected + 1'd1;
                if (offset == 12) version <= data[1:0];
            end else if (wr) invalid <= 1;
        end else if (reset || eject || finished) begin
            mounted <= 0;
            pos <= 0;
        end else if (downloading) begin
            mounted <= !invalid && length > 20;
            start <= autoplay && !invalid && length > 20;
        end else begin
            if (fifo_we) pos <= pos + 1'd1;
            if (motor_seen && motor_off && pos > length) mounted <= 0;
        end
    end
endmodule
