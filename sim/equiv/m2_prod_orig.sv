module m2_prod_orig (
    input  logic [15:0]        x,
    input  logic [15:0]        w,
    output logic signed [33:0] p,
    output logic               inf,
    output logic               inf_neg
);

    logic              sign_x, sign_w;
    logic [4:0]        exponent_x, exponent_w;
    logic [9:0]        frac_x, frac_w;
    logic [10:0]       sig_x, sig_w;
    logic signed [6:0] eff_ex, eff_ew;
    logic              prod_sign;
    logic              x_is_zero, w_is_zero;
    logic              x_is_inf, w_is_inf;


    logic [21:0] raw_prod;
    logic[47:0] prod_48;
    logic signed [6:0] r;

    logic [47:0] u;
    
    logic [32:0] u_clamped;
    logic signed [33:0] p_mag;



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

    // Micro-Step 3: Multiply sig_x * sig_w, compute r = 34 - eff_ex - eff_ew, and shift/round into u
assign raw_prod = sig_x * sig_w;
assign prod_48 = {26'd0,raw_prod};
assign r = 7'sd34 - eff_ex - eff_ew;

always_comb begin
    if(x_is_zero|| w_is_zero || inf || r>7'sd20) begin
        u = 48'd0;
    end
    else if(r>7'sd0) begin
        u = (prod_48 + (48'd1 << 5'(r - 7'sd1))) >> 5'(r);
    end
    else begin
        u = prod_48 << 5'(-r);
    end


    
    u_clamped = (u>48'h1_0000_0000) ? 33'h1_0000_0000 : u[32:0];

     p_mag = $signed({1'b0,u_clamped});

    if(inf == 1'b1)begin
         p = 34'sd0;
    end
    else if (prod_sign == 1'b1) begin
         p = -p_mag;
    end
    else begin
        p = p_mag;
    end


end

endmodule
