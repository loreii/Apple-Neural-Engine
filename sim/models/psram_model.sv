// Behavioral model of an APS6404L-class QSPI PSRAM in SPI mode (QE=0). Sim only.
//
// Commands (datasheet rev 3.6, table 8.5):
//   'h03 Read        cmd S, addr S (24 clk), data out S on SIO1
//   'h02 Write       cmd S, addr S (24 clk), data in  S on SIO0
//   'hEB Quad Read   cmd S, addr Q (6 clk), 6 wait clk, data out Q
//   'h38 Quad Write  cmd S, addr Q (6 clk), data in Q
//   'h66 / 'h99      Reset-Enable then Reset (consecutive CE# windows)
// Mode 0: inputs sampled on SCLK rising, outputs change on SCLK falling.
//
// Checked and counted as errors (tests assert errors == 0):
//   * any read/write before the reset sequence has completed
//   * unsupported command, CE# raised mid-header
//   * contention: the controller driving a line the device is driving
//   * the controller not driving a line it must drive (cmd/addr/write data)
//   * out-of-range address
/* verilator lint_off BLKSEQ */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off SYNCASYNCNET */
module psram_model #(
    parameter int MEM_BYTES = 65536
) (
    input  logic        sclk,
    input  logic        cs_n,
    input  logic [3:0]  sio_m,        // value the controller drives
    input  logic [3:0]  oe_m,         // controller output enables
    output logic [3:0]  sio_d,        // value the device drives
    output logic [3:0]  oe_d,         // device output enables
    output logic        reset_done,
    output logic [31:0] n_bursts,     // completed read/write bursts
    output logic [31:0] n_bytes_written,
    output logic [31:0] n_bytes_read,
    output logic [31:0] errors
);
    logic [7:0]  mem [0:MEM_BYTES-1];
    logic [7:0]  cmd;
    logic [23:0] addr;
    logic [7:0]  wbyte;
    int          cnt;            // SCLK rising edges in this CE# window
    logic        rsten;          // previous window was Reset-Enable
    logic [31:0] err_rx, err_tx;
    logic [3:0]  sio_q;
    logic [3:0]  oe_q;

    function automatic bit is_quad(input logic [7:0] c);
        is_quad = (c == 8'hEB) || (c == 8'h38);
    endfunction
    function automatic bit is_access(input logic [7:0] c);
        is_access = (c == 8'h03) || (c == 8'h02) || (c == 8'hEB) || (c == 8'h38);
    endfunction
    // first data clock index for this command
    function automatic int data_start(input logic [7:0] c);
        case (c)
            8'hEB:   data_start = 8 + 6 + 6;
            8'h38:   data_start = 8 + 6;
            default: data_start = 8 + 24;
        endcase
    endfunction

    assign sio_d  = sio_q;
    assign oe_d   = cs_n ? 4'b0000 : oe_q;
    assign errors = err_rx + err_tx;

    initial begin
        for (int i = 0; i < MEM_BYTES; i++) mem[i] = 8'h00;
        n_bursts = 0; n_bytes_written = 0; n_bytes_read = 0;
        err_rx = 0; err_tx = 0; reset_done = 0; rsten = 0;
        cnt = 0; cmd = 0; addr = 0; wbyte = 0; sio_q = 0; oe_q = 0;
    end

    // CE# high acts as an asynchronous reset of the receive state.
    always @(posedge sclk or posedge cs_n) begin
        if (cs_n) begin
            if (cnt != 0) begin
                if (cnt < 8 || (is_access(cmd) && cnt < data_start(cmd))) begin
                    $display("[psram_model] ERROR: CE# raised after %0d clocks (cmd %02x)", cnt, cmd);
                    err_rx = err_rx + 1;
                end else if (cmd == 8'h66) begin
                    rsten = 1;
                end else if (cmd == 8'h99) begin
                    if (rsten) reset_done = 1;
                    else begin
                        $display("[psram_model] ERROR: Reset 'h99 without Reset-Enable");
                        err_rx = err_rx + 1;
                    end
                    rsten = 0;
                end else begin
                    rsten = 0;
                    if (is_access(cmd)) n_bursts = n_bursts + 1;
                end
            end
            cnt = 0;
        end else begin
            int c;
            c = cnt;
            if (c < 8) begin
                if (!oe_m[0]) begin
                    $display("[psram_model] ERROR: SIO0 not driven during command");
                    err_rx = err_rx + 1;
                end
                cmd = {cmd[6:0], sio_m[0]};
            end else begin
                if (c == 8) begin
                    if (!is_access(cmd) && cmd != 8'h66 && cmd != 8'h99) begin
                        $display("[psram_model] ERROR: unsupported command 0x%02x", cmd);
                        err_rx = err_rx + 1;
                    end else if (is_access(cmd) && !reset_done) begin
                        $display("[psram_model] ERROR: command 0x%02x before reset sequence", cmd);
                        err_rx = err_rx + 1;
                    end
                end
                if (is_quad(cmd)) begin
                    if (c < 14) begin
                        if (oe_m != 4'b1111) begin
                            $display("[psram_model] ERROR: quad address not driven on all lines");
                            err_rx = err_rx + 1;
                        end
                        addr = {addr[19:0], sio_m};
                    end else if (cmd == 8'h38) begin
                        if (oe_m != 4'b1111) begin
                            $display("[psram_model] ERROR: quad write data not driven on all lines");
                            err_rx = err_rx + 1;
                        end
                        wbyte = {wbyte[3:0], sio_m};
                        if (((c - 14) % 2) == 1) begin
                            if (addr >= MEM_BYTES) begin
                                $display("[psram_model] ERROR: write address 0x%06x out of range", addr);
                                err_rx = err_rx + 1;
                            end else mem[addr] = wbyte;
                            addr = addr + 1;
                            n_bytes_written = n_bytes_written + 1;
                        end
                    end
                end else if (c < 32) begin
                    if (!oe_m[0]) begin
                        $display("[psram_model] ERROR: SIO0 not driven during address");
                        err_rx = err_rx + 1;
                    end
                    addr = {addr[22:0], sio_m[0]};
                end else if (cmd == 8'h02) begin
                    wbyte = {wbyte[6:0], sio_m[0]};
                    if (((c - 32) % 8) == 7) begin
                        if (addr >= MEM_BYTES) begin
                            $display("[psram_model] ERROR: write address 0x%06x out of range", addr);
                            err_rx = err_rx + 1;
                        end else mem[addr] = wbyte;
                        addr = addr + 1;
                        n_bytes_written = n_bytes_written + 1;
                    end
                end
            end
            cnt = cnt + 1;
        end
    end

    // Read data: driven after the falling edge that follows the last header clock.
    always @(negedge sclk) begin
        if (!cs_n && (cmd == 8'h03 || cmd == 8'hEB) && cnt >= data_start(cmd)) begin
            int          idx;
            logic [23:0] a;
            idx = cnt - data_start(cmd);
            if (cmd == 8'hEB) begin
                a = addr + (idx / 2);
                oe_q = 4'b1111;
                if (a >= MEM_BYTES) begin
                    $display("[psram_model] ERROR: read address 0x%06x out of range", a);
                    err_tx = err_tx + 1;
                end else sio_q = (idx % 2 == 0) ? mem[a][7:4] : mem[a][3:0];
                if ((idx % 2) == 1) n_bytes_read = n_bytes_read + 1;
            end else begin
                a = addr + (idx / 8);
                oe_q = 4'b0010;
                if (a >= MEM_BYTES) begin
                    $display("[psram_model] ERROR: read address 0x%06x out of range", a);
                    err_tx = err_tx + 1;
                end else sio_q = {2'b00, mem[a][7 - (idx % 8)], 1'b0};
                if ((idx % 8) == 7) n_bytes_read = n_bytes_read + 1;
            end
        end else if (!cs_n) begin
            oe_q = 4'b0000;
        end
    end

    // Contention: both sides driving the same line while CE# is low.
    always @(posedge sclk) begin
        if (!cs_n && ((oe_m & oe_d) != 4'b0000)) begin
            $display("[psram_model] ERROR: bus contention, controller oe=%b device oe=%b", oe_m, oe_d);
            err_tx = err_tx + 1;
        end
    end

    always @(posedge cs_n) oe_q = 4'b0000;
endmodule
/* verilator lint_on SYNCASYNCNET */
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
/* verilator lint_on BLKSEQ */
