// Fixed-slot C128 bus. A request is sampled on the original ramCE edge.
// The local memory returns its byte one clock later. For external memory
// the clock-control block holds the next slot until the byte is available.
// Neither the DDR/video clock nor the PSRAM clock ever waits for the CPU.
module ch96_memory (
    input clk_sys, clk64, clk_ram, clk_video,
    input calibrated,
    output core_enable, memory_ready,
    input ce, we,
    input [24:0] addr,
    input [7:0] din,
    output [7:0] dout,

    // The drive ROM cache and tape FIFO can wait, so they have a separate
    // request channel and never hold up a local CPU/VIC access.
    input drv_req, tap_req,
    input [18:0] drv_addr,
    input [22:0] tap_addr,
    output drv_valid, tap_valid,
    output reg [7:0] stream_data,

    output [22:0] ps_addr,
    output [7:0] ps_din,
    output [1:0] ps_rd, ps_we,
    input [1:0] ps_ready,
    input [7:0] ps_dout1, ps_dout2,

    output [28:0] ddr_addr,
    output [7:0] ddr_be,
    output [63:0] ddr_din,
    output ddr_rd, ddr_we,
    input ddr_busy, ddr_ready,
    input [63:0] ddr_dout
);

(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
reg [1:0] cal_sync = 0;
always @(posedge clk_sys) cal_sync <= {cal_sync[0], calibrated};
assign memory_ready = cal_sync[1];

// Pipeline the cartridge decoder before the block RAM address inputs.
// The CPU, VIC and DMA sample at the end of a four-clock memory slot.
reg [24:0] a;
reg [7:0] d;
reg write_op, start = 0, last_ce = 0;
always @(posedge clk_sys) begin
    last_ce <= ce;
    start <= ce && !last_ce && memory_ready;
    if (ce && !last_ce) begin
        a <= addr;
        d <= din;
        write_op <= we;
    end
end

wire base = a[24:17] == 0;
wire rom = a[24:16] == 9'h006;
wire chars = a[24:13] == 12'h038;
// Pack 200 KiB into 160 M10Ks. Each of five 8K x 40 arrays holds
// four 8 KiB pages in lanes 0..3, plus another 8 KiB in lane 4.
// Banks 0..3 hold 128 KiB RAM and the first 32 KiB ROM. Bank 4
// holds the other 32 KiB ROM and 8 KiB characters. A byte write is a
// read/modify/write on clocks 1 and 2 of the four-clock bus slot.
wire local_access = base || rom || chars;
wire [2:0] bank = base ? {1'b0,a[16:15]} :
                  (chars || a[15]) ? 3'd4 : {1'b0,a[14:13]};
wire [2:0] lane = chars || (rom && !a[15]) ? 3'd4 : {1'b0,a[14:13]};
reg [2:0] read_bank, read_lane;
reg [12:0] row;
reg [7:0] value;
reg commit = 0;
always @(posedge clk_sys) begin
    commit <= start && local_access && write_op;
    if (start && local_access) begin
        read_bank <= bank;
        read_lane <= lane;
        row <= a[12:0];
        value <= d;
    end
end

wire [7:0] local_q[0:4];
generate
genvar n;
for (n=0; n<5; n=n+1) begin : blocks
    wire [39:0] stored;
    reg [39:0] modified;
    always @* begin
        modified = stored;
        modified[read_lane*8 +: 8] = value;
    end
    ch96_local_bank storage(
        .clk(clk_sys), .read_en(start), .read_addr(a[12:0]),
        .write_en(commit && read_bank == n), .write_addr(row),
        .write_data(modified), .read_data(stored)
    );
    assign local_q[n] = stored[read_lane*8 +: 8];
end

endgenerate

// The mailbox data stays stable from the request until its matching
// completion has crossed back. clk64 runs even when clk_sys is stopped.
reg ram_req = 0, reu_req = 0, ram_ack = 0, reu_ack = 0;
reg [7:0] ram_data, reu_data;
reg [1:0] source;
always @(posedge clk_sys) if (start) begin
    if (local_access) source <= 0;
    else if (a[24]) begin
        source <= 1;
        reu_req <= ~reu_req;
    end else begin
        source <= 2;
        ram_req <= ~ram_req;
    end
end
assign dout = source == 0 ? local_q[read_bank] : source == 1 ? reu_data : ram_data;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
reg [1:0] ack_ram = 0, ack_reu = 0;
always @(negedge clk64) begin
    ack_ram <= {ack_ram[0], ram_ack};
    ack_reu <= {ack_reu[0], reu_ack};
end
assign core_enable = ram_req == ack_ram[1] && reu_req == ack_reu[1];

