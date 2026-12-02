// Exhaustive equivalence harnesses: parameterized M2 blocks at their defaults
// (GRID = 16, ACC_W = 32) vs the original fixed-width versions.
module prod_equiv (
    input  logic [15:0]        x,
    input  logic [15:0]        w,
    output logic signed [33:0] p_new,  p_orig,
    output logic               inf_new, inf_orig,
    output logic               neg_new, neg_orig
);
    m2_prod      u_new  (.x(x), .w(w), .p(p_new),  .inf(inf_new),  .inf_neg(neg_new));
    m2_prod_orig u_orig (.x(x), .w(w), .p(p_orig), .inf(inf_orig), .inf_neg(neg_orig));
endmodule

module conv_equiv (
    input  logic signed [31:0] acc,
    input  logic [1:0]         st,
    output logic [15:0]        y_new, y_orig
);
    m2_to_fp16      u_new  (.acc(acc), .st(st), .y(y_new));
    m2_to_fp16_orig u_orig (.acc(acc), .st(st), .y(y_orig));
endmodule
