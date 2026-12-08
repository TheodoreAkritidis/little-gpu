`default_nettype none
`timescale 1ns/1ns

// Unit test for src/registers.sv (read ports + WB->ID write-through bypass). Run: make unit_registers
module tb_registers;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset, enable, we;
    reg [7:0] block_id;
    reg [3:0] rs_addr, rt_addr, rd_addr;
    reg [7:0] wd;
    wire [7:0] rs, rt;
    integer errors = 0;

    registers #(.THREADS_PER_BLOCK(4), .THREAD_ID(2), .DATA_BITS(8)) dut(.*);

    task check(input [7:0] exp_rs, input [7:0] exp_rt, input [8*44-1:0] name); begin
        #1;
        if (rs !== exp_rs || rt !== exp_rt) begin
            errors++; $display("FAIL %0s: rs=%0d rt=%0d (exp %0d %0d)", name, rs, rt, exp_rs, exp_rt);
        end else $display("ok   %0s", name);
    end endtask

    task write(input [3:0] r, input [7:0] v); begin
        @(negedge clk); we = 1; rd_addr = r; wd = v;
        @(negedge clk); we = 0;
    end endtask

    initial begin
        enable = 1; we = 0; rd_addr = 0; wd = 0; rs_addr = 0; rt_addr = 0; block_id = 8'd7;
        reset = 1; @(negedge clk); @(negedge clk); reset = 0;

        rs_addr = 4; rt_addr = 5; check(0, 0, "reset clears R4, R5");
        write(4, 8'd11);
        rs_addr = 4; rt_addr = 5; check(11, 0, "stored write reads back");

        // Same cycle: write R5 while reading R5 on rs -> bypass; rt reads stored R4
        @(negedge clk); we = 1; rd_addr = 5; wd = 8'd22; rs_addr = 5; rt_addr = 4;
        check(22, 11, "bypass on rs, stored on rt");
        rs_addr = 4; rt_addr = 5;
        check(11, 22, "bypass on rt");
        rs_addr = 5; rt_addr = 5;
        check(22, 22, "bypass on both ports");
        @(negedge clk); we = 0;
        rs_addr = 5; rt_addr = 5; check(22, 22, "value stored after the edge");

        // we=0 with a matching rd: no bypass
        @(negedge clk); we = 0; rd_addr = 4; wd = 8'd99; rs_addr = 4; rt_addr = 4;
        check(11, 11, "no bypass when we=0");

        // thread disabled: no bypass and no write
        @(negedge clk); enable = 0; we = 1; rd_addr = 6; wd = 8'd33; rs_addr = 6; rt_addr = 6;
        check(0, 0, "no bypass when thread disabled");
        @(negedge clk); we = 0; enable = 1;
        check(0, 0, "no write when thread disabled");

        // read-only registers: never bypassed, never written
        @(negedge clk); we = 1; rd_addr = 13; wd = 8'd44; rs_addr = 13; rt_addr = 14;
        check(7, 4, "R13/R14 not bypassed");
        @(negedge clk); we = 0; rs_addr = 13; rt_addr = 15;
        check(7, 2, "R13 not written; R15 = THREAD_ID");

        // R12 (highest writable) bypasses
        @(negedge clk); we = 1; rd_addr = 12; wd = 8'd55; rs_addr = 12; rt_addr = 0;
        check(55, 0, "R12 bypass");
        @(negedge clk); we = 0;

        if (errors == 0) $display("ALL PASS");
        else $fatal(1, "%0d FAILURES", errors);
        $finish;
    end
endmodule
