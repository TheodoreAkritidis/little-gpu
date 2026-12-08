`default_nettype none
`timescale 1ns/1ns

// Unit test for src/icache.sv. Run: make unit_icache
// Uses a 4-entry, 2-port cache so index conflicts are easy to build (addr 1 and 5 share index 1).
// The single-port cases run on port 0; the sharing cases at the end use both ports.
module tb_icache;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset;
    reg [7:0] lookup_address [1:0];
    wire [1:0] cache_hit;
    wire [15:0] cache_data [1:0];
    reg [1:0] fill_en;
    reg [7:0] fill_addr [1:0];
    reg [15:0] fill_dat [1:0];
    integer errors = 0;

    icache #(.ADDR_BITS(8), .DATA_BITS(16), .ENTRIES(4), .NUM_PORTS(2)) dut (
        .clk(clk), .reset(reset),
        .lookup_address(lookup_address), .cache_hit(cache_hit), .cache_data(cache_data),
        .fill_enable(fill_en), .fill_address(fill_addr), .fill_data(fill_dat)
    );

    // port-0 aliases so the single-port cases read as before
    reg fill_enable; reg [7:0] fill_address; reg [15:0] fill_data;
    always @(*) begin fill_en[0] = fill_enable; fill_addr[0] = fill_address; fill_dat[0] = fill_data; end

    task checkp(input integer port, input [7:0] addr, input exp_hit, input [15:0] exp_data, input [8*40-1:0] name); begin
        lookup_address[port] = addr; #1;
        if (cache_hit[port] !== exp_hit || (exp_hit && cache_data[port] !== exp_data)) begin
            errors++; $display("FAIL %0s: port %0d hit=%b data=%h (exp hit=%b data=%h)", name, port, cache_hit[port], cache_data[port], exp_hit, exp_data);
        end else $display("ok   %0s", name);
    end endtask

    task check(input [7:0] addr, input exp_hit, input [15:0] exp_data, input [8*40-1:0] name); begin
        checkp(0, addr, exp_hit, exp_data, name);
    end endtask

    task fill(input [7:0] addr, input [15:0] data); begin
        @(negedge clk); fill_enable = 1; fill_address = addr; fill_data = data;
        @(negedge clk); fill_enable = 0;
    end endtask

    initial begin
        fill_enable = 0; fill_address = 0; fill_data = 0; lookup_address[0] = 0; lookup_address[1] = 0;
        fill_en[1] = 0; fill_addr[1] = 0; fill_dat[1] = 0;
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

        // Sharing: a fill through port 1 is visible on both ports
        @(negedge clk); fill_en[1] = 1; fill_addr[1] = 8'd6; fill_dat[1] = 16'h6006;
        @(negedge clk); fill_en[1] = 0;
        checkp(0, 8'd6, 1, 16'h6006, "port-1 fill hits on port 0");
        checkp(1, 8'd6, 1, 16'h6006, "port-1 fill hits on port 1");

        // Independent lookups in the same cycle
        fill(8'd1, 16'h1111);
        lookup_address[0] = 8'd1; lookup_address[1] = 8'd2; #1;
        if (cache_hit !== 2'b01 || cache_data[0] !== 16'h1111) begin
            errors++; $display("FAIL independent lookups: hit=%b d0=%h", cache_hit, cache_data[0]);
        end else $display("ok   independent lookups (port 0 hit, port 1 miss)");

        // Two fills in one cycle to different indices: both land
        @(negedge clk); fill_enable = 1; fill_address = 8'd2; fill_data = 16'h2222;
                        fill_en[1] = 1; fill_addr[1] = 8'd3; fill_dat[1] = 16'h3333;
        @(negedge clk); fill_enable = 0; fill_en[1] = 0;
        checkp(1, 8'd2, 1, 16'h2222, "simultaneous fill, port 0 entry");
        checkp(0, 8'd3, 1, 16'h3333, "simultaneous fill, port 1 entry");

        if (errors == 0) $display("ALL PASS");
        else $fatal(1, "%0d FAILURES", errors);
        $finish;
    end
endmodule
