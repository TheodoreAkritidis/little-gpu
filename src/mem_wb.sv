`default_nettype none
`timescale 1ns/1ns
//////////////////////////////////////////////////////////////////////////////////
// Create Date: 11/26/2026 04:53:26 PM
// Module Name: mem_wb
// Description: MEM/WB pipeline register
//   Priority: reset > !en (hold) > flush or invalid input (bubble) > load
//   On a bubble only valid and control signals are cleared; fields and data
//   are don't-care because every enable is 0.
//////////////////////////////////////////////////////////////////////////////////


module mem_wb #(parameter THREADS_PER_BLOCK = 4) (
    input wire clk,
    input wire en,
    input wire reset,
    input wire flush,

    input wire valid_mem,
    input wire reg_write_enable_mem,
    input wire ret_mem,

    input wire [3:0]rd_mem,
    input wire [7:0]wb_result_mem[THREADS_PER_BLOCK-1:0],



    output reg valid_wb,
    output reg reg_write_enable_wb,
    output reg ret_wb,

    output reg [3:0]rd_wb,
    output reg [7:0]wb_result_wb[THREADS_PER_BLOCK-1:0]
    );

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            valid_wb <= 1'b0;
            reg_write_enable_wb <= 1'b0;
            ret_wb <= 1'b0;

            rd_wb <= 4'b0;

            for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                wb_result_wb[i] <= 8'b0;
            end
        end
        else if (en) begin
            if (flush || !valid_mem) begin
                // Bubble
                valid_wb <= 1'b0;
                reg_write_enable_wb <= 1'b0;
                ret_wb <= 1'b0;
            end
            else begin
                valid_wb <= 1'b1;
                reg_write_enable_wb <= reg_write_enable_mem;
                ret_wb <= ret_mem;

                rd_wb <= rd_mem;

                for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                    wb_result_wb[i] <= wb_result_mem[i];
                end
            end
        end
        // Otherwise (en low), hold current values
    end

endmodule
