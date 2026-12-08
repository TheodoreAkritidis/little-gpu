`default_nettype none
`timescale 1ns/1ns

// INSTRUCTION CACHE (shared by all cores)
// > Direct-mapped. Index = low bits of the address; each entry stores the full address as its tag
// > One combinational lookup port per core (a hit costs no cycle)
// > One clocked fill port per core: a core's miss returning from program memory fills the entry.
//   With one program-memory channel only one fill happens per cycle; if two ever coincide,
//   the higher port index wins.
// > Lives in gpu.sv and is cleared by the GPU reset (not the per-block core reset),
//   so later blocks of the same kernel start warm.
module icache #(
    parameter ADDR_BITS = 8,
    parameter DATA_BITS = 16,
    parameter ENTRIES = 32,
    parameter NUM_PORTS = 2
) (
    input wire clk,
    input wire reset,

    // Lookup (combinational), one per port
    input wire [ADDR_BITS-1:0] lookup_address [NUM_PORTS-1:0],
    output wire [NUM_PORTS-1:0] cache_hit,
    output wire [DATA_BITS-1:0] cache_data [NUM_PORTS-1:0],

    // Fill (clocked), one per port
    input wire [NUM_PORTS-1:0] fill_enable,
    input wire [ADDR_BITS-1:0] fill_address [NUM_PORTS-1:0],
    input wire [DATA_BITS-1:0] fill_data [NUM_PORTS-1:0]
);
    localparam INDEX_BITS = $clog2(ENTRIES);

    reg                 entry_valid [0:ENTRIES-1];
    reg [ADDR_BITS-1:0] entry_tag   [0:ENTRIES-1];
    reg [DATA_BITS-1:0] entry_data  [0:ENTRIES-1];

    genvar p;
    generate
        for (p = 0; p < NUM_PORTS; p = p + 1) begin : lookups
            wire [INDEX_BITS-1:0] lookup_index = lookup_address[p][INDEX_BITS-1:0];
            assign cache_hit[p]  = entry_valid[lookup_index] && (entry_tag[lookup_index] == lookup_address[p]);
            assign cache_data[p] = entry_data[lookup_index];
        end
    endgenerate

    integer k, f;
    always @(posedge clk) begin
        if (reset) begin
            for (k = 0; k < ENTRIES; k = k + 1) begin
                entry_valid[k] <= 1'b0;
            end
        end else begin
            for (f = 0; f < NUM_PORTS; f = f + 1) begin
                if (fill_enable[f]) begin
                    entry_valid[fill_address[f][INDEX_BITS-1:0]] <= 1'b1;
                    entry_tag[fill_address[f][INDEX_BITS-1:0]]   <= fill_address[f];
                    entry_data[fill_address[f][INDEX_BITS-1:0]]  <= fill_data[f];
                end
            end
        end
    end
endmodule
