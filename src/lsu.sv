`default_nettype none
`timescale 1ns/1ns

// LOAD-STORE UNIT
// > Handles asynchronous memory load and store operations and waits for response
// > Each thread in each core has it's own LSU
// > LDR, STR instructions are executed here
// > Started by a 1-cycle start pulse (no core_state dependency):
//     IDLE/DONE --start--> REQUESTING --> WAITING --ready--> DONE --> IDLE
//   Busy = REQUESTING or WAITING. lsu_out holds its value until the next load.
// > Address map: rs[7] = 0 => GLOBAL memory, rs[7] = 1 => SHARED memory rs[6:0]
module lsu (
    input wire clk,
    input wire reset,
    input wire enable, // If current block has less threads then block size, some LSUs will be inactive

    // Control
    input wire start,               // 1-cycle pulse: begin a new request next cycle
    input wire mem_read_enable,     // LDR (sampled while REQUESTING / WAITING)
    input wire mem_write_enable,    // STR

    // Registers
    input wire [7:0] rs,            // address
    input wire [7:0] rt,            // store data

    // Data Memory (GLOBAL)
    output reg mem_read_valid,
    output reg [7:0] mem_read_address,
    input wire mem_read_ready,
    input wire [7:0] mem_read_data,
    output reg mem_write_valid,
    output reg [7:0] mem_write_address,
    output reg [7:0] mem_write_data,
    input wire mem_write_ready,

    // Shared memory interface (per-core scratchpad)
    input  wire [7:0] shared_read_data,
    output reg        shared_read_valid,    // 1-cycle pulse (stats)
    output reg        shared_write_valid,   // 1-cycle pulse (core commits the write)
    output reg [6:0]  shared_write_address,
    output reg [7:0]  shared_write_data,

    // Request pulses for global access counting (1 per issued request)
    output reg global_read_req,
    output reg global_write_req,

    // LSU Outputs
    output reg [1:0] lsu_state,
    output reg [7:0] lsu_out
);
    localparam IDLE = 2'b00, REQUESTING = 2'b01, WAITING = 2'b10, DONE = 2'b11;

    wire is_shared_addr = rs[7];

    always @(posedge clk) begin
        if (reset) begin
            lsu_state <= IDLE;
            lsu_out <= 0;

            mem_read_valid <= 0;
            mem_read_address <= 0;
            mem_write_valid <= 0;
            mem_write_address <= 0;
            mem_write_data <= 0;

            shared_read_valid <= 0;
            shared_write_valid <= 0;
            shared_write_address <= 0;
            shared_write_data <= 0;

            global_read_req <= 0;
            global_write_req <= 0;
        end else if (enable) begin
            // Pulses default low
            shared_read_valid <= 0;
            shared_write_valid <= 0;
            global_read_req <= 0;
            global_write_req <= 0;

            case (lsu_state)
                IDLE, DONE: begin
                    lsu_state <= start ? REQUESTING : IDLE;
                end

                REQUESTING: begin
                    if (mem_read_enable) begin
                        if (is_shared_addr) begin
                            // Shared load: combinational read, done immediately
                            lsu_out <= shared_read_data;
                            shared_read_valid <= 1;
                            lsu_state <= DONE;
                        end else begin
                            mem_read_valid <= 1;
                            mem_read_address <= rs;
                            global_read_req <= 1;
                            lsu_state <= WAITING;
                        end
                    end else if (mem_write_enable) begin
                        if (is_shared_addr) begin
                            // Shared store: core commits it while shared_write_valid is high
                            shared_write_valid <= 1;
                            shared_write_address <= rs[6:0];
                            shared_write_data <= rt;
                            lsu_state <= DONE;
                        end else begin
                            mem_write_valid <= 1;
                            mem_write_address <= rs;
                            mem_write_data <= rt;
                            global_write_req <= 1;
                            lsu_state <= WAITING;
                        end
                    end else begin
                        lsu_state <= DONE;   // started without a memory op: nothing to do
                    end
                end

                WAITING: begin
                    if (mem_read_valid && mem_read_ready) begin
                        mem_read_valid <= 0;
                        lsu_out <= mem_read_data;
                        lsu_state <= DONE;
                    end
                    if (mem_write_valid && mem_write_ready) begin
                        mem_write_valid <= 0;
                        lsu_state <= DONE;
                    end
                end
            endcase
        end
    end
endmodule
