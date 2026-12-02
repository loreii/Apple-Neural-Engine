// Testbench top: psram_ctrl wired to the PSRAM behavioral model.
module psram_ctrl_tb #(
    parameter int POWERUP_CYCLES = 16
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,
    input  logic [23:0] addr,
    input  logic [3:0]  wstrb,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic        done,
    output logic        busy,
    output logic        psram_sclk,
    output logic        psram_cs_n,
    output logic [31:0] n_bursts,
    output logic [31:0] n_bytes_written,
    output logic [31:0] n_bytes_read,
    output logic [31:0] errors
);
    /* verilator lint_off UNUSEDSIGNAL */  // io_out[1] is MISO, never driven
    logic [3:0] io_out, io_oe;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [3:0] io_in;
    logic       miso;

    psram_ctrl #(.POWERUP_CYCLES(POWERUP_CYCLES)) u_ctrl (
        .clk(clk), .rst_n(rst_n), .start(start), .addr(addr), .wstrb(wstrb),
        .wdata(wdata), .rdata(rdata), .done(done), .busy(busy),
        .psram_sclk(psram_sclk), .psram_cs_n(psram_cs_n),
        .psram_io_out(io_out), .psram_io_oe(io_oe), .psram_io_in(io_in)
    );

    psram_model u_mem (
        .sclk(psram_sclk), .cs_n(psram_cs_n), .mosi(io_out[0]), .miso(miso),
        .n_bursts(n_bursts), .n_bytes_written(n_bytes_written),
        .n_bytes_read(n_bytes_read), .errors(errors)
    );

    // Pads: driven pins loop back, io1 comes from the device.
    assign io_in = {io_out[3:2], miso, io_out[0]} & {io_oe[3:2], 1'b1, io_oe[0]};
endmodule
