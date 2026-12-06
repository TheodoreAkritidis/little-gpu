// ======================
// src/core.sv (UPDATED)
// ======================
`default_nettype none
`timescale 1ns/1ns

// COMPUTE CORE
// > Handles processing 1 block at a time
// > The core also has it's own scheduler to manage control flow
// > Each core contains 1 fetcher & decoder, and register files, ALUs, LSUs, PC for each thread
module core #(
    parameter DATA_MEM_ADDR_BITS = 8,
    parameter DATA_MEM_DATA_BITS = 8,
    parameter PROGRAM_MEM_ADDR_BITS = 8,
    parameter PROGRAM_MEM_DATA_BITS = 16,
    parameter THREADS_PER_BLOCK = 4
) (
    input wire clk,
    input wire reset,

    // Kernel Execution
    input wire start,
    output wire done,

    // Block Metadata
    input wire [7:0] block_id,
    input wire [$clog2(THREADS_PER_BLOCK):0] thread_count,

    // Program Memory
    output reg program_mem_read_valid,
    output reg [PROGRAM_MEM_ADDR_BITS-1:0] program_mem_read_address,
    input reg program_mem_read_ready,
    input reg [PROGRAM_MEM_DATA_BITS-1:0] program_mem_read_data,

    // Data Memory
    output reg [THREADS_PER_BLOCK-1:0] data_mem_read_valid,
    output reg [DATA_MEM_ADDR_BITS-1:0] data_mem_read_address [THREADS_PER_BLOCK-1:0],
    input reg [THREADS_PER_BLOCK-1:0] data_mem_read_ready,
    input reg [DATA_MEM_DATA_BITS-1:0] data_mem_read_data [THREADS_PER_BLOCK-1:0],
    output reg [THREADS_PER_BLOCK-1:0] data_mem_write_valid,
    output reg [DATA_MEM_ADDR_BITS-1:0] data_mem_write_address [THREADS_PER_BLOCK-1:0],
    output reg [DATA_MEM_DATA_BITS-1:0] data_mem_write_data [THREADS_PER_BLOCK-1:0],
    input reg [THREADS_PER_BLOCK-1:0] data_mem_write_ready
);

    // State
    reg [2:0] core_state;
    reg [2:0] fetcher_state;
    wire [7:0] current_pc;

    // IF stage / IF/ID
    wire valid_if;
    wire [15:0] instruction_if;
    wire valid_id;
    wire [15:0] instruction_id;

    // Pipeline control
    wire id_advance;
    wire branch_resolved;

    // Branch unit signals
    wire [THREADS_PER_BLOCK-1:0] thread_enable;
    wire [2:0] cmp_result [THREADS_PER_BLOCK-1:0];
    wire [THREADS_PER_BLOCK-1:0] branch_taken;
    reg [7:0] rs[THREADS_PER_BLOCK-1:0];
    reg [7:0] rt[THREADS_PER_BLOCK-1:0];
    reg [1:0] lsu_state[THREADS_PER_BLOCK-1:0];
    reg [7:0] lsu_out[THREADS_PER_BLOCK-1:0];
    reg [7:0] alu_out[THREADS_PER_BLOCK-1:0];

    // CHANGE: per-core shared memory scratchpad + LSU shared wiring + stats
    // Address map convention:
    //   rs[7] = 0 => GLOBAL memory (existing controller)
    //   rs[7] = 1 => SHARED memory, indexed by rs[6:0] (0..127)
    reg [7:0] shared_mem [0:127];

    wire [7:0] shared_read_data [THREADS_PER_BLOCK-1:0];
    wire [THREADS_PER_BLOCK-1:0] shared_read_valid;
    wire [THREADS_PER_BLOCK-1:0] shared_write_valid;
    wire [6:0] shared_write_address [THREADS_PER_BLOCK-1:0];
    wire [7:0] shared_write_data [THREADS_PER_BLOCK-1:0];

    wire global_read_req [THREADS_PER_BLOCK-1:0];
    wire global_write_req[THREADS_PER_BLOCK-1:0];

    reg [31:0] stat_global_reads, stat_global_writes, stat_shared_reads, stat_shared_writes;
    reg done_prev;
    // CHANGE: end

    // Decoded Instruction Signals
    reg [3:0] decoded_rd_address;
    reg [3:0] decoded_rs_address;
    reg [3:0] decoded_rt_address;
    reg [2:0] decoded_nzp;
    reg [7:0] decoded_immediate;

    // Decoded Control Signals
    reg decoded_reg_write_enable;           // Enable writing to a register
    reg decoded_mem_read_enable;            // Enable reading from memory
    reg decoded_mem_write_enable;           // Enable writing to memory
    reg decoded_nzp_write_enable;           // Enable writing to NZP register
    reg [1:0] decoded_reg_input_mux;        // Select input to register
    reg [1:0] decoded_alu_arithmetic_mux;   // Select arithmetic operation
    reg decoded_alu_output_mux;             // Select operation in ALU
    reg decoded_pc_mux;                     // Select source of next PC
    reg decoded_ret;

    // LSU start pulse: one cycle, when a memory instruction issues.
    // Temporary: driven by the multi-cycle scheduler (REQUEST state).
    // Pipeline: becomes "EX/MEM loads a valid LDR/STR".
    wire lsu_start = (core_state == 3'b011) && (decoded_mem_read_enable || decoded_mem_write_enable);

    // Temporary (multi-cycle scheduler): IF/ID accepts in FETCH, a BR resolves in UPDATE.
    // Pipeline: id_advance = !mem_busy && !hazard_stall, branch_resolved = valid_ex && pc_mux_ex && !mem_busy.
    assign id_advance      = (core_state == 3'b001);
    assign branch_resolved = (core_state == 3'b110) && decoded_pc_mux;

    // Fetcher (IF)
    fetcher #(
        .PROGRAM_MEM_ADDR_BITS(PROGRAM_MEM_ADDR_BITS),
        .PROGRAM_MEM_DATA_BITS(PROGRAM_MEM_DATA_BITS)
    ) fetcher_instance (
        .clk(clk),
        .reset(reset),
        .start(start),
        .id_advance(id_advance),
        .branch_resolved(branch_resolved),
        .branch_taken(branch_taken[0]),     // thread 0 decides (no branch divergence yet)
        .branch_target(decoded_immediate),
        .mem_read_valid(program_mem_read_valid),
        .mem_read_address(program_mem_read_address),
        .mem_read_ready(program_mem_read_ready),
        .mem_read_data(program_mem_read_data),
        .fetcher_state(fetcher_state),
        .current_pc(current_pc),
        .valid_if(valid_if),
        .instruction_if(instruction_if)
    );

    // IF/ID
    if_id if_id_instance (
        .clk(clk),
        .en(id_advance),
        .reset(reset),
        .flush(1'b0),
        .valid_if(valid_if),
        .instruction_if(instruction_if),
        .valid_id(valid_id),
        .instruction_id(instruction_id)
    );

    // Decoder (ID)
    decoder decoder_instance (
        .instruction(instruction_id),
        .decoded_rd_address(decoded_rd_address),
        .decoded_rs_address(decoded_rs_address),
        .decoded_rt_address(decoded_rt_address),
        .decoded_nzp(decoded_nzp),
        .decoded_immediate(decoded_immediate),
        .decoded_reg_write_enable(decoded_reg_write_enable),
        .decoded_mem_read_enable(decoded_mem_read_enable),
        .decoded_mem_write_enable(decoded_mem_write_enable),
        .decoded_nzp_write_enable(decoded_nzp_write_enable),
        .decoded_reg_input_mux(decoded_reg_input_mux),
        .decoded_alu_arithmetic_mux(decoded_alu_arithmetic_mux),
        .decoded_alu_output_mux(decoded_alu_output_mux),
        .decoded_pc_mux(decoded_pc_mux),
        .decoded_ret(decoded_ret)
    );

    // Scheduler
    scheduler #(
        .THREADS_PER_BLOCK(THREADS_PER_BLOCK)
    ) scheduler_instance (
        .clk(clk),
        .reset(reset),
        .start(start),
        .fetcher_state(fetcher_state),
        .core_state(core_state),
        .decoded_mem_read_enable(decoded_mem_read_enable),
        .decoded_mem_write_enable(decoded_mem_write_enable),
        .decoded_ret(decoded_ret),
        .lsu_state(lsu_state),
        .done(done)
    );

    // CHANGE: combinational shared memory reads based on each thread's rs[6:0]
    genvar s;
    generate
        for (s = 0; s < THREADS_PER_BLOCK; s = s + 1) begin : shared_reads
            assign shared_read_data[s] = shared_mem[ rs[s][6:0] ];
        end
    endgenerate
    // CHANGE: end

// CHANGE: shared memory commit + access stats (prints when core finishes a block)
integer m;
always @(posedge clk) begin
    if (reset) begin
        for (m = 0; m < 128; m = m + 1) begin
            shared_mem[m] <= 8'b0;
        end

        stat_global_reads <= 0;
        stat_global_writes <= 0;
        stat_shared_reads <= 0;
        stat_shared_writes <= 0;

        done_prev <= 0;
    end else begin
        // CHANGE: accumulate per-cycle increments so multiple threads count correctly
        int inc_gR, inc_gW, inc_sR, inc_sW;
        inc_gR = 0;
        inc_gW = 0;
        inc_sR = 0;
        inc_sW = 0;
        // CHANGE: end

        // Commit shared writes (if multiple writes hit same addr same cycle, lower thread index wins by order)
        for (int t = 0; t < THREADS_PER_BLOCK; t++) begin
            if (shared_write_valid[t]) begin
                shared_mem[ shared_write_address[t] ] <= shared_write_data[t];
                // CHANGE: count shared writes properly
                inc_sW++;
                // CHANGE: end
            end

            // CHANGE: count shared reads properly
            if (shared_read_valid[t]) begin
                inc_sR++;
            end
            // CHANGE: end

            // CHANGE: count global requests properly
            if (global_read_req[t]) begin
                inc_gR++;
            end
            if (global_write_req[t]) begin
                inc_gW++;
            end
            // CHANGE: end
        end

        // CHANGE: apply increments once (avoids nonblocking overwrite)
        stat_global_reads  <= stat_global_reads  + inc_gR;
        stat_global_writes <= stat_global_writes + inc_gW;
        stat_shared_reads  <= stat_shared_reads  + inc_sR;
        stat_shared_writes <= stat_shared_writes + inc_sW;
        // CHANGE: end

        done_prev <= done;
        if (!done_prev && done) begin
            $display("[core] shared/global stats: gR=%0d gW=%0d sR=%0d sW=%0d",
                     stat_global_reads, stat_global_writes, stat_shared_reads, stat_shared_writes);
        end
    end
end
// CHANGE: end



    // Dedicated ALU, LSU, registers, & PC unit for each thread this core has capacity for
    genvar i;
    generate
        for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin : threads

            // ALU
            alu alu_instance (
                .decoded_alu_arithmetic_mux(decoded_alu_arithmetic_mux),
                .decoded_alu_output_mux(decoded_alu_output_mux),
                .rs(rs[i]),
                .rt(rt[i]),
                .alu_out(alu_out[i])
            );

            // LSU (updated ports)
            lsu lsu_instance (
                .clk(clk),
                .reset(reset),
                .enable(i < thread_count),

                .start(lsu_start),
                .mem_read_enable(decoded_mem_read_enable),
                .mem_write_enable(decoded_mem_write_enable),

                .rs(rs[i]),
                .rt(rt[i]),

                .mem_read_valid(data_mem_read_valid[i]),
                .mem_read_address(data_mem_read_address[i]),
                .mem_read_ready(data_mem_read_ready[i]),
                .mem_read_data(data_mem_read_data[i]),
                .mem_write_valid(data_mem_write_valid[i]),
                .mem_write_address(data_mem_write_address[i]),
                .mem_write_data(data_mem_write_data[i]),
                .mem_write_ready(data_mem_write_ready[i]),

                // CHANGE: shared memory connections
                .shared_read_data(shared_read_data[i]),
                .shared_read_valid(shared_read_valid[i]),
                .shared_write_valid(shared_write_valid[i]),
                .shared_write_address(shared_write_address[i]),
                .shared_write_data(shared_write_data[i]),
                // CHANGE: end

                // CHANGE: accurate global access request pulses
                .global_read_req(global_read_req[i]),
                .global_write_req(global_write_req[i]),
                // CHANGE: end

                .lsu_state(lsu_state[i]),
                .lsu_out(lsu_out[i])
            );


            // Temporary WB mux (moves to EX/MEM stages in step 2)
            reg [7:0] wb_data;
            always @(*) begin
                case (decoded_reg_input_mux)
                    2'b01:   wb_data = lsu_out[i];
                    2'b10:   wb_data = decoded_immediate;
                    default: wb_data = alu_out[i];
                endcase
            end

            // Register File
            registers #(
                .THREADS_PER_BLOCK(THREADS_PER_BLOCK),
                .THREAD_ID(i),
                .DATA_BITS(DATA_MEM_DATA_BITS)
            ) register_instance (
                .clk(clk),
                .reset(reset),
                .enable(i < thread_count),
                .block_id(block_id),
                .rs_addr(decoded_rs_address),
                .rt_addr(decoded_rt_address),
                .rd_addr(decoded_rd_address),
                .we(decoded_reg_write_enable && core_state == 3'b110),
                .rs(rs[i]),
                .rt(rt[i]),
                .wd(wb_data)
            );

            // Per-thread inputs to the branch unit
            assign thread_enable[i] = (i < thread_count);
            assign cmp_result[i]    = alu_out[i][2:0];
        end
    endgenerate

    // Branch unit: one per core, one NZP register per thread
    branch #(
        .THREADS_PER_BLOCK(THREADS_PER_BLOCK)
    ) branch_instance (
        .clk(clk),
        .reset(reset),
        .thread_enable(thread_enable),
        .cmp_result(cmp_result),
        .nzp_write_enable(decoded_nzp_write_enable && core_state == 3'b110), // CMP, in UPDATE
        .is_branch(decoded_pc_mux),
        .nzp_cond(decoded_nzp),
        .taken(branch_taken)
    );
endmodule
