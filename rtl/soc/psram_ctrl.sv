// External PSRAM controller (APS6404L-class QSPI PSRAM, used in SPI mode).
//
// Replaces the on-chip 1024x32 program/stack RAM so the ASIC needs no SRAM
// macro. Pins are the full quad set (io_out/io_oe/io_in[3:0]) so moving to
// quad mode later does not change the chip pinout. In SPI mode:
//   io0 = MOSI (driven), io1 = MISO (input), io2/io3 driven high.
//
// Commands (SPI mode, mode 0, MSB first, 24-bit byte address):
//   0x03 READ   cmd + addr, then 4 data bytes, ascending address (max 33 MHz)
//   0x02 WRITE  cmd + addr + data bytes
// Byte order is little-endian: data byte 0 (lowest address) = word[7:0].
//
// SCLK = clk / 2. Each bit takes two clk cycles: drive MOSI with SCLK low,
// raise SCLK (device samples MOSI), then capture MISO on the clk edge that
// drops SCLK. At a 50 MHz system clock SCLK is 25 MHz, inside the READ limit.
//
// Full-word writes are one burst. Partial writes (byte/half-word stores)
// are issued as one single-byte WRITE per enabled byte lane.
//
// After reset the controller stays busy for POWERUP_CYCLES (the part needs
// 150 us from power-up before the first command).
module psram_ctrl #(
    parameter int POWERUP_CYCLES = 7500,  // 150 us at 50 MHz
    parameter int CS_HIGH_CYCLES = 2      // minimum CS# high time between bursts
) (
    input  logic        clk,
    input  logic        rst_n,

    // Bus side: pulse `start` for one cycle while !busy, then wait for `done`.
    input  logic        start,
    input  logic [23:0] addr,       // byte address, word aligned
    input  logic [3:0]  wstrb,      // 0 = read
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic        done,       // 1-cycle pulse; rdata valid with it
    output logic        busy,

    // Pins
    output logic        psram_sclk,
    output logic        psram_cs_n,
    output logic [3:0]  psram_io_out,
    output logic [3:0]  psram_io_oe,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [3:0]  psram_io_in   // only io1 (MISO) is used in SPI mode
    /* verilator lint_on UNUSEDSIGNAL */
);
    localparam logic [7:0] CMD_READ  = 8'h03;
    localparam logic [7:0] CMD_WRITE = 8'h02;

    typedef enum logic [2:0] {
        S_POWERUP, S_IDLE, S_WSEL, S_START, S_SHIFT, S_END, S_DONE
    } state_t;

    state_t      state;
    logic [63:0] shreg;          // outgoing bits, MSB first
    logic [31:0] rx;             // incoming bits, first byte ends up in rx[31:24]
    logic [6:0]  bit_idx;        // bit being transferred
    logic [6:0]  total_bits;     // bits in this CS# window
    logic [6:0]  out_bits;       // bits driven before MISO capture begins
    logic        phase;          // 0: SCLK low, 1: SCLK high
    logic        mosi;
    logic        is_write;
    logic [3:0]  pend_strb;      // byte lanes still to be written
    logic [23:0] addr_q;
    logic [31:0] wdata_q;
    logic [15:0] wait_cnt;

    assign psram_io_out = {1'b1, 1'b1, 1'b0, mosi};
    assign psram_io_oe  = 4'b1101;   // io1 is MISO
    assign busy         = (state != S_IDLE);

    // Lowest pending byte lane of a partial write.
    logic [1:0] lane;
    always_comb begin
        lane = 2'd0;
        for (int i = 3; i >= 0; i--) begin
            if (pend_strb[i]) lane = 2'(i);
        end
    end

    function automatic logic [7:0] lane_byte(input logic [31:0] w, input logic [1:0] l);
        lane_byte = w[8*l +: 8];
    endfunction

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_POWERUP;
            wait_cnt   <= 16'(POWERUP_CYCLES);
            psram_cs_n <= 1'b1;
            psram_sclk <= 1'b0;
            mosi       <= 1'b0;
            shreg      <= 64'd0;
            rx         <= 32'd0;
            rdata      <= 32'd0;
            done       <= 1'b0;
            bit_idx    <= 7'd0;
            total_bits <= 7'd0;
            out_bits   <= 7'd0;
            phase      <= 1'b0;
            is_write   <= 1'b0;
            pend_strb  <= 4'd0;
            addr_q     <= 24'd0;
            wdata_q    <= 32'd0;
        end else begin
            done <= 1'b0;
            case (state)
                S_POWERUP: begin
                    if (wait_cnt == 16'd0) state <= S_IDLE;
                    else                   wait_cnt <= wait_cnt - 16'd1;
                end

                S_IDLE: begin
                    if (start) begin
                        addr_q  <= addr;
                        wdata_q <= wdata;
                        if (wstrb == 4'd0) begin
                            is_write   <= 1'b0;
                            shreg      <= {CMD_READ, addr, 32'd0};
                            out_bits   <= 7'd32;
                            total_bits <= 7'd64;
                            state      <= S_START;
                        end else begin
                            is_write  <= 1'b1;
                            pend_strb <= wstrb;
                            state     <= S_WSEL;
                        end
                    end
                end

                // Pick the next write burst: one full word, or one byte lane.
                S_WSEL: begin
                    if (pend_strb == 4'd0) begin
                        state <= S_DONE;
                    end else if (pend_strb == 4'b1111) begin
                        shreg      <= {CMD_WRITE, addr_q,
                                       wdata_q[7:0], wdata_q[15:8],
                                       wdata_q[23:16], wdata_q[31:24]};
                        out_bits   <= 7'd64;
                        total_bits <= 7'd64;
                        pend_strb  <= 4'd0;
                        state      <= S_START;
                    end else begin
                        shreg      <= {CMD_WRITE, addr_q | {22'd0, lane},
                                       lane_byte(wdata_q, lane), 24'd0};
                        out_bits   <= 7'd40;
                        total_bits <= 7'd40;
                        pend_strb[lane] <= 1'b0;
                        state      <= S_START;
                    end
                end

                S_START: begin
                    psram_cs_n <= 1'b0;
                    psram_sclk <= 1'b0;
                    mosi       <= shreg[63];
                    bit_idx    <= 7'd0;
                    phase      <= 1'b0;
                    state      <= S_SHIFT;
                end

                S_SHIFT: begin
                    if (!phase) begin
                        psram_sclk <= 1'b1;       // device samples MOSI
                        phase      <= 1'b1;
                    end else begin
                        psram_sclk <= 1'b0;       // device shifts out next MISO bit
                        phase      <= 1'b0;
                        if (bit_idx >= out_bits) begin
                            rx <= {rx[30:0], psram_io_in[1]};
                        end
                        shreg <= {shreg[62:0], 1'b0};
                        mosi  <= shreg[62];
                        if (bit_idx == total_bits - 7'd1) begin
                            state <= S_END;
                        end else begin
                            bit_idx <= bit_idx + 7'd1;
                        end
                    end
                end

                S_END: begin
                    psram_cs_n <= 1'b1;
                    mosi       <= 1'b0;
                    wait_cnt   <= 16'(CS_HIGH_CYCLES);
                    state      <= S_DONE;
                end

                S_DONE: begin
                    // Honour the minimum CS# high time before the next burst.
                    if (wait_cnt != 16'd0) begin
                        wait_cnt <= wait_cnt - 16'd1;
                    end else if (is_write && pend_strb != 4'd0) begin
                        state <= S_WSEL;
                    end else begin
                        // rx = {b0, b1, b2, b3}; word is little-endian.
                        if (!is_write) rdata <= {rx[7:0], rx[15:8], rx[23:16], rx[31:24]};
                        done  <= 1'b1;
                        state <= S_IDLE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