// Latch the requested byte and its owner. Drop a stale response if the
// drive changes model or the tape is ejected during the transfer.
reg bg_req = 0, bg_ack = 0, reading = 0, prefer_tap = 0;
reg [23:0] bg_addr;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
reg [1:0] ack_bg = 0;
wire stream_done = reading && ack_bg[1] == bg_req;
wire [23:0] drive_byte = {5'b00001, drv_addr};
wire [23:0] tape_byte = 24'h400000 + {1'b0,tap_addr};
assign drv_valid = stream_done && drv_req && bg_addr == drive_byte;
assign tap_valid = stream_done && tap_req && bg_addr == tape_byte;
always @(posedge clk_sys) begin
    ack_bg <= {ack_bg[0], bg_ack};
    if (stream_done) reading <= 0;
    if (!reading && memory_ready && (drv_req || tap_req)) begin
        if (tap_req && (!drv_req || prefer_tap)) begin
            bg_addr <= tape_byte;
            prefer_tap <= 0;
        end else begin
            bg_addr <= drive_byte;
            prefer_tap <= 1;
        end
        reading <= 1;
        bg_req <= ~bg_req;
    end
end

// First 16 MiB of the original SDRAM space, with bit 23 selecting
// the chip. Move the first 64 KiB of chip 2 into the unused $050000
// hole on chip 1 so that both calibration pages remain private.
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
reg [1:0] req_ram = 0, req_bg = 0;
localparam IDLE=0, ISSUE=1, WAIT_LOW=2, WAIT_HIGH=3;
reg [1:0] state = IDLE;
reg [23:0] physical;
reg foreground, writing;
reg [7:0] ram_din;
wire [23:0] logical = req_ram[1] != ram_ack ? a[23:0] : bg_addr;
wire [1:0] chip = physical[23] ? 2'b10 : 2'b01;
wire ready = |(chip & ps_ready);
wire [7:0] q = physical[23] ? ps_dout2 : ps_dout1;
assign ps_addr = physical[22:0];
assign ps_din = ram_din;
assign ps_rd = state == ISSUE && ready && !writing ? chip : 2'b00;
assign ps_we = state == ISSUE && ready &&  writing ? chip : 2'b00;
always @(posedge clk_ram) begin
    req_ram <= {req_ram[0], ram_req};
    req_bg <= {req_bg[0], bg_req};
    if (!calibrated) state <= IDLE;
    else case (state)
        IDLE: if (req_ram[1] != ram_ack || req_bg[1] != bg_ack) begin
            foreground <= req_ram[1] != ram_ack;
            writing <= req_ram[1] != ram_ack && write_op;
            ram_din <= d;
            physical <= logical[23:16] == 8'h80 ? {8'h05,logical[15:0]} : logical;
            state <= ISSUE;
        end
        ISSUE: if (ready) state <= WAIT_LOW;
        WAIT_LOW: if (!ready) state <= WAIT_HIGH;
        WAIT_HIGH: if (ready) begin
            if (foreground) begin
                ram_data <= q;
                ram_ack <= req_ram[1];
            end else begin
                stream_data <= q;
                bg_ack <= req_bg[1];
            end
            state <= IDLE;
        end
    endcase
end

// The upper byte plane is a full 16 MiB REU. ram1 uses 64-bit words.
// The existing IEC arbiter routes a read response to just one client.
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
reg [1:0] req_reu = 0;
reg [1:0] reu_state = IDLE;
reg [23:0] offset;
reg reu_write;
reg [7:0] reu_din;
assign ddr_addr = {8'h18, offset[23:3]};
assign ddr_be = reu_write ? (8'h01 << offset[2:0]) : 8'hff;
assign ddr_din = {8{reu_din}};
assign ddr_we = reu_state == ISSUE && reu_write;
assign ddr_rd = reu_state == ISSUE && !reu_write;
always @(posedge clk_video) begin
    req_reu <= {req_reu[0], reu_req};
    case (reu_state)
        IDLE: if (req_reu[1] != reu_ack) begin
            offset <= a[23:0];
            reu_write <= write_op;
            reu_din <= d;
            reu_state <= ISSUE;
        end
        ISSUE: if (!ddr_busy) begin
            if (reu_write) begin
                reu_ack <= req_reu[1];
                reu_state <= IDLE;
            end else reu_state <= WAIT_HIGH;
        end
        WAIT_HIGH: if (ddr_ready) begin
            reu_data <= ddr_dout[{offset[2:0],3'b000} +: 8];
            reu_ack <= req_reu[1];
            reu_state <= IDLE;
        end
        default: reu_state <= IDLE;
    endcase
end
endmodule


// Keep the memory in a separate module so Quartus 17.1 infers a
// synchronous RAM before elaborating the per-lane write multiplexers.
module ch96_local_bank (
    input clk, read_en, write_en,
    input [12:0] read_addr, write_addr,
    input [39:0] write_data,
    output reg [39:0] read_data
);
    (* ramstyle = "M10K, no_rw_check", max_depth = 1024 *)
    reg [39:0] mem [0:8191];
    always @(posedge clk) begin
        if (write_en) mem[write_addr] <= write_data;
        if (read_en) read_data <= mem[read_addr];
    end
endmodule
