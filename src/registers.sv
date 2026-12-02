`default_nettype none
`timescale 1ns/1ns

// REGISTER FILE
// > Each thread within each core has it's own register file with 13 free registers and 3 read-only registers
// > Read-only registers hold the familiar %blockIdx, %blockDim, and %threadIdx values critical to SIMD
module registers #(
    parameter THREADS_PER_BLOCK = 4,
    parameter THREAD_ID = 0,
    parameter DATA_BITS = 8
) (
    input  wire                 clk,
    input  wire                 reset,
    input  wire                 enable,     // thread active in this block

    input  wire [7:0]           block_id,

    // Read ports (ID stage)
    input  wire [3:0]           rs_addr,
    input  wire [3:0]           rt_addr,
    output reg  [DATA_BITS-1:0] rs,
    output reg  [DATA_BITS-1:0] rt,

    // Write port (WB stage)
    input  wire                 we,
    input  wire [3:0]           rd_addr,
    input  wire [DATA_BITS-1:0] wd
); // R0–R12 writable; R13–R15 synthesized below
    reg [DATA_BITS-1:0] regs [0:12];

    wire wr = enable && we && (rd_addr < 4'd13);

    // Read with special registers + same-cycle WB bypass
    function automatic [DATA_BITS-1:0] read_reg(input [3:0] a);
        if (wr && rd_addr == a)  read_reg = wd;
        else case (a)
            4'd13:   read_reg = block_id;           // %blockIdx
            4'd14:   read_reg = THREADS_PER_BLOCK;  // %blockDim
            4'd15:   read_reg = THREAD_ID;          // %threadIdx
            default: read_reg = regs[a];
        endcase
    endfunction

    always @(*) begin
        rs = read_reg(rs_addr);
        rt = read_reg(rt_addr);
    end

    integer k;
    always @(posedge clk) begin
        if (reset) begin
            for (k = 0; k < 13; k = k + 1) regs[k] <= '0;
        end else if (wr) begin
            regs[rd_addr] <= wd;
        end
    end
endmodule