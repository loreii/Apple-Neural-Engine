// Testbench top: ane_soc with the external PSRAM behavioral model attached.
// Keeps the original ane_soc port names so the existing SoC test still applies.
module ane_soc_tb #(
    parameter int NUM_TILES      = 4,
    parameter int UART_CLK_DIV   = 234,
    parameter int POWERUP_CYCLES = 7500
) (
    input  logic        clk,
    input  logic        rst_n,
    output logic        uart_tx,
    output logic        uart_byte_valid,
    output logic [7:0]  uart_byte_data,
    output logic        feeder_busy,
    output logic        feeder_done,
    output logic [15:0] tile0_result,
    output logic        cpu_trap,
    output logic        psram_cs_n,
    output logic [31:0] psram_bursts,
    output logic [31:0] psram_bytes_written,
    output logic [31:0] psram_bytes_read,
    output logic [31:0] psram_errors
);
    logic       psram_sclk;
    logic       psram_reset_done;
    logic [3:0] io_out, io_oe, io_in, sio_d, oe_d;

    ane_soc #(
        .NUM_TILES(NUM_TILES), .UART_CLK_DIV(UART_CLK_DIV),
        .POWERUP_CYCLES(POWERUP_CYCLES)
    ) u_soc (
        .clk(clk), .rst_n(rst_n),
        .psram_sclk(psram_sclk), .psram_cs_n(psram_cs_n),
        .psram_io_out(io_out), .psram_io_oe(io_oe), .psram_io_in(io_in),
        .uart_tx(uart_tx), .uart_byte_valid(uart_byte_valid),
        .uart_byte_data(uart_byte_data), .feeder_busy(feeder_busy),
        .feeder_done(feeder_done), .tile0_result(tile0_result),
        .cpu_trap(cpu_trap)
    );

    psram_model u_mem (
        .sclk(psram_sclk), .cs_n(psram_cs_n), .sio_m(io_out), .oe_m(io_oe),
        .sio_d(sio_d), .oe_d(oe_d), .reset_done(psram_reset_done),
        .n_bursts(psram_bursts), .n_bytes_written(psram_bytes_written),
        .n_bytes_read(psram_bytes_read), .errors(psram_errors)
    );

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_reset_done;
    /* verilator lint_on UNUSEDSIGNAL */
    assign unused_reset_done = psram_reset_done;

    assign io_in = (oe_d & sio_d) | (~oe_d & io_oe & io_out);
endmodule
