`default_nettype none
`timescale 1ns/1ns

module branch #(parameter THREADS_PER_BLOCK = 4)
(
    input wire clk,
    input wire reset,

    input wire [THREADS_PER_BLOCK-1:0] thread_enable,
    input wire [2:0] cmp_result[THREADS_PER_BLOCK-1:0],
    input wire nzp_write_enable,
    input wire is_branch,
    input wire [2:0] nzp_cond,

    output reg [THREADS_PER_BLOCK-1:0] taken

);

    reg [2:0] nzp [THREADS_PER_BLOCK-1:0];

    always @(posedge clk) begin
        if(reset) begin
            for (int i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                nzp[i] <= 3'b0;
            end
        end 
        else if(nzp_write_enable) begin
            for (int i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                if(thread_enable[i]) begin
                    nzp[i] <=  cmp_result[i];
                end
            end
        end
    end

    always @(*) begin
        for (int i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
            taken[i] = is_branch && ((nzp[i] & nzp_cond) != 0);
        end
    end
endmodule