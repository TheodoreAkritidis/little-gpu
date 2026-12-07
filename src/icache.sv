`default_nettype none
`timescale 1ns/1ns

// INSTRUCTION CACHE
// > Direct-mapped, one per core (inside the fetcher)
// > Index = low bits of the address; each entry stores the full address as its tag
// > Lookup is combinational (a hit costs no cycle); fill is clocked (on a miss returning from memory)
// > Cleared on reset. The core is reset between blocks, so each block starts cold.
module icache #(
    parameter ADDR_BITS = 8,
    parameter DATA_BITS = 16,
    parameter ENTRIES = 32
) (
    input wire clk,
    input wire reset,

    // Lookup (combinational)
    input wire [ADDR_BITS-1:0] lookup_address,
    output wire cache_hit,
    output wire [DATA_BITS-1:0] cache_data,

    // Fill (clocked)
    input wire fill_enable,
    input wire [ADDR_BITS-1:0] fill_address,
    input wire [DATA_BITS-1:0] fill_data
);
    localparam INDEX_BITS = $clog2(ENTRIES);

    reg                 entry_valid [0:ENTRIES-1];
    reg [ADDR_BITS-1:0] entry_tag   [0:ENTRIES-1];
    reg [DATA_BITS-1:0] entry_data  [0:ENTRIES-1];

    wire [INDEX_BITS-1:0] lookup_index = lookup_address[INDEX_BITS-1:0];
    wire [INDEX_BITS-1:0] fill_index   = fill_address[INDEX_BITS-1:0];

    assign cache_hit  = entry_valid[lookup_index] && (entry_tag[lookup_index] == lookup_address);
    assign cache_data = entry_data[lookup_index];

    integer k;
    always @(posedge clk) begin
        if (reset) begin
            for (k = 0; k < ENTRIES; k = k + 1) begin
                entry_valid[k] <= 1'b0;
            end
        end else if (fill_enable) begin
            entry_valid[fill_index] <= 1'b1;
            entry_tag[fill_index]   <= fill_address;
            entry_data[fill_index]  <= fill_data;
        end
    end
endmodule
