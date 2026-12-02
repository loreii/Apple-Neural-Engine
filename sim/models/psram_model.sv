// Behavioral model of an SPI-mode PSRAM (APS6404L-class). Simulation only.
//
// Supports 0x02 WRITE and 0x03 READ with 24-bit addresses and burst
// auto-increment. Mode 0: samples MOSI on SCLK rising edges, shifts MISO out
// on falling edges. Protocol errors are counted (and printed) rather than
// silently accepted, so tests can assert `errors == 0`.
/* verilator lint_off BLKSEQ */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off SYNCASYNCNET */
module psram_model #(
    parameter int MEM_BYTES = 65536
) (
    input  logic        sclk,
    input  logic        cs_n,
    input  logic        mosi,
    output logic        miso,
    output logic [31:0] n_bursts,
    output logic [31:0] n_bytes_written,
    output logic [31:0] n_bytes_read,
    output logic [31:0] errors
);
    logic [7:0]  mem [0:MEM_BYTES-1];
    logic [7:0]  cmd;
    logic [23:0] addr;
    logic [7:0]  wbyte;
    int          cnt;          // bits received in the current CS# window
    logic        miso_q;
    logic [31:0] err_rx, err_tx;

    assign miso   = cs_n ? 1'b0 : miso_q;
    assign errors = err_rx + err_tx;

    initial begin
        for (int i = 0; i < MEM_BYTES; i++) mem[i] = 8'h00;
        n_bursts = 0; n_bytes_written = 0; n_bytes_read = 0;
        err_rx = 0; err_tx = 0;
        cnt = 0; cmd = 0; addr = 0; wbyte = 0; miso_q = 0;
    end

    // CS# high acts as an asynchronous reset of the receive state.
    always @(posedge sclk or posedge cs_n) begin
        if (cs_n) begin
            if (cnt != 0 && cnt < 32) begin
                $display("[psram_model] ERROR: CS# raised after %0d bits (incomplete header)", cnt);
                err_rx = err_rx + 1;
            end
            if (cnt >= 32) n_bursts = n_bursts + 1;
            cnt = 0;
        end else begin
            if (cnt < 8) begin
                cmd = {cmd[6:0], mosi};
            end else if (cnt < 32) begin
                addr = {addr[22:0], mosi};
            end else if (cmd == 8'h02) begin
                wbyte = {wbyte[6:0], mosi};
                if (((cnt - 32) % 8) == 7) begin
                    if (addr >= MEM_BYTES) begin
                        $display("[psram_model] ERROR: write address 0x%06x out of range", addr);
                        err_rx = err_rx + 1;
                    end else begin
                        mem[addr] = wbyte;
                    end
                    addr = addr + 1;
                    n_bytes_written = n_bytes_written + 1;
                end
            end
            cnt = cnt + 1;
            if (cnt == 8 && cmd != 8'h02 && cmd != 8'h03) begin
                $display("[psram_model] ERROR: unsupported command 0x%02x", cmd);
                err_rx = err_rx + 1;
            end
        end
    end

    // First read data bit is driven after the falling edge that follows the
    // last address bit; one new bit per falling edge after that.
    always @(negedge sclk) begin
        if (!cs_n && cmd == 8'h03 && cnt >= 32) begin
            int          idx;
            logic [23:0] a;
            idx = cnt - 32;
            a   = addr + (idx / 8);
            if (a >= MEM_BYTES) begin
                $display("[psram_model] ERROR: read address 0x%06x out of range", a);
                err_tx = err_tx + 1;
                miso_q = 1'b0;
            end else begin
                miso_q = mem[a][7 - (idx % 8)];
            end
            if ((idx % 8) == 7) n_bytes_read = n_bytes_read + 1;
        end
    end
endmodule
/* verilator lint_on SYNCASYNCNET */
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
/* verilator lint_on BLKSEQ */
