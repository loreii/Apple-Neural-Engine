module ane_soc #(
    parameter int NUM_TILES      = 4,
    parameter int UART_CLK_DIV   = 234,  // 234 for 27 MHz / 115200 baud; use 2 in fast simulation
    parameter int POWERUP_CYCLES = 7500, // external PSRAM power-up wait (150 us at 50 MHz)
    parameter int FEEDER_BEATS   = 512   // on-chip activation buffer depth (beats of 4 x fp16)
) (
    input  logic        clk,
    input  logic        rst_n,
    // External PSRAM (program data / stack). Quad-capable pin set, SPI mode used.
    output logic        psram_sclk,
    output logic        psram_cs_n,
    output logic [3:0]  psram_io_out,
    output logic [3:0]  psram_io_oe,
    input  logic [3:0]  psram_io_in,
    output logic        uart_tx,
    output logic        uart_byte_valid,
    output logic [7:0]  uart_byte_data,
    output logic        feeder_busy,
    output logic        feeder_done,
    output logic [15:0] tile0_result,
    output logic        cpu_trap
);

    // -------------------------------------------------------------------------
    // 1. PicoRV32 Native Memory Bus
    // -------------------------------------------------------------------------
    logic        mem_valid;
    /* verilator lint_off UNUSEDSIGNAL */
    logic        mem_instr;
    logic        mem_la_read;
    logic        mem_la_write;
    logic [31:0] mem_la_addr;
    logic [31:0] mem_la_wdata;
    logic [3:0]  mem_la_wstrb;
    logic        pcpi_valid;
    logic [31:0] pcpi_insn;
    logic [31:0] pcpi_rs1;
    logic [31:0] pcpi_rs2;
    logic [31:0] eoi;
    logic        trace_valid;
    logic [35:0] trace_data;
    logic [31:0] mem_addr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic        mem_ready;
    logic [31:0] mem_wdata;
    logic [3:0]  mem_wstrb;
    logic [31:0] mem_rdata;

    picorv32 #(
        .ENABLE_COUNTERS     (1'b0),
        .ENABLE_COUNTERS64   (1'b0),
        .ENABLE_REGS_16_31   (1'b1),
        .ENABLE_REGS_DUALPORT(1'b1),
        .TWO_STAGE_SHIFT     (1'b1),
        .BARREL_SHIFTER      (1'b0),
        .COMPRESSED_ISA      (1'b0),
        .CATCH_MISALIGN      (1'b0),
        .CATCH_ILLINSN       (1'b0),
        .ENABLE_PCPI         (1'b0),
        .ENABLE_MUL          (1'b0),
        .ENABLE_FAST_MUL     (1'b0),
        .ENABLE_DIV          (1'b0),
        .ENABLE_IRQ          (1'b0),
        .ENABLE_IRQ_QREGS    (1'b0),
        .PROGADDR_RESET      (32'h0000_0000),
        .STACKADDR           (32'h0000_1000)
    ) u_cpu (
        .clk         (clk),
        .resetn      (rst_n),
        .trap        (cpu_trap),
        .mem_valid   (mem_valid),
        .mem_instr   (mem_instr),
        .mem_ready   (mem_ready),
        .mem_addr    (mem_addr),
        .mem_wdata   (mem_wdata),
        .mem_wstrb   (mem_wstrb),
        .mem_rdata   (mem_rdata),
        .mem_la_read (mem_la_read),
        .mem_la_write(mem_la_write),
        .mem_la_addr (mem_la_addr),
        .mem_la_wdata(mem_la_wdata),
        .mem_la_wstrb(mem_la_wstrb),
        .pcpi_valid  (pcpi_valid),
        .pcpi_insn   (pcpi_insn),
        .pcpi_rs1    (pcpi_rs1),
        .pcpi_rs2    (pcpi_rs2),
        .pcpi_wr     (1'b0),
        .pcpi_rd     (32'd0),
        .pcpi_wait   (1'b0),
        .pcpi_ready  (1'b0),
        .irq         (32'd0),
        .eoi         (eoi),
        .trace_valid (trace_valid),
        .trace_data  (trace_data)
    );

    // -------------------------------------------------------------------------
    // 2. Address Decode
    // -------------------------------------------------------------------------
    logic is_prog, is_bram, is_feed, is_uart;
    logic is_rom, is_xram;
    logic bus_req, bus_we;

    assign is_prog = (mem_addr[31:28] == 4'h0);
    // 0x0000_0000..0x0000_03FF: on-chip firmware ROM (256 words)
    // 0x0000_0400..0x00FF_FFFF: external PSRAM (data + stack)
    assign is_rom  = is_prog && (mem_addr[27:10] == 18'd0);
    assign is_xram = is_prog && !is_rom;
    assign is_bram = (mem_addr[31:28] == 4'h1);
    assign is_feed = (mem_addr[31:28] == 4'h2);
    assign is_uart = (mem_addr[31:28] == 4'h3);

    assign bus_req = mem_valid && !mem_ready;
    assign bus_we  = bus_req && (|mem_wstrb);

    // -------------------------------------------------------------------------
    // 3a. Firmware ROM (0x0000_0000 .. 0x0000_03FF), read-only, on-chip logic
    // -------------------------------------------------------------------------
    logic [31:0] prog_rdata;

    ane_prog_mem u_prog_mem (
        .clk      (clk),
        .word_addr(mem_addr[9:2]),
        .rdata    (prog_rdata)
    );

    // -------------------------------------------------------------------------
    // 3b. External PSRAM (0x0000_0400 .. 0x00FF_FFFF), replaces on-chip RAM
    // -------------------------------------------------------------------------
    logic        xram_start, xram_pending, xram_done, xram_busy;
    logic [31:0] xram_rdata;

    assign xram_start = bus_req && is_xram && !xram_pending && !xram_busy;

    psram_ctrl #(
        .POWERUP_CYCLES(POWERUP_CYCLES)
    ) u_psram (
        .clk         (clk),
        .rst_n       (rst_n),
        .start       (xram_start),
        .addr        ({mem_addr[23:2], 2'b00}),
        .wstrb       (mem_wstrb),
        .wdata       (mem_wdata),
        .rdata       (xram_rdata),
        .done        (xram_done),
        .busy        (xram_busy),
        .psram_sclk  (psram_sclk),
        .psram_cs_n  (psram_cs_n),
        .psram_io_out(psram_io_out),
        .psram_io_oe (psram_io_oe),
        .psram_io_in (psram_io_in)
    );

    // -------------------------------------------------------------------------
    // 4. Feeder + 4-Tile `mac_engine` Neural Unit (0x1000_0000 & 0x2000_0000)
    // -------------------------------------------------------------------------
    logic        len_we;
    logic        start_pulse;
    logic [NUM_TILES-1:0] weight_we;
    logic [11:0] len_elems_out;
    logic [15:0] tile_result [0:NUM_TILES-1];
    logic [15:0] tile_weight [0:NUM_TILES-1];

    assign len_we      = bus_we && is_feed && (mem_addr[7:2] == 6'h00);
    assign start_pulse = bus_we && is_feed && (mem_addr[7:2] == 6'h01) && mem_wdata[0];

    always_comb begin
        for (int t = 0; t < NUM_TILES; t++) begin
            weight_we[t] = bus_we && is_feed && (mem_addr[7:2] == (6'h08 + 6'(t)));
        end
    end

    ane_feeder #(
        .NUM_TILES (NUM_TILES),
        .BRAM_BEATS(FEEDER_BEATS)
    ) u_feeder (
        .clk          (clk),
        .rst_n        (rst_n),
        .bram_we      (bus_we && is_bram),
        .bram_waddr   (mem_addr[12:2]),
        .bram_wdata   (mem_wdata[15:0]),
        .len_we       (len_we),
        .len_wdata    (mem_wdata[11:0]),
        .start_pulse  (start_pulse),
        .weight_we    (weight_we),
        .weight_wdata (mem_wdata[15:0]),
        .len_elems_out(len_elems_out),
        .busy         (feeder_busy),
        .done_latched (feeder_done),
        .tile_result  (tile_result),
        .tile_weight  (tile_weight)
    );

    assign tile0_result = tile_result[0];

    // -------------------------------------------------------------------------
    // 5. UART TX (0x3000_0000)
    // -------------------------------------------------------------------------
    logic uart_tx_start;
    logic uart_tx_busy;

    assign uart_tx_start = bus_we && is_uart && (mem_addr[3:2] == 2'd0);

    ane_uart_tx #(
        .CLK_DIV(UART_CLK_DIV)
    ) u_uart_tx (
        .clk            (clk),
        .rst_n          (rst_n),
        .tx_start       (uart_tx_start),
        .tx_data        (mem_wdata[7:0]),
        .tx_pin         (uart_tx),
        .tx_busy        (uart_tx_busy),
        .tx_byte_valid  (uart_byte_valid),
        .tx_byte_latched(uart_byte_data)
    );

    // -------------------------------------------------------------------------
    // 6. Bus Read Mux & Acknowledge
    //    On-chip targets: 1-cycle acknowledge (unchanged).
    //    External PSRAM: acknowledge when the controller reports done.
    // -------------------------------------------------------------------------
    logic        prog_read_q;
    logic        xram_read_q;
    logic [31:0] mmio_rdata_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_ready    <= 1'b0;
            prog_read_q  <= 1'b0;
            xram_read_q  <= 1'b0;
            xram_pending <= 1'b0;
            mmio_rdata_q <= 32'd0;
        end else begin
            mem_ready <= 1'b0;
            if (xram_start) begin
                xram_pending <= 1'b1;
            end
            if (xram_pending && xram_done) begin
                xram_pending <= 1'b0;
                mem_ready    <= 1'b1;
                prog_read_q  <= 1'b0;
                xram_read_q  <= 1'b1;
            end else if (bus_req && !is_xram) begin
                mem_ready   <= 1'b1;
                xram_read_q <= 1'b0;
                prog_read_q <= is_rom;
                if (is_feed) begin
                    mmio_rdata_q <= 32'd0;
                    if (mem_addr[7:2] == 6'h00) begin
                        mmio_rdata_q <= {20'd0, len_elems_out};
                    end else if (mem_addr[7:2] == 6'h02) begin
                        mmio_rdata_q <= {16'd0, 8'(NUM_TILES), 6'd0, feeder_busy, feeder_done};
                    end else begin
                        for (int t = 0; t < NUM_TILES; t++) begin
                            if (mem_addr[7:2] == (6'h04 + 6'(t))) begin
                                mmio_rdata_q <= {16'd0, tile_result[t]};
                            end else if (mem_addr[7:2] == (6'h08 + 6'(t))) begin
                                mmio_rdata_q <= {16'd0, tile_weight[t]};
                            end
                        end
                    end
                end else if (is_uart) begin
                    if (mem_addr[3:2] == 2'd1) begin
                        mmio_rdata_q <= {31'd0, uart_tx_busy};
                    end else begin
                        mmio_rdata_q <= 32'd0;
                    end
                end else begin
                    mmio_rdata_q <= 32'd0;
                end
            end
        end
    end

    assign mem_rdata = xram_read_q ? xram_rdata :
                       prog_read_q ? prog_rdata : mmio_rdata_q;

endmodule
