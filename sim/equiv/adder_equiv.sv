// Exhaustive equivalence harness: rewritten ane_fp16_adder vs the original.
module adder_equiv (
    input  logic [15:0] a,
    input  logic [15:0] b,
    output logic [15:0] y_new,
    output logic [15:0] y_orig
);
    ane_fp16_adder      u_new  (.a_in(a), .b_in(b), .add_result(y_new));
    ane_fp16_adder_orig u_orig (.a_in(a), .b_in(b), .add_result(y_orig));
endmodule
