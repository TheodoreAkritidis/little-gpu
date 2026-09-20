// =====================
// src/lsu.sv (UPDATED)
// =====================
`default_nettype none
`timescale 1ns/1ns

// LOAD-STORE UNIT
// > Handles asynchronous memory load and store operations and waits for response
// > Each thread in each core has it's own LSU
// > LDR, STR instructions are executed here
module lsu (
    input wire clk,
    input wire reset,
    input wire enable, // If current block has less threads then block size, some LSUs will be inactive

    // State
    input reg [2:0] core_state,

    // Memory Control Sgiansl
    input reg decoded_mem_read_enable,
    input reg decoded_mem_write_enable,

    // Registers
    input reg [7:0] rs,
    input reg [7:0] rt,

    // Data Memory (GLOBAL)
    output reg mem_read_valid,
    output reg [7:0] mem_read_address,
    input reg mem_read_ready,
    input reg [7:0] mem_read_data,
    output reg mem_write_valid,
    output reg [7:0] mem_write_address,
    output reg [7:0] mem_write_data,
    input reg mem_write_ready,

    // CHANGE: shared memory interface (per-core scratchpad)
    input  wire [7:0] shared_read_data,
    output reg        shared_read_valid,
    output reg        shared_write_valid,
    output reg [6:0]  shared_write_address,
    output reg [7:0]  shared_write_data,
    // CHANGE: end

    // CHANGE: request pulses for accurate global access counting (1 per issued request)
    output reg global_read_req,
    output reg global_write_req,
    // CHANGE: end

    // LSU Outputs
    output reg [1:0] lsu_state,
    output reg [7:0] lsu_out
);

    localparam IDLE = 2'b00, REQUESTING = 2'b01, WAITING = 2'b10, DONE = 2'b11;

    // CHANGE: address space select (rs[7] == 1 => shared memory, else global)
    wire is_shared_addr = rs[7];
    // CHANGE: end

    always @(posedge clk) begin
        if (reset) begin
            lsu_state <= IDLE;
            lsu_out <= 0;

            mem_read_valid <= 0;
            mem_read_address <= 0;

            mem_write_valid <= 0;
            mem_write_address <= 0;
            mem_write_data <= 0;

            // CHANGE: reset shared + pulse outputs
            shared_read_valid <= 0;
            shared_write_valid <= 0;
            shared_write_address <= 0;
            shared_write_data <= 0;

            global_read_req <= 0;
            global_write_req <= 0;
            // CHANGE: end

        end else if (enable) begin

            // CHANGE: make request counters true 1-cycle pulses
            global_read_req <= 0;
            global_write_req <= 0;
            // CHANGE: end

            // =========================
            // LOAD (LDR)
            // =========================
            if (decoded_mem_read_enable) begin
                case (lsu_state)
                    IDLE: begin
                        // Only read when core_state = REQUEST
                        if (core_state == 3'b011) begin
                            lsu_state <= REQUESTING;
                        end
                    end

                    REQUESTING: begin
                        // CHANGE: shared-memory load bypasses global memory controller
                        if (is_shared_addr) begin
                            // "complete" load from scratchpad
                            lsu_out <= shared_read_data;
                            shared_read_valid <= 1; // stays high until DONE clears it
                            mem_read_valid <= 0;
                            lsu_state <= DONE;
                        end else begin
                            // original global path
                            mem_read_valid <= 1;
                            mem_read_address <= rs;
                            lsu_state <= WAITING;

                            // CHANGE: count global request once when issued
                            global_read_req <= 1;
                            // CHANGE: end
                        end
                        // CHANGE: end
                    end

                    WAITING: begin
                        if (mem_read_ready == 1) begin
                            mem_read_valid <= 0;
                            lsu_out <= mem_read_data;
                            lsu_state <= DONE;
                        end
                    end

                    DONE: begin
                        // CHANGE: clear shared read pulse
                        shared_read_valid <= 0;
                        // CHANGE: end

                        // Reset when core_state = UPDATE
                        if (core_state == 3'b110) begin
                            lsu_state <= IDLE;
                        end
                    end
                endcase
            end

            // =========================
            // STORE (STR)
            // =========================
            if (decoded_mem_write_enable) begin
                case (lsu_state)
                    IDLE: begin
                        // Only write when core_state = REQUEST
                        if (core_state == 3'b011) begin
                            lsu_state <= REQUESTING;
                        end
                    end

                    REQUESTING: begin
                        // CHANGE: shared-memory store bypasses global memory controller
                        if (is_shared_addr) begin
                            shared_write_valid <= 1;          // visible for at least one cycle
                            shared_write_address <= rs[6:0];
                            shared_write_data <= rt;

                            mem_write_valid <= 0;
                            lsu_state <= DONE;
                        end else begin
                            // original global path
                            mem_write_valid <= 1;
                            mem_write_address <= rs;
                            mem_write_data <= rt;
                            lsu_state <= WAITING;

                            // CHANGE: count global request once when issued
                            global_write_req <= 1;
                            // CHANGE: end
                        end
                        // CHANGE: end
                    end

                    WAITING: begin
                        if (mem_write_ready) begin
                            mem_write_valid <= 0;
                            lsu_state <= DONE;
                        end
                    end

                    DONE: begin
                        // CHANGE: clear shared write pulse
                        shared_write_valid <= 0;
                        // CHANGE: end

                        // Reset when core_state = UPDATE
                        if (core_state == 3'b110) begin
                            lsu_state <= IDLE;
                        end
                    end
                endcase
            end
        end
    end
endmodule
