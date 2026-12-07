`default_nettype none
`timescale 1ns/1ns

// FORWARDING UNIT (EX stage, combinational)
// > One per core: the register addresses are the same for every thread (SIMD),
//   so a single select drives all thread lanes.
// > For each source operand, pick the newest in-flight producer of that register:
//     MEM (newest) > WB > register file (the value read in ID).
// > A producer in WB while its consumer is in ID is handled by the register
//   file's write-through bypass, not here.
// > R13-R15 (%blockIdx, %blockDim, %threadIdx) are read-only and come from the
//   register file read mux, so they are never forwarded.
// > Must stay a plain always @(*) (no function reading module signals): Icarus
//   only re-evaluates a function when its arguments change.
//
// Select encoding (both outputs):
//   0 = register file (rs_data_ex / rt_data_ex)
//   1 = MEM          (wb_result_mem)
//   2 = WB           (wb_result_wb)
module forward (
    // Source register addresses of the instruction in EX
    input wire [3:0] rs_addr_ex,
    input wire [3:0] rt_addr_ex,

    // Older instruction in MEM
    input wire valid_mem,
    input wire reg_write_enable_mem,
    input wire [3:0] rd_mem,

    // Older instruction in WB
    input wire valid_wb,
    input wire reg_write_enable_wb,
    input wire [3:0] rd_wb,

    output reg [1:0] rs_fwd_sel_ex,
    output reg [1:0] rt_fwd_sel_ex
);
    // A stage holds a real register write only when valid and writing a free register.
    wire writes_mem = valid_mem && reg_write_enable_mem && (rd_mem < 4'd13);
    wire writes_wb  = valid_wb  && reg_write_enable_wb  && (rd_wb  < 4'd13);

    always @(*) begin
        // rs: MEM over WB, else register file. Read-only regs (>=13) never forward.
        if (rs_addr_ex < 4'd13 && writes_mem && rd_mem == rs_addr_ex)
            rs_fwd_sel_ex = 2'd1;
        else if (rs_addr_ex < 4'd13 && writes_wb && rd_wb == rs_addr_ex)
            rs_fwd_sel_ex = 2'd2;
        else
            rs_fwd_sel_ex = 2'd0;

        // rt: same policy
        if (rt_addr_ex < 4'd13 && writes_mem && rd_mem == rt_addr_ex)
            rt_fwd_sel_ex = 2'd1;
        else if (rt_addr_ex < 4'd13 && writes_wb && rd_wb == rt_addr_ex)
            rt_fwd_sel_ex = 2'd2;
        else
            rt_fwd_sel_ex = 2'd0;
    end
endmodule
