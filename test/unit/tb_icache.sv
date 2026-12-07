`default_nettype none
`timescale 1ns/1ns

// Unit test for src/icache.sv. Run: make unit_icache
// Uses a 4-entry cache so index conflicts are easy to build (addr 1 and 5 share index 1).
module tb_icache;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset;
    reg [7:0] lookup_address;
    wire cache_hit;
    wire [15:0] cache_data;
    reg fill_enable;
    reg [7:0] fill_address;
    reg [15:0] fill_data;
    integer errors = 0;

    icache #(.ADDR_BITS(8), .DATA_BITS(16), .ENTRIES(4)) dut(.*);

    task check(input [7:0] addr, input exp_hit, input [15:0] exp_data, input [8*40-1:0] name); begin
        lookup_address = addr; #1;
        if (cache_hit !== exp_hit || (exp_hit && cache_data !== exp_data)) begin
            errors++; $display("FAIL %0s: hit=%b data=%h (exp hit=%b data=%h)", name, cache_hit, cache_data, exp_hit, exp_data);
        end else $display("ok   %0s", name);
    end endtask

    task fill(input [7:0] addr, input [15:0] data); begin
        @(negedge clk); fill_enable = 1; fill_address = addr; fill_data = data;
        @(negedge clk); fill_enable = 0;
    end endtask

    initial begin
        fill_enable = 0; fill_address = 0; fill_data = 0; lookup_address = 0;
        reset = 1; @(negedge clk); @(negedge clk); reset = 0;

        check(8'd0, 0, 16'h0, "cold cache misses");
        fill(8'd1, 16'h3001);
        check(8'd1, 1, 16'h3001, "hit after fill");
        check(8'd2, 0, 16'h0, "other index still misses");
        check(8'd5, 0, 16'h0, "same index, different tag misses");
        fill(8'd5, 16'h5005);
        check(8'd5, 1, 16'h5005, "conflict fill replaces entry");
        check(8'd1, 0, 16'h0, "evicted address now misses");
        fill(8'd2, 16'h2002);
        check(8'd2, 1, 16'h2002, "second index hits");
        check(8'd5, 1, 16'h5005, "first index unaffected");
        check(8'd133, 0, 16'h0, "high address bits are part of the tag");

        // fill and lookup in the same cycle: visible only after the clock edge
        @(negedge clk); fill_enable = 1; fill_address = 8'd3; fill_data = 16'h9003;
        check(8'd3, 0, 16'h0, "no hit before the fill edge");
        @(negedge clk); fill_enable = 0;
        check(8'd3, 1, 16'h9003, "hit after the fill edge");

        // fill_enable low: no write
        @(negedge clk); fill_address = 8'd0; fill_data = 16'hdead;
        @(negedge clk);
        check(8'd0, 0, 16'h0, "no fill without fill_enable");

        // reset clears everything
        @(negedge clk); reset = 1; @(negedge clk); reset = 0;
        check(8'd2, 0, 16'h0, "reset clears entries");
        check(8'd5, 0, 16'h0, "reset clears all entries");

        if (errors == 0) $display("ALL PASS");
        else $fatal(1, "%0d FAILURES", errors);
        $finish;
    end
endmodule
