`default_nettype none
`timescale 1ns/1ns
// Unit test for src/forward.sv. Run: make unit_forward
// Select encoding: 0 = register file, 1 = MEM (wb_result_mem), 2 = WB (wb_result_wb)
module tb_forward;
    reg [3:0] rs_addr_ex, rt_addr_ex;
    reg valid_mem, reg_write_enable_mem; reg [3:0] rd_mem;
    reg valid_wb, reg_write_enable_wb; reg [3:0] rd_wb;
    wire [1:0] rs_fwd_sel_ex, rt_fwd_sel_ex;
    integer errors = 0;

    forward dut(.*);

    task clear; begin
        rs_addr_ex=0; rt_addr_ex=0;
        valid_mem=0; reg_write_enable_mem=0; rd_mem=0;
        valid_wb=0;  reg_write_enable_wb=0;  rd_wb=0;
    end endtask

    // Expected selects for both operands
    task check(input [1:0] exp_rs, input [1:0] exp_rt, input [8*44-1:0] name); begin
        #1;
        if (rs_fwd_sel_ex !== exp_rs || rt_fwd_sel_ex !== exp_rt) begin
            errors++;
            $display("FAIL %0s: rs got %0d exp %0d | rt got %0d exp %0d",
                     name, rs_fwd_sel_ex, exp_rs, rt_fwd_sel_ex, exp_rt);
        end else $display("ok   %0s", name);
    end endtask

    initial begin
        // No producers in flight -> read from register file
        clear; rs_addr_ex=4; rt_addr_ex=5; check(2'd0, 2'd0, "no producers");

        // MEM only: rs matches a valid writing MEM
        clear; rs_addr_ex=4; rt_addr_ex=5; valid_mem=1; reg_write_enable_mem=1; rd_mem=4;
        check(2'd1, 2'd0, "rs from MEM only");

        // WB only: rt matches a valid writing WB
        clear; rs_addr_ex=4; rt_addr_ex=5; valid_wb=1; reg_write_enable_wb=1; rd_wb=5;
        check(2'd0, 2'd2, "rt from WB only");

        // Both MEM and WB match the same source -> MEM wins (newer)
        clear; rs_addr_ex=4; rt_addr_ex=4;
        valid_mem=1; reg_write_enable_mem=1; rd_mem=4;
        valid_wb=1;  reg_write_enable_wb=1;  rd_wb=4;
        check(2'd1, 2'd1, "MEM wins over WB");

        // rs from MEM, rt from WB (different stages)
        clear; rs_addr_ex=4; rt_addr_ex=5;
        valid_mem=1; reg_write_enable_mem=1; rd_mem=4;
        valid_wb=1;  reg_write_enable_wb=1;  rd_wb=5;
        check(2'd1, 2'd2, "rs MEM + rt WB");

        // Producer is a bubble (valid=0): no forward even though rd matches
        clear; rs_addr_ex=4; rt_addr_ex=5; valid_mem=0; reg_write_enable_mem=1; rd_mem=4;
        check(2'd0, 2'd0, "MEM bubble, no forward");

        // Producer doesn't write a register (reg_write_enable=0): no forward
        clear; rs_addr_ex=4; rt_addr_ex=5; valid_mem=1; reg_write_enable_mem=0; rd_mem=4;
        check(2'd0, 2'd0, "MEM no write, no forward");

        // Stale rd in a bubble: valid=0 but rd happens to match -> no forward
        clear; rs_addr_ex=7; rt_addr_ex=7; valid_wb=0; reg_write_enable_wb=1; rd_wb=7;
        check(2'd0, 2'd0, "stale rd in WB bubble");

        // Read-only source regs R13-R15 are never forwarded, even if rd matches
        clear; rs_addr_ex=13; rt_addr_ex=14; valid_mem=1; reg_write_enable_mem=1; rd_mem=13;
        check(2'd0, 2'd0, "R13 source never forwarded");
        clear; rs_addr_ex=15; rt_addr_ex=15; valid_wb=1; reg_write_enable_wb=1; rd_wb=15;
        check(2'd0, 2'd0, "R15 source never forwarded");

        // A producer rd pointing at a read-only index never matches a free source (<13)
        clear; rs_addr_ex=12; rt_addr_ex=0; valid_mem=1; reg_write_enable_mem=1; rd_mem=13;
        check(2'd0, 2'd0, "producer rd=13 doesn't match free src");

        // MEM matches rs, WB matches rt simultaneously, both valid+writing
        clear; rs_addr_ex=1; rt_addr_ex=2;
        valid_mem=1; reg_write_enable_mem=1; rd_mem=1;
        valid_wb=1;  reg_write_enable_wb=1;  rd_wb=2;
        check(2'd1, 2'd2, "rs MEM, rt WB both active");

        // Highest free register R12 forwards normally from MEM
        clear; rs_addr_ex=12; rt_addr_ex=12; valid_mem=1; reg_write_enable_mem=1; rd_mem=12;
        check(2'd1, 2'd1, "R12 forwards from MEM");

        // MEM has the same rd but doesn't write (STR/CMP) -> fall through to WB
        clear; rs_addr_ex=6; rt_addr_ex=0;
        valid_mem=1; reg_write_enable_mem=0; rd_mem=6;
        valid_wb=1;  reg_write_enable_wb=1;  rd_wb=6;
        check(2'd2, 2'd0, "MEM no write -> WB forwards");

        // MEM is a bubble with a stale matching rd -> fall through to WB
        clear; rs_addr_ex=0; rt_addr_ex=9;
        valid_mem=0; reg_write_enable_mem=1; rd_mem=9;
        valid_wb=1;  reg_write_enable_wb=1;  rd_wb=9;
        check(2'd0, 2'd2, "MEM bubble -> WB forwards");

        if (errors == 0) $display("ALL PASS");
        else $fatal(1, "%0d FAILURES", errors);
        $finish;
    end
endmodule
