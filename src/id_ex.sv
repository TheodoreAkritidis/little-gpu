`default_nettype none
`timescale 1ns/1ns
//////////////////////////////////////////////////////////////////////////////////
// Create Date: 11/12/2026 06:15:21 PM
// Module Name: id_ex
// Description: ID/EX pipeline register
//   Priority: reset > !en (hold) > flush or invalid input (bubble) > load
//   On a bubble only valid and control signals are cleared; fields and data
//   are don't-care because every enable is 0.
//////////////////////////////////////////////////////////////////////////////////


module id_ex #(parameter THREADS_PER_BLOCK = 4) (
    input wire clk,
    input wire en,
    input wire reset,
    input wire flush,


    input wire valid_id,

    input wire reg_write_enable_id,
    input wire mem_read_enable_id,
    input wire mem_write_enable_id,
    input wire nzp_write_enable_id,

    input wire [1:0]reg_input_mux_id,
    input wire [1:0]alu_arithmetic_mux_id,
    input wire alu_output_mux_id,

    input wire pc_mux_id,
    input wire ret_id,

    input wire [3:0]rd_id,
    input wire [3:0]rs_addr_id,
    input wire [3:0]rt_addr_id,

    input wire [2:0]nzp_cond_id,
    input wire [7:0]immediate_id,

    input wire [7:0]rs_data_id[THREADS_PER_BLOCK-1:0],
    input wire [7:0]rt_data_id[THREADS_PER_BLOCK-1:0],

    output reg valid_ex,

    output reg reg_write_enable_ex,
    output reg mem_read_enable_ex,
    output reg mem_write_enable_ex,
    output reg nzp_write_enable_ex,

    output reg [1:0]reg_input_mux_ex,
    output reg [1:0]alu_arithmetic_mux_ex,
    output reg alu_output_mux_ex,

    output reg pc_mux_ex,
    output reg ret_ex,

    output reg [3:0]rd_ex,
    output reg [3:0]rs_addr_ex,
    output reg [3:0]rt_addr_ex,

    output reg [2:0]nzp_cond_ex,
    output reg [7:0]immediate_ex,

    output reg [7:0]rs_data_ex[THREADS_PER_BLOCK-1:0],
    output reg [7:0]rt_data_ex[THREADS_PER_BLOCK-1:0]
    );

    integer i;

    always @(posedge clk) begin

        if (reset) begin
            valid_ex <= 1'b0;

            reg_write_enable_ex <= 1'b0;
            mem_write_enable_ex <= 1'b0;
            mem_read_enable_ex <= 1'b0;
            nzp_write_enable_ex <= 1'b0;

            reg_input_mux_ex <= 2'b0;
            alu_arithmetic_mux_ex <= 2'b0;
            alu_output_mux_ex <= 1'b0;

            pc_mux_ex <= 1'b0;
            ret_ex <= 1'b0;

            rd_ex <= 4'b0;
            rs_addr_ex <= 4'b0;
            rt_addr_ex <= 4'b0;

            nzp_cond_ex <= 3'b0;
            immediate_ex <= 8'b0;

            for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                rs_data_ex[i] <= 8'b0;
                rt_data_ex[i] <= 8'b0;
            end
        end
        else if (en) begin
            if (flush || !valid_id) begin
                // Bubble
                valid_ex <= 1'b0;

                reg_write_enable_ex <= 1'b0;
                mem_read_enable_ex  <= 1'b0;
                mem_write_enable_ex <= 1'b0;
                nzp_write_enable_ex <= 1'b0;

                reg_input_mux_ex      <= 2'b0;
                alu_arithmetic_mux_ex <= 2'b0;
                alu_output_mux_ex     <= 1'b0;

                pc_mux_ex <= 1'b0;
                ret_ex    <= 1'b0;
            end
            else begin
                valid_ex <= 1'b1;

                reg_write_enable_ex <= reg_write_enable_id;
                mem_read_enable_ex  <= mem_read_enable_id;
                mem_write_enable_ex <= mem_write_enable_id;
                nzp_write_enable_ex <= nzp_write_enable_id;

                reg_input_mux_ex      <= reg_input_mux_id;
                alu_arithmetic_mux_ex <= alu_arithmetic_mux_id;
                alu_output_mux_ex     <= alu_output_mux_id;

                pc_mux_ex <= pc_mux_id;
                ret_ex    <= ret_id;

                rd_ex      <= rd_id;
                rs_addr_ex <= rs_addr_id;
                rt_addr_ex <= rt_addr_id;

                nzp_cond_ex  <= nzp_cond_id;
                immediate_ex <= immediate_id;

                for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                    rs_data_ex[i] <= rs_data_id[i];
                    rt_data_ex[i] <= rt_data_id[i];
                end
            end
        end
        // Otherwise (en low), hold current values
    end


endmodule
