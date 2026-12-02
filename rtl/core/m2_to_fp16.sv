// Fixed-point accumulator (units of 2^-GRID) -> fp16, ties away from zero.
// fp16 denormal outputs are kept; a result reaching 2^15 becomes +/-Inf.
// Defaults (GRID = 16, ACC_W = 32) reproduce the measured Apple M2 exactly.
module m2_to_fp16 #(
    parameter int GRID  = 16,
    parameter int ACC_W = 32
) (
    input  logic signed [ACC_W-1:0] acc,
    input  logic [1:0]              st,   // 0=FIN, 1=+INF, 2=-INF, 3=ZERO
    output logic [15:0]             y
);
    // Micro-Step 1: Extract sign, unsigned magnitude `mag`, and highest 1-bit index `msb`
    logic              sign;
    logic [ACC_W-1:0]  mag;
    logic [6:0]        msb;
    logic signed [7:0] sh;
    logic [11:0]       rounded;
    logic signed [7:0] exp_v;          // biased fp16 exponent, before range checks
    logic [9:0]        frac_out;
    logic [9:0]        denorm_frac;

    assign sign = acc[ACC_W-1];
    assign mag  = (sign == 1'b1) ? ACC_W'(-acc) : ACC_W'(acc);

    always_comb begin
        msb = 7'd0;
        for (int i = 0; i < ACC_W; i++) begin
            if (mag[i] == 1'b1) begin
                msb = 7'(i);
            end
        end
        sh = $signed({1'b0, msb}) - 8'sd10;

        if (sh > 8'sd0) begin
            rounded = 12'(({1'b0, mag} + ((ACC_W+1)'(1) << 6'(sh - 8'sd1))) >> 6'(sh));
        end else begin
            rounded = 12'({1'b0, mag} << 4'(-sh));
        end

        // value = mag * 2^-GRID; the leading 1 at bit `msb` has weight 2^(msb-GRID),
        // so the biased exponent is msb - GRID + 15 (one more on a rounding carry).
        if (rounded[11] == 1'b1) begin
            exp_v    = $signed({1'b0, msb}) - 8'(GRID) + 8'sd16;
            frac_out = rounded[10:1];
        end else begin
            exp_v    = $signed({1'b0, msb}) - 8'(GRID) + 8'sd15;
            frac_out = rounded[9:0];
        end

        // fp16 denormal range (exponent field 0): exact, mag << (24 - GRID)
        denorm_frac = 10'(mag << (24 - GRID));

        if (st == 2'd1) begin
            y = 16'h7C00;                                   // +Inf
        end else if (st == 2'd2) begin
            y = 16'hFC00;                                   // -Inf
        end else if ((st == 2'd3) || (acc == '0)) begin
            y = 16'h0000;
        end else if ($signed({1'b0, msb}) < 8'(GRID - 14)) begin
            y = {sign, 5'd0, denorm_frac};
        end else if (exp_v >= 8'sd30) begin
            y = sign ? 16'hFC00 : 16'h7C00;                 // reaching 2^15 -> Inf
        end else begin
            y = {sign, exp_v[4:0], frac_out};
        end
    end

endmodule
