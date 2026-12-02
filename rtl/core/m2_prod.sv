// fp16 x fp16 product rounded onto the fixed-point accumulator grid.
//   GRID  : grid step is 2^-GRID (M2 measured: 16). Supported 16..24.
//   ACC_W : accumulator width; products are clamped at 2^ACC_W units, which
//           always saturates the accumulator (limit 2^(ACC_W-1)). M2: 32.
// Defaults reproduce the measured Apple M2 MAC bit-exactly.
module m2_prod #(
    parameter int GRID  = 16,
    parameter int ACC_W = 32
) (
    input  logic [15:0]           x,
    input  logic [15:0]           w,
    output logic signed [ACC_W+1:0] p,
    output logic                  inf,
    output logic                  inf_neg
);
    localparam int U_W   = 32 + GRID;    // holds sig product << (GRID + 10)
    localparam int R_TOP = 50 - GRID;    // r = R_TOP - eff_ex - eff_ew

    logic              sign_x, sign_w;
    logic [4:0]        exponent_x, exponent_w;
    logic [9:0]        frac_x, frac_w;
    logic [10:0]       sig_x, sig_w;
    logic signed [6:0] eff_ex, eff_ew;
    logic              prod_sign;
    logic              x_is_zero, w_is_zero;
    logic              x_is_inf, w_is_inf;


    logic [21:0]        raw_prod;
    logic [U_W-1:0]     prod_w;
    logic signed [7:0]  r;

    logic [U_W-1:0]     u;

    logic [ACC_W:0]       u_clamped;
    logic signed [ACC_W+1:0] p_mag;



    // Micro-Step 1: Unpack x and w (sign, exp, frac), prod_sign, zero & inf flags
    assign sign_w = w[15];
    assign sign_x = x[15];

    assign exponent_x = x[14:10];
    assign exponent_w = w[14:10];

    assign frac_x = x[9:0];
    assign frac_w = w[9:0];

    assign prod_sign = sign_x ^ sign_w;

    assign x_is_zero = (exponent_x == 5'd0) && (frac_x == 10'd0) ? 1'b1 : 1'b0;
    assign w_is_zero = (exponent_w == 5'd0) && (frac_w == 10'd0) ? 1'b1 : 1'b0;

    assign x_is_inf = (exponent_x == 5'd31) ? 1'b1 : 1'b0;
    assign w_is_inf = (exponent_w == 5'd31) ? 1'b1 : 1'b0;

    // Micro-Step 2: Unpack sig/eff_e for x and w independently, plus drive inf/inf_neg
    always_comb begin
   
        if (exponent_x == 5'd0) begin
            sig_x  = {1'b0, frac_x};
            eff_ex = 7'sd1;
        end else begin
            sig_x  = {1'b1, frac_x};
            eff_ex = $signed({2'b00, exponent_x});
        end

 
        if (exponent_w == 5'd0) begin
            sig_w  = {1'b0, frac_w};
            eff_ew = 7'sd1;
        end else begin
            sig_w  = {1'b1, frac_w};
            eff_ew = $signed({2'b00, exponent_w});
        end


        inf     = 1'b0;
        inf_neg = 1'b0;
        if ((x_is_inf || w_is_inf) && !x_is_zero && !w_is_zero) begin
            inf     = 1'b1;
            inf_neg = prod_sign;
        end
    end

    // Micro-Step 3: Multiply sig_x * sig_w, compute r = (50 - GRID) - eff_ex - eff_ew,
    // and shift/round into u. Products needing a right shift > 20 are dropped (M2).
    assign raw_prod = sig_x * sig_w;
    assign prod_w   = U_W'(raw_prod);
    assign r        = 8'(R_TOP) - 8'(eff_ex) - 8'(eff_ew);

    always_comb begin
        if (x_is_zero || w_is_zero || inf || r > 8'sd20) begin
            u = '0;
        end else if (r > 8'sd0) begin
            u = (prod_w + (U_W'(1) << 5'(r - 8'sd1))) >> 5'(r);
        end else begin
            u = prod_w << 6'(-r);
        end

        // Anything at or above 2^ACC_W saturates the accumulator; clamp there.
        u_clamped = (u > (U_W'(1) << ACC_W)) ? ((ACC_W+1)'(1) << ACC_W) : u[ACC_W:0];

        p_mag = $signed({1'b0, u_clamped});

        if (inf == 1'b1) begin
            p = '0;
        end else if (prod_sign == 1'b1) begin
            p = -p_mag;
        end else begin
            p = p_mag;
        end
    end


endmodule
