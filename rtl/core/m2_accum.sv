// Exact fixed-point accumulator (sign + ACC_W-1 bits, units of 2^-GRID).
// A running sum reaching +/-2^(ACC_W-1) sticks at +/-Inf. M2: ACC_W = 32.
module m2_accum #(
    parameter int ACC_W = 32
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    valid,
    input  logic                    first,          // 1 on first beat: load bias before lanes 0..3
    input  logic signed [ACC_W+1:0] bias_units,
    input  logic                    bias_inf,
    input  logic                    bias_inf_neg,
    input  logic signed [ACC_W+1:0] p [4],          // 4 fixed-point lane products
    input  logic [3:0]              inf,
    input  logic [3:0]              inf_neg,
    output logic signed [ACC_W-1:0] acc,            // |acc| < 2^(ACC_W-1)
    output logic [1:0]              st              // 0=FIN, 1=+INF, 2=-INF, 3=ZERO
);
    localparam logic signed [ACC_W+2:0] LIMIT = (ACC_W+3)'(1) <<< (ACC_W - 1);

    // Internal wires go below `);` and above `endmodule`
    logic signed [ACC_W-1:0] next_acc, cur_acc;
    logic [1:0]              next_st, cur_st;
    logic signed [ACC_W+1:0] item_p;
    logic                    item_inf, item_neg;
    logic signed [ACC_W+2:0] sum;

    // Micro-Step 1: Combinational next-state logic (`next_acc`, `next_st`)
    always_comb begin
        cur_acc  = first ? '0   : acc;
        cur_st   = first ? 2'd0 : st;
        item_p   = '0;
        item_inf = 1'b0;
        item_neg = 1'b0;
        sum      = '0;

        for (int s = 0; s < 5; s++) begin
            if (s == 0) begin
                item_p   = bias_units;
                item_inf = bias_inf;
                item_neg = bias_inf_neg;
            end else begin
                item_p   = p[s - 1];
                item_inf = inf[s - 1];
                item_neg = inf_neg[s - 1];
            end

            // Step 0 runs only on `first` beat; Steps 1..4 (lanes 0..3) always run
            if ((s > 0) || first) begin
                if (cur_st == 2'd0) begin
                    if (item_inf) begin
                        cur_st = item_neg ? 2'd2 : 2'd1;
                    end else begin
                        sum = (ACC_W+3)'(cur_acc) + (ACC_W+3)'(item_p);
                        if (sum >= LIMIT) begin
                            cur_st = 2'd1;             // >= +2^(ACC_W-1) units -> +INF
                        end else if (sum <= -LIMIT) begin
                            cur_st = 2'd2;             // <= -2^(ACC_W-1) units -> -INF
                        end else begin
                            cur_acc = sum[ACC_W-1:0];
                        end
                    end
                end else if (item_inf) begin
                    // Already infinite: opposite-sign Inf locks state to sticky ZERO (+0)
                    if (((cur_st == 2'd1) && item_neg) || ((cur_st == 2'd2) && !item_neg)) begin
                        cur_st = 2'd3;
                    end
                end
            end
        end

        next_acc = cur_acc;
        next_st  = cur_st;
    end

    // Micro-Step 2: Clocked register update
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc <= '0;
            st  <= 2'd0;
        end else if (valid) begin
            acc <= next_acc;
            st  <= next_st;
        end
    end

endmodule
