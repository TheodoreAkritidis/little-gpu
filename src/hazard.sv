`default_nettype none
`timescale 1ns/1ns

// HAZARD UNIT (ID stage, combinational)
// > Stall-only (phase 1): stall the instruction in ID while any of its source registers
//   is still going to be written by an older instruction in EX, MEM or WB.
// > WB is checked because the register file has no write->read bypass.
// > R13-R15 (%blockIdx, %blockDim, %threadIdx) are read-only, so they never cause a stall.
// > NZP needs no check: CMP writes it in EX and BR reads it in EX one cycle later.
// > Phase 2 (forwarding): only the load-use case (LDR in EX) will remain.
module hazard (
    // Instruction in ID
    input wire valid_id,
    input wire [15:0] instruction_id,

    // Older instructions in flight
    input wire valid_ex,
    input wire reg_write_enable_ex,
    input wire [3:0] rd_ex,

    input wire valid_mem,
    input wire reg_write_enable_mem,
    input wire [3:0] rd_mem,

    input wire valid_wb,
    input wire reg_write_enable_wb,
    input wire [3:0] rd_wb,

    output wire hazard_stall
);
    localparam CMP = 4'b0010,
        ADD = 4'b0011,
        SUB = 4'b0100,
        MUL = 4'b0101,
        DIV = 4'b0110,
        LDR = 4'b0111,
        STR = 4'b1000;

    wire [3:0] opcode_id  = instruction_id[15:12];
    wire [3:0] rs_addr_id = instruction_id[7:4];
    wire [3:0] rt_addr_id = instruction_id[3:0];

    // Which source registers does the instruction in ID actually read?
    reg reads_rs, reads_rt;
    always @(*) begin
        case (opcode_id)
            ADD, SUB, MUL, DIV, CMP, STR: begin reads_rs = 1'b1; reads_rt = 1'b1; end
            LDR:                          begin reads_rs = 1'b1; reads_rt = 1'b0; end
            default:                      begin reads_rs = 1'b0; reads_rt = 1'b0; end // CONST, BR, NOP, RET
        endcase
    end

    // Older instructions that will write a register
    wire writes_ex  = valid_ex  && reg_write_enable_ex;
    wire writes_mem = valid_mem && reg_write_enable_mem;
    wire writes_wb  = valid_wb  && reg_write_enable_wb;

    // Is the source register still waiting for an older write? (R13-R15 never are)
    wire rs_pending = (rs_addr_id < 4'd13) && (
        (writes_ex  && rd_ex  == rs_addr_id) ||
        (writes_mem && rd_mem == rs_addr_id) ||
        (writes_wb  && rd_wb  == rs_addr_id));

    wire rt_pending = (rt_addr_id < 4'd13) && (
        (writes_ex  && rd_ex  == rt_addr_id) ||
        (writes_mem && rd_mem == rt_addr_id) ||
        (writes_wb  && rd_wb  == rt_addr_id));

    assign hazard_stall = valid_id && ((reads_rs && rs_pending) || (reads_rt && rt_pending));
endmodule
