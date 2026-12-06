`default_nettype none
`timescale 1ns/1ns

// INSTRUCTION FETCHER (IF stage)
// > Owns the core's PC and fetches continuously from program memory
// > Each core has it's own fetcher
// > Hands an instruction to IF/ID when valid_if && id_advance, then
//     - BR : stop and wait for the branch to resolve in EX (no wrong-path fetch, so nothing to squash)
//     - RET: stop for good (until the core is reset for the next block)
//     - else: immediately request PC+1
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
        FETCHING = 3'b001,              // request out, waiting for ready
        FETCHED = 3'b010,               // instruction_if valid, waiting for id_advance
        BRANCH_WAIT = 3'b011,           // handed over a BR, waiting for branch_resolved
        DONE = 3'b100;                  // handed over a RET

    localparam BRnzp = 4'b0001, RET = 4'b1111;

    assign valid_if = (fetcher_state == FETCHED);

    wire [3:0] opcode_if = instruction_if[15:12];
    wire [7:0] resolved_pc = branch_taken ? branch_target : current_pc;

    always @(posedge clk) begin
        if (reset) begin
            fetcher_state <= IDLE;
            current_pc <= 0;
            mem_read_valid <= 0;
            mem_read_address <= 0;
            instruction_if <= {PROGRAM_MEM_DATA_BITS{1'b0}};
        end else begin
            case (fetcher_state)
                IDLE: begin
                    if (start) begin
                        mem_read_valid <= 1;
                        mem_read_address <= current_pc;
                        fetcher_state <= FETCHING;
                    end
                end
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
                        end else begin
                            mem_read_valid <= 1;
                            mem_read_address <= current_pc + 8'd1;
                            fetcher_state <= FETCHING;
                        end
                    end
                end
                BRANCH_WAIT: begin
                    // current_pc already points at BR+1
                    if (branch_resolved) begin
                        current_pc <= resolved_pc;
                        mem_read_valid <= 1;
                        mem_read_address <= resolved_pc;
                        fetcher_state <= FETCHING;
                    end
                end
                DONE: begin
                    // no-op
                end
            endcase
        end
    end
endmodule
