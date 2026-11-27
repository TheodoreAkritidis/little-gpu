`default_nettype none
`timescale 1ns/1ns
//////////////////////////////////////////////////////////////////////////////////
// Create Date: 11/26/2026 04:29:39 PM
// Module Name: ex_mem
// Description: EX/MEM pipeline register
//   Priority: reset > !en (hold) > flush or invalid input (bubble) > load
//   On a bubble only valid and control signals are cleared; fields and data
//   are don't-care because every enable is 0.
//////////////////////////////////////////////////////////////////////////////////


module ex_mem #(parameter THREADS_PER_BLOCK = 4)
(
    input wire clk,
    input wire en,
    input wire reset,
    input wire flush,

    input wire valid_ex,
    input wire reg_write_enable_ex,
    input wire mem_read_enable_ex,
    input wire mem_write_enable_ex,
    input wire ret_ex,

    input wire [3:0]rd_ex,
    input wire [7:0]ex_result_ex[THREADS_PER_BLOCK-1:0],

    input wire [7:0]rs_data_ex[THREADS_PER_BLOCK-1:0],

    input wire [7:0]rt_data_ex[THREADS_PER_BLOCK-1:0],



    output reg valid_mem,
    output reg reg_write_enable_mem,
    output reg mem_read_enable_mem,
    output reg mem_write_enable_mem,
    output reg ret_mem,

    output reg [3:0]rd_mem,
    output reg [7:0]ex_result_mem[THREADS_PER_BLOCK-1:0],

    output reg [7:0]rs_data_mem[THREADS_PER_BLOCK-1:0],

    output reg [7:0]rt_data_mem[THREADS_PER_BLOCK-1:0]
    );

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            valid_mem            <= 1'b0;
            reg_write_enable_mem <= 1'b0;
            mem_read_enable_mem  <= 1'b0;
            mem_write_enable_mem <= 1'b0;
            ret_mem              <= 1'b0;
            rd_mem               <= 4'b0;

            for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                ex_result_mem[i] <= 8'b0;
                rs_data_mem[i]   <= 8'b0;
                rt_data_mem[i]   <= 8'b0;
            end
        end
        else if (en) begin
            if (flush || !valid_ex) begin
                // Bubble
                valid_mem            <= 1'b0;
                reg_write_enable_mem <= 1'b0;
                mem_read_enable_mem  <= 1'b0;
                mem_write_enable_mem <= 1'b0;
                ret_mem              <= 1'b0;
            end
            else begin
                valid_mem            <= 1'b1;
                reg_write_enable_mem <= reg_write_enable_ex;
                mem_read_enable_mem  <= mem_read_enable_ex;
                mem_write_enable_mem <= mem_write_enable_ex;
                ret_mem              <= ret_ex;
                rd_mem               <= rd_ex;

                for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                    ex_result_mem[i] <= ex_result_ex[i];
                    rs_data_mem[i]   <= rs_data_ex[i];
                    rt_data_mem[i]   <= rt_data_ex[i];
                end
            end
        end
        // Otherwise (en low), hold current values
    end


endmodule
