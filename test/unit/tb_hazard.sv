`default_nettype none
`timescale 1ns/1ns
// Unit test for src/hazard.sv. Run: make unit_hazard
module tb_hazard;
    reg valid_id; reg [15:0] instruction_id;
    reg valid_ex, reg_write_enable_ex; reg [3:0] rd_ex;
    reg valid_mem, reg_write_enable_mem; reg [3:0] rd_mem;
    reg valid_wb, reg_write_enable_wb; reg [3:0] rd_wb;
    wire hazard_stall;
    integer errors = 0;

    hazard dut(.*);

    task clear; begin
        valid_id=1; valid_ex=0; valid_mem=0; valid_wb=0;
        reg_write_enable_ex=0; reg_write_enable_mem=0; reg_write_enable_wb=0;
        rd_ex=0; rd_mem=0; rd_wb=0;
    end endtask

    task check(input exp, input [8*40-1:0] name); begin
        #1; if (hazard_stall !== exp) begin errors++; $display("FAIL %0s: got %b exp %b", name, hazard_stall, exp); end
        else $display("ok   %0s", name);
    end endtask

    // instruction encodings: {op, rd, rs, rt}
    function [15:0] I(input [3:0] op, input [3:0] rd, input [3:0] rs, input [3:0] rt); I = {op, rd, rs, rt}; endfunction

    initial begin
        // ADD R6, R4, R5 ; producer writes R4 in EX
        clear; instruction_id = I(4'h3,6,4,5); valid_ex=1; reg_write_enable_ex=1; rd_ex=4; check(1, "ADD rs vs EX");
        clear; instruction_id = I(4'h3,6,4,5); valid_mem=1; reg_write_enable_mem=1; rd_mem=5; check(1, "ADD rt vs MEM");
        clear; instruction_id = I(4'h3,6,4,5); valid_wb=1; reg_write_enable_wb=1; rd_wb=5; check(1, "ADD rt vs WB");
        clear; instruction_id = I(4'h3,6,4,5); valid_ex=1; reg_write_enable_ex=1; rd_ex=6; check(0, "ADD rd match only (WAW ok)");
        clear; instruction_id = I(4'h3,6,4,5); valid_ex=0; reg_write_enable_ex=1; rd_ex=4; check(0, "producer bubble (valid=0)");
        clear; instruction_id = I(4'h3,6,4,5); valid_ex=1; reg_write_enable_ex=0; rd_ex=4; check(0, "producer no write (STR/CMP)");
        clear; instruction_id = I(4'h3,6,4,5); valid_id=0; valid_ex=1; reg_write_enable_ex=1; rd_ex=4; check(0, "ID bubble");
        // LDR R4, R4 reads rs only; rt field = 0
        clear; instruction_id = I(4'h7,4,4,0); valid_ex=1; reg_write_enable_ex=1; rd_ex=4; check(1, "LDR rs");
        clear; instruction_id = I(4'h7,4,4,0); valid_ex=1; reg_write_enable_ex=1; rd_ex=0; check(0, "LDR ignores rt field");
        // STR R7, R6 reads both
        clear; instruction_id = I(4'h8,0,7,6); valid_mem=1; reg_write_enable_mem=1; rd_mem=6; check(1, "STR rt (data)");
        // CMP R9, R2
        clear; instruction_id = I(4'h2,0,9,2); valid_wb=1; reg_write_enable_wb=1; rd_wb=9; check(1, "CMP rs");
        // CONST R1, #0x45 : immediate bits look like rs=4 rt=5, must not stall
        clear; instruction_id = I(4'h9,1,4,5); valid_ex=1; reg_write_enable_ex=1; rd_ex=4; check(0, "CONST imm not a source");
        // BRnzp, RET, NOP
        clear; instruction_id = I(4'h1,4'b0010,4,5); valid_ex=1; reg_write_enable_ex=1; rd_ex=4; check(0, "BR");
        clear; instruction_id = 16'hF000; valid_ex=1; reg_write_enable_ex=1; rd_ex=0; check(0, "RET");
        clear; instruction_id = 16'h0000; valid_ex=1; reg_write_enable_ex=1; rd_ex=0; check(0, "NOP");
        // read-only regs: MUL R0, %blockIdx, %blockDim ; a (bogus) write to R13 in flight
        clear; instruction_id = I(4'h5,0,13,14); valid_ex=1; reg_write_enable_ex=1; rd_ex=13; check(0, "R13-15 read-only");
        clear; instruction_id = I(4'h3,0,0,15); valid_ex=1; reg_write_enable_ex=1; rd_ex=0; check(1, "ADD R0,R0,%threadIdx after R0");
        // both sources pending at once (rs in EX, rt in WB)
        clear; instruction_id = I(4'h4,6,4,5); valid_ex=1; reg_write_enable_ex=1; rd_ex=4;
               valid_wb=1; reg_write_enable_wb=1; rd_wb=5; check(1, "SUB rs EX + rt WB");
        // DIV with rs == rt, the single pending write hits both
        clear; instruction_id = I(4'h6,6,3,3); valid_mem=1; reg_write_enable_mem=1; rd_mem=3; check(1, "DIV rs==rt");
        // R0 dependency while ID itself is a bubble (IF/ID bubble decodes as NOP=0x0000 anyway)
        clear; valid_id=0; instruction_id = I(4'h3,0,0,0); valid_ex=1; reg_write_enable_ex=1; rd_ex=0; check(0, "ID bubble w/ R0 match");
        if (errors == 0) $display("ALL PASS");
        else $fatal(1, "%0d FAILURES", errors);
        $finish;
    end
endmodule
