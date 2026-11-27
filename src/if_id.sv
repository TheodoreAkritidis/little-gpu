`default_nettype none
`timescale 1ns/1ns
//////////////////////////////////////////////////////////////////////////////////
// Create Date: 11/12/2026 06:15:21 PM
// Module Name: if_id
// Description: IF/ID pipeline register
//   Priority: reset > !en (hold) > flush or invalid input (bubble) > load
//////////////////////////////////////////////////////////////////////////////////


module if_id(
    input wire clk,
    input wire en,
    input wire reset,
    input wire flush,


    input wire valid_if,
    input wire [15:0]instruction_if,

    output reg valid_id,
    output reg [15:0]instruction_id

    );

    always @(posedge clk) begin
        if (reset) begin
            valid_id <= 1'b0;
            instruction_id <= 16'b0;
        end
        else if (en) begin
            if (flush || !valid_if) begin
                // Bubble: instruction cleared to NOP so it decodes to no control signals
                valid_id <= 1'b0;
                instruction_id <= 16'b0;
            end
            else begin
                valid_id <= 1'b1;
                instruction_id <= instruction_if;
            end
        end
        // Otherwise (en low), hold current values
    end
endmodule
