`default_nettype none
`timescale 1ns/1ns

// ARITHMETIC-LOGIC UNIT
// > Executes computations on register values
// > In this minimal implementation, the ALU supports the 4 basic arithmetic operations
// > Each thread in each core has it's own ALU
// > ADD, SUB, MUL, DIV instructions are all executed here
module alu (
    input reg [1:0] decoded_alu_arithmetic_mux,
    input reg decoded_alu_output_mux,

    input reg [7:0] rs,
    input reg [7:0] rt,
    output reg [7:0] alu_out
);
    always @(*) begin
        if (decoded_alu_output_mux)
            alu_out = {5'b0, (rs < rt), (rs == rt), (rs > rt)};   // CMP → NZP bits
        else case (decoded_alu_arithmetic_mux)
            2'b00: alu_out = rs + rt;
            2'b01: alu_out = rs - rt;
            2'b10: alu_out = rs * rt;
            2'b11: alu_out = (rt == 8'd0) ? 8'hFF : rs / rt;   // define div-by-0
        endcase
    end
endmodule
