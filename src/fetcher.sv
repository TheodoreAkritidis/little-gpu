`default_nettype none
`timescale 1ns/1ns

// INSTRUCTION FETCHER (IF stage)
// > Owns the core's PC and fetches continuously, through the GPU's shared instruction cache
// > Each core has it's own fetcher
// > Hands an instruction to IF/ID when valid_if && id_advance, then
//     - BR : stop and wait for the branch to resolve in EX (no wrong-path fetch, so nothing to squash)
//     - RET: stop for good (until the core is reset for the next block)
//     - else: immediately fetch PC+1
// > Every fetch looks in the cache first:
//     - hit : instruction_if is loaded on the next edge (back-to-back hits = 1 instruction per cycle)
//     - miss, another core is already fetching that address (fill_pending): FILL_WAIT, retry the
//       lookup every cycle until its fill lands (never a duplicate request on the shared channel)
//     - miss otherwise: program-memory handshake (FETCHING); gpu.sv fills the cache from
//       this core's channel when the instruction returns (valid && ready)
module fetcher #(
    parameter PROGRAM_MEM_ADDR_BITS = 8,
    parameter PROGRAM_MEM_DATA_BITS = 16
) (
    input wire clk,
    input wire reset,
    input wire start,                   // core running

    // Pipeline control
    input wire id_advance,              // IF/ID accepts instruction_if this cycle
    input wire branch_resolved,         // a BR resolves this cycle
    input wire branch_taken,
    input wire [7:0] branch_target,

    // Shared instruction cache (in gpu.sv)
    output wire [PROGRAM_MEM_ADDR_BITS-1:0] cache_lookup_address,
    input wire cache_hit,
    input wire [PROGRAM_MEM_DATA_BITS-1:0] cache_data,
    input wire fill_pending,            // another core's request for cache_lookup_address is in flight

    // Program Memory
    output reg mem_read_valid,
    output reg [PROGRAM_MEM_ADDR_BITS-1:0] mem_read_address,
    input wire mem_read_ready,
    input wire [PROGRAM_MEM_DATA_BITS-1:0] mem_read_data,

    // Fetcher Output
    output reg [2:0] fetcher_state,
    output reg [7:0] current_pc,
    output wire valid_if,
    output reg [PROGRAM_MEM_DATA_BITS-1:0] instruction_if
);
    localparam IDLE = 3'b000,           // waiting for start
        FETCHING = 3'b001,              // cache miss: request out, waiting for ready
        FETCHED = 3'b010,               // instruction_if valid, waiting for id_advance
        BRANCH_WAIT = 3'b011,           // handed over a BR, waiting for branch_resolved
        DONE = 3'b100,                  // handed over a RET
        FILL_WAIT = 3'b101;             // miss on an address another core is fetching: wait for its fill

    localparam BRnzp = 4'b0001, RET = 4'b1111;

    assign valid_if = (fetcher_state == FETCHED);

    wire [3:0] opcode_if = instruction_if[15:12];
    wire [7:0] resolved_pc = branch_taken ? branch_target : current_pc;

    // Do we start a fetch this cycle, and from which address?
    reg want_fetch;
    reg [7:0] fetch_pc;
    always @(*) begin
        want_fetch = 1'b0;
        fetch_pc = current_pc;
        case (fetcher_state)
            IDLE: begin
                want_fetch = start;
                fetch_pc = current_pc;
            end
            FETCHED: begin
                want_fetch = id_advance && (opcode_if != BRnzp) && (opcode_if != RET);
                fetch_pc = current_pc + 8'd1;
            end
            BRANCH_WAIT: begin
                want_fetch = branch_resolved;   // current_pc already points at BR+1
                fetch_pc = resolved_pc;
            end
            FILL_WAIT: begin
                want_fetch = 1'b1;              // retry the same address every cycle
                fetch_pc = current_pc;
            end
            default: ;
        endcase
    end

    assign cache_lookup_address = fetch_pc;

    always @(posedge clk) begin
        if (reset) begin
            fetcher_state <= IDLE;
            current_pc <= 0;
            mem_read_valid <= 0;
            mem_read_address <= 0;
            instruction_if <= {PROGRAM_MEM_DATA_BITS{1'b0}};
        end else begin
            case (fetcher_state)
                FETCHING: begin
                    if (mem_read_ready) begin
                        mem_read_valid <= 0;
                        instruction_if <= mem_read_data;
                        fetcher_state <= FETCHED;
                    end
                end
                FETCHED: begin
                    if (id_advance) begin
                        current_pc <= current_pc + 8'd1;
                        if (opcode_if == BRnzp) begin
                            fetcher_state <= BRANCH_WAIT;
                        end else if (opcode_if == RET) begin
                            fetcher_state <= DONE;
                        end
                        // otherwise want_fetch is set: handled below
                    end
                end
                BRANCH_WAIT: begin
                    if (branch_resolved) begin
                        current_pc <= resolved_pc;
                    end
                end
                default: ;  // IDLE and FILL_WAIT (handled below), DONE
            endcase

            // Start a fetch: from the cache on a hit, wait if another core is already fetching it,
            // else from program memory
            if (want_fetch) begin
                if (cache_hit) begin
                    instruction_if <= cache_data;
                    fetcher_state <= FETCHED;
                end else if (fill_pending) begin
                    fetcher_state <= FILL_WAIT;
                end else begin
                    mem_read_valid <= 1;
                    mem_read_address <= fetch_pc;
                    fetcher_state <= FETCHING;
                end
            end
        end
    end
endmodule
