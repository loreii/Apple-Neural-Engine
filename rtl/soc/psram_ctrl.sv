// External PSRAM controller for APS6404L-class QSPI PSRAM (SPI mode, QE=0).
//
// Replaces the on-chip program/stack RAM so the ASIC needs no SRAM macro.
// Datasheet: AP Memory APS6404L, rev 3.6 (command table 8.5, power-up section 7,
// reset section 12, AC timing table 10).
//
// QUAD = 1 (default): commands on IO0, address and data on IO[3:0]
//   read  'hEB : 8 cmd clocks, 6 address clocks, 6 wait clocks, 2 clocks/byte
//   write 'h38 : 8 cmd clocks, 6 address clocks,               2 clocks/byte
// QUAD = 0: plain SPI
//   read  'h03 : 8 cmd, 24 address, 8 clocks/byte on IO1 (limited to 33 MHz)
//   write 'h02 : 8 cmd, 24 address, 8 clocks/byte on IO0
//
// SCLK = clk / 2 (50% duty). Outputs change while SCLK is low; the device
// samples on SCLK rising. Read data is captured on the clk edge that drops
// SCLK, i.e. at the end of the high phase, before the device changes it.
//
// Start-up (datasheet section 7 and 12):
//   POWERUP_CYCLES with CE# high, CLK low, SIO low   (>= 150 us)
//   Reset-Enable 'h66, CE# high, Reset 'h99, CE# high for TRST_CYCLES (>= 50 ns)
// `busy` stays high until this completes.
//
// Timing the integrator must meet (datasheet table 10):
//   CS_HIGH_CYCLES * Tclk >= 18 ns (tCPH),  TRST_CYCLES * Tclk >= 50 ns (tRST)
//   CE# low time <= 8 us (4 us extended grade). Longest burst here, a QUAD read,
//   is 28 SCLK = 56 clk: 2.24 us at 25 MHz. A SPI read (QUAD=0) is 64 SCLK =
//   5.1 us at 25 MHz, which breaks the extended grade.
//
// Byte order is little-endian: data byte 0 (lowest address) = word[7:0].
// Full-word writes are one burst; partial writes issue one single-byte burst
// per enabled lane.
module psram_ctrl #(
    parameter int QUAD           = 1,
    parameter int POWERUP_CYCLES = 7500,  // 150 us at 50 MHz; 300 us at 25 MHz
    parameter int CS_HIGH_CYCLES = 2,
    parameter int TRST_CYCLES    = 8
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
    input  logic [3:0]  psram_io_in
);
    localparam logic [7:0] CMD_READ    = (QUAD != 0) ? 8'hEB : 8'h03;
    localparam logic [7:0] CMD_WRITE   = (QUAD != 0) ? 8'h38 : 8'h02;
    localparam logic [7:0] CMD_RST_EN  = 8'h66;
    localparam logic [7:0] CMD_RST     = 8'h99;
    localparam logic [6:0] ADDR_CLKS   = (QUAD != 0) ? 7'd6 : 7'd24;
    localparam logic [6:0] RD_WAIT     = (QUAD != 0) ? 7'd6 : 7'd0;
    localparam logic [6:0] CLKS_PER_B  = (QUAD != 0) ? 7'd2 : 7'd8;

    // Idle / serial-phase pin state: IO1 is an input, IO0/2/3 driven low.
    localparam logic [3:0] OE_SERIAL = 4'b1101;

    typedef enum logic [2:0] {
        S_POWERUP, S_IDLE, S_WSEL, S_START, S_SHIFT, S_END, S_GAP
    } state_t;

    typedef enum logic [1:0] { K_RST_EN, K_RST, K_ACCESS } kind_t;

    state_t      state;
    kind_t       kind;
    logic [63:0] shreg;          // outgoing stream, MSB first: cmd, addr, data
    logic [31:0] rx;             // incoming stream; first byte ends in rx[31:24]
    logic [6:0]  cyc;            // SCLK cycle within the burst
    logic [6:0]  n_addr, n_wait, n_data;
    logic        rd;             // data phase is an input phase
    logic        phase;          // 0: SCLK low, 1: SCLK high
    logic        is_write;
    logic [3:0]  pend_strb;      // byte lanes still to be written
    logic [23:0] addr_q;
    logic [31:0] wdata_q;
    logic [15:0] wait_cnt;

    assign busy = (state != S_IDLE);

    // ---- per-cycle phase decode ------------------------------------------------
    function automatic logic [1:0] cycle_kind(input logic [6:0] c);
        // 0 = serial out, 1 = quad out, 2 = turnaround/wait (released), 3 = input
        if (c < 7'd8)                         cycle_kind = 2'd0;
        else if (c < 7'd8 + n_addr)           cycle_kind = (QUAD != 0) ? 2'd1 : 2'd0;
        else if (c < 7'd8 + n_addr + n_wait)  cycle_kind = 2'd2;
        else if (rd)                          cycle_kind = 2'd3;
        else                                  cycle_kind = (QUAD != 0) ? 2'd1 : 2'd0;
    endfunction

    // Pin values for cycle c; `top` is the next 4 bits of the stream (MSB first).
    function automatic logic [7:0] drive(input logic [6:0] c, input logic [3:0] top);
        logic [1:0] k;
        k = cycle_kind(c);
        case (k)
            2'd0:    drive = {3'b000, top[3], OE_SERIAL};
            2'd1:    drive = {top, 4'b1111};
            2'd2:    drive = {4'b0000, 4'b0000};
            default: drive = (QUAD != 0) ? {4'b0000, 4'b0000}       // device drives IO[3:0]
                                         : {4'b0000, OE_SERIAL};    // device drives IO1
        endcase
    endfunction

    logic [1:0]  k_now;
    logic [63:0] shreg_next;
    logic [6:0]  total;
    assign k_now      = cycle_kind(cyc);
    assign shreg_next = (k_now == 2'd0) ? {shreg[62:0], 1'b0} :
                        (k_now == 2'd1) ? {shreg[59:0], 4'b0000} : shreg;
    assign total      = 7'd8 + n_addr + n_wait + n_data;

    // Lowest pending byte lane of a partial write.
    logic [1:0] lane;
    always_comb begin
        lane = 2'd0;
        for (int i = 3; i >= 0; i--) begin
            if (pend_strb[i]) lane = 2'(i);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_POWERUP;
            kind         <= K_RST_EN;
            wait_cnt     <= 16'(POWERUP_CYCLES);
            psram_cs_n   <= 1'b1;
            psram_sclk   <= 1'b0;
            psram_io_out <= 4'b0000;
            psram_io_oe  <= OE_SERIAL;   // SIO held low through power-up
            shreg        <= '0;
            rx           <= '0;
            rdata        <= '0;
            done         <= 1'b0;
            cyc          <= '0;
            n_addr       <= '0;
            n_wait       <= '0;
            n_data       <= '0;
            rd           <= 1'b0;
            phase        <= 1'b0;
            is_write     <= 1'b0;
            pend_strb    <= '0;
            addr_q       <= '0;
            wdata_q      <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                S_POWERUP: begin
                    if (wait_cnt != 16'd0) begin
                        wait_cnt <= wait_cnt - 16'd1;
                    end else begin
                        kind   <= K_RST_EN;
                        shreg  <= {CMD_RST_EN, 56'd0};
                        n_addr <= '0; n_wait <= '0; n_data <= '0; rd <= 1'b0;
                        state  <= S_START;
                    end
                end

                S_IDLE: begin
                    if (start) begin
                        kind    <= K_ACCESS;
                        addr_q  <= addr;
                        wdata_q <= wdata;
                        if (wstrb == 4'd0) begin
                            is_write <= 1'b0;
                            shreg    <= {CMD_READ, addr, 32'd0};
                            n_addr   <= ADDR_CLKS;
                            n_wait   <= RD_WAIT;
                            n_data   <= 7'(4 * CLKS_PER_B);
                            rd       <= 1'b1;
                            state    <= S_START;
                        end else begin
                            is_write  <= 1'b1;
                            pend_strb <= wstrb;
                            state     <= S_WSEL;
                        end
                    end
                end

                // Pick the next write burst: one full word, or one byte lane.
                S_WSEL: begin
                    n_addr <= ADDR_CLKS;
                    n_wait <= '0;
                    rd     <= 1'b0;
                    if (pend_strb == 4'b1111) begin
                        shreg     <= {CMD_WRITE, addr_q,
                                      wdata_q[7:0], wdata_q[15:8],
                                      wdata_q[23:16], wdata_q[31:24]};
                        n_data    <= 7'(4 * CLKS_PER_B);
                        pend_strb <= 4'd0;
                    end else begin
                        shreg     <= {CMD_WRITE, addr_q | {22'd0, lane},
                                      wdata_q[8*lane +: 8], 24'd0};
                        n_data    <= CLKS_PER_B;
                        pend_strb[lane] <= 1'b0;
                    end
                    state <= S_START;
                end

                S_START: begin
                    psram_cs_n                  <= 1'b0;
                    psram_sclk                  <= 1'b0;
                    {psram_io_out, psram_io_oe} <= drive(7'd0, shreg[63:60]);
                    cyc                         <= '0;
                    phase                       <= 1'b0;
                    state                       <= S_SHIFT;
                end

                S_SHIFT: begin
                    if (!phase) begin
                        psram_sclk <= 1'b1;           // device samples IO
                        phase      <= 1'b1;
                    end else begin
                        psram_sclk <= 1'b0;           // device shifts out next
                        phase      <= 1'b0;
                        if (k_now == 2'd3) begin
                            rx <= (QUAD != 0) ? {rx[27:0], psram_io_in} : {rx[30:0], psram_io_in[1]};
                        end
                        shreg <= shreg_next;
                        if (cyc == total - 7'd1) begin
                            state <= S_END;
                        end else begin
                            {psram_io_out, psram_io_oe} <= drive(cyc + 7'd1, shreg_next[63:60]);
                            cyc <= cyc + 7'd1;
                        end
                    end
                end

                S_END: begin
                    psram_cs_n   <= 1'b1;
                    psram_io_out <= 4'b0000;
                    psram_io_oe  <= OE_SERIAL;
                    wait_cnt     <= (kind == K_RST) ? 16'(TRST_CYCLES) : 16'(CS_HIGH_CYCLES);
                    state        <= S_GAP;
                end

                // CE# high gap (tCPH, or tRST after the reset command).
                S_GAP: begin
                    if (wait_cnt != 16'd0) begin
                        wait_cnt <= wait_cnt - 16'd1;
                    end else if (kind == K_RST_EN) begin
                        kind  <= K_RST;
                        shreg <= {CMD_RST, 56'd0};
                        state <= S_START;
                    end else if (kind == K_RST) begin
                        state <= S_IDLE;
                    end else if (is_write && pend_strb != 4'd0) begin
                        state <= S_WSEL;
                    end else begin
                        // rx = {b0, b1, b2, b3}; the word is little-endian.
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
