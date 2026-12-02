module m2_to_fp16_orig (
    input  logic signed [31:0] acc,
    input  logic [1:0]         st,   // 0=FIN, 1=+INF, 2=-INF, 3=ZERO
    output logic [15:0]        y

);

    // Micro-Step 1: Extract sign, unsigned magnitude `mag`, and highest 1-bit index `msb`
    logic sign;
    logic [31:0] mag;
    logic [4:0] msb;
    logic signed [5:0] sh;
    logic [11:0] rounded;
    logic [4:0] exp_out;
    logic [9:0] frac_out;
    
    assign sign = acc[31];
    assign mag = (sign == 1'b1) ? 32'(-acc) : 32'(acc);

    always_comb begin
        msb = 5'd0;
        for(int i = 0;i<32;i++)begin
            if(mag[i] == 1'b1) begin
                msb = 5'(i);
            end
        end
        sh = $signed({1'b0,msb}) - 6'sd10;

        if(sh > 6'sd0)begin
            rounded = 12'(({1'b0, mag} + (33'd1 << 5'(sh - 6'sd1))) >> 5'(sh));
        end
        else
        rounded = 12'({1'b0, mag} << 4'(-sh));
        //check carry bit
        if(rounded[11] == 1'b1)begin
            exp_out = msb;
            frac_out = rounded[10:1];

        end 
        else begin
        exp_out = msb - 5'd1; 
        frac_out = rounded[9:0];
        end

        if(st == 2'd1) begin
            y = 16'h7c00; // +Inf in fp16 (0_11111_0000000000)
        end else if(st == 2'd2) begin
            y = 16'hFC00; // -Inf in fp16 (1_11111_0000000000)
        end else if ((st == 2'd3) || (acc == 32'sd0)) begin
            y = 16'h0000;
        end else if (msb < 5'd2) begin
            y = {sign, 5'd0, mag[1:0], 8'd0};
        end else if (exp_out >= 5'd30) begin
            y = sign ? 16'hFC00 : 16'h7C00;
        end else begin
            y = {sign, exp_out, frac_out};
        end
    end


endmodule
