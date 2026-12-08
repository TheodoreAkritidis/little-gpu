`default_nettype none
`timescale 1ns/1ns

// COMPUTE CORE
// > Handles processing 1 block at a time
// > 5-stage in-order pipeline: IF / ID / EX / MEM / WB (phase 2: forwarding, no register stalls)
// > Each core contains 1 fetcher, decoder, forward unit and branch unit,
//   and a register file, ALU and LSU for each thread
// > Register hazards are resolved by forwarding, so hazard_stall is tied to 0:
//     - forward unit: EX picks each operand from MEM (newest) or WB, else the ID-read value
//     - register file: a producer in WB feeds a consumer in ID via write-through bypass
//     - no load-use stall: mem_busy freezes EX/EX-MEM until lsu_out is ready, so the MEM
//       forward (wb_result_mem == lsu_out for a load) is fresh when the consumer latches
//   The hazard unit is retained but unused (drives hazard_stall_unused) for comparison.
// > Stall control:
//     mem_busy     = a valid LDR/STR in MEM whose LSUs haven't all finished
//     hazard_stall = 0 (forwarding)
//
//     reg    | en                            | flush
//     IF/ID  | id_advance (!mem_busy)        | 0   (fetcher never fetches past a BR)
//     ID/EX  | !mem_busy                     | 0
//     EX/MEM | !mem_busy                     | 0
//     MEM/WB | !mem_busy                     | 0   (hold during mem_busy to keep WB forward alive)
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
    output reg done,

    // Block Metadata
    input wire [7:0] block_id,
    input wire [$clog2(THREADS_PER_BLOCK):0] thread_count,

    // Program Memory
    output reg program_mem_read_valid,
    output reg [PROGRAM_MEM_ADDR_BITS-1:0] program_mem_read_address,
    input reg program_mem_read_ready,
    input reg [PROGRAM_MEM_DATA_BITS-1:0] program_mem_read_data,

    // Shared instruction cache (in gpu.sv)
    output wire [PROGRAM_MEM_ADDR_BITS-1:0] icache_lookup_address,
    input wire icache_hit,
    input wire [PROGRAM_MEM_DATA_BITS-1:0] icache_data,
    input wire icache_fill_pending,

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
    // ------------------------------------------------------------------
    // Signals
    // ------------------------------------------------------------------

    // Pipeline control
    wire mem_busy;
    // Forwarding removes every register-hazard stall, so hazard_stall is tied to 0.
    // The hazard unit is kept (driving hazard_stall_unused) so make unit_hazard still
    // builds and the two modes can be compared; the name hazard_stall is kept for format.py.
    wire hazard_stall = 1'b0;
    wire hazard_stall_unused;
    wire id_advance;
    wire branch_resolved;

    // IF
    wire [2:0] fetcher_state;
    wire [7:0] current_pc;
    wire valid_if;
    wire [15:0] instruction_if;

    // ID
    wire valid_id;
    wire [15:0] instruction_id;
    wire [3:0] rd_id, rs_addr_id, rt_addr_id;
    wire [2:0] nzp_cond_id;
    wire [7:0] immediate_id;
    wire reg_write_enable_id, mem_read_enable_id, mem_write_enable_id, nzp_write_enable_id;
    wire [1:0] reg_input_mux_id, alu_arithmetic_mux_id;
    wire alu_output_mux_id, pc_mux_id, ret_id;
    wire [7:0] rs_data_id [THREADS_PER_BLOCK-1:0];
    wire [7:0] rt_data_id [THREADS_PER_BLOCK-1:0];

    // EX
    wire valid_ex;
    wire reg_write_enable_ex, mem_read_enable_ex, mem_write_enable_ex, nzp_write_enable_ex;
    wire [1:0] reg_input_mux_ex, alu_arithmetic_mux_ex;
    wire alu_output_mux_ex, pc_mux_ex, ret_ex;
    wire [3:0] rd_ex, rs_addr_ex, rt_addr_ex;
    wire [2:0] nzp_cond_ex;
    wire [7:0] immediate_ex;
    wire [7:0] rs_data_ex [THREADS_PER_BLOCK-1:0];
    wire [7:0] rt_data_ex [THREADS_PER_BLOCK-1:0];
    wire [7:0] alu_out [THREADS_PER_BLOCK-1:0];
    wire [7:0] ex_result_ex [THREADS_PER_BLOCK-1:0];
    wire [2:0] cmp_result [THREADS_PER_BLOCK-1:0];
    wire [THREADS_PER_BLOCK-1:0] branch_taken;
    wire [THREADS_PER_BLOCK-1:0] thread_enable;

    // Forwarding (one select per core; forwarded operands per thread)
    wire [1:0] rs_fwd_sel_ex, rt_fwd_sel_ex;
    wire [7:0] rs_fwd_ex [THREADS_PER_BLOCK-1:0];
    wire [7:0] rt_fwd_ex [THREADS_PER_BLOCK-1:0];

    // MEM
    wire valid_mem;
    wire reg_write_enable_mem, mem_read_enable_mem, mem_write_enable_mem, ret_mem;
    wire [3:0] rd_mem;
    wire [7:0] ex_result_mem [THREADS_PER_BLOCK-1:0];
    wire [7:0] rs_data_mem [THREADS_PER_BLOCK-1:0];
    wire [7:0] rt_data_mem [THREADS_PER_BLOCK-1:0];
    wire [7:0] wb_result_mem [THREADS_PER_BLOCK-1:0];
    wire [1:0] lsu_state [THREADS_PER_BLOCK-1:0];
    wire [7:0] lsu_out [THREADS_PER_BLOCK-1:0];
    wire [THREADS_PER_BLOCK-1:0] lsu_busy;
    wire lsu_start;

    // WB
    wire valid_wb;
    wire reg_write_enable_wb, ret_wb;
    wire [3:0] rd_wb;
    wire [7:0] wb_result_wb [THREADS_PER_BLOCK-1:0];

    // Shared memory scratchpad (per core)
    // Address map: rs[7] = 0 => GLOBAL memory, rs[7] = 1 => SHARED memory rs[6:0] (0..127)
    reg [7:0] shared_mem [0:127];
    wire [7:0] shared_read_data [THREADS_PER_BLOCK-1:0];
    wire [THREADS_PER_BLOCK-1:0] shared_read_valid;
    wire [THREADS_PER_BLOCK-1:0] shared_write_valid;
    wire [6:0] shared_write_address [THREADS_PER_BLOCK-1:0];
    wire [7:0] shared_write_data [THREADS_PER_BLOCK-1:0];
    wire global_read_req [THREADS_PER_BLOCK-1:0];
    wire global_write_req [THREADS_PER_BLOCK-1:0];

    reg [31:0] stat_global_reads, stat_global_writes, stat_shared_reads, stat_shared_writes;
    reg done_prev;

    // ------------------------------------------------------------------
    // Pipeline control
    // ------------------------------------------------------------------
    assign mem_busy        = valid_mem && (mem_read_enable_mem || mem_write_enable_mem) && (|lsu_busy);
    assign id_advance      = !mem_busy && !hazard_stall;
    // EX side effects act once, on the cycle the instruction leaves EX (not while frozen by mem_busy)
    assign branch_resolved = valid_ex && pc_mux_ex && !mem_busy;
    // Start the LSUs on the cycle EX/MEM loads a valid LDR/STR
    assign lsu_start       = valid_ex && (mem_read_enable_ex || mem_write_enable_ex) && !mem_busy;

    // ------------------------------------------------------------------
    // IF
    // ------------------------------------------------------------------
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
        .branch_target(immediate_ex),
        .cache_lookup_address(icache_lookup_address),
        .cache_hit(icache_hit),
        .cache_data(icache_data),
        .fill_pending(icache_fill_pending),
        .mem_read_valid(program_mem_read_valid),
        .mem_read_address(program_mem_read_address),
        .mem_read_ready(program_mem_read_ready),
        .mem_read_data(program_mem_read_data),
        .fetcher_state(fetcher_state),
        .current_pc(current_pc),
        .valid_if(valid_if),
        .instruction_if(instruction_if)
    );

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

    // ------------------------------------------------------------------
    // ID: decoder, register file read (per thread, in the generate below), hazard unit
    // ------------------------------------------------------------------
    decoder decoder_instance (
        .instruction(instruction_id),
        .decoded_rd_address(rd_id),
        .decoded_rs_address(rs_addr_id),
        .decoded_rt_address(rt_addr_id),
        .decoded_nzp(nzp_cond_id),
        .decoded_immediate(immediate_id),
        .decoded_reg_write_enable(reg_write_enable_id),
        .decoded_mem_read_enable(mem_read_enable_id),
        .decoded_mem_write_enable(mem_write_enable_id),
        .decoded_nzp_write_enable(nzp_write_enable_id),
        .decoded_reg_input_mux(reg_input_mux_id),
        .decoded_alu_arithmetic_mux(alu_arithmetic_mux_id),
        .decoded_alu_output_mux(alu_output_mux_id),
        .decoded_pc_mux(pc_mux_id),
        .decoded_ret(ret_id)
    );

    hazard hazard_instance (
        .valid_id(valid_id),
        .instruction_id(instruction_id),
        .valid_ex(valid_ex),
        .reg_write_enable_ex(reg_write_enable_ex),
        .rd_ex(rd_ex),
        .valid_mem(valid_mem),
        .reg_write_enable_mem(reg_write_enable_mem),
        .rd_mem(rd_mem),
        .valid_wb(valid_wb),
        .reg_write_enable_wb(reg_write_enable_wb),
        .rd_wb(rd_wb),
        .hazard_stall(hazard_stall_unused)
    );

    id_ex #(.THREADS_PER_BLOCK(THREADS_PER_BLOCK)) id_ex_instance (
        .clk(clk),
        .en(!mem_busy),
        .reset(reset),
        .flush(hazard_stall),
        .valid_id(valid_id),
        .reg_write_enable_id(reg_write_enable_id),
        .mem_read_enable_id(mem_read_enable_id),
        .mem_write_enable_id(mem_write_enable_id),
        .nzp_write_enable_id(nzp_write_enable_id),
        .reg_input_mux_id(reg_input_mux_id),
        .alu_arithmetic_mux_id(alu_arithmetic_mux_id),
        .alu_output_mux_id(alu_output_mux_id),
        .pc_mux_id(pc_mux_id),
        .ret_id(ret_id),
        .rd_id(rd_id),
        .rs_addr_id(rs_addr_id),
        .rt_addr_id(rt_addr_id),
        .nzp_cond_id(nzp_cond_id),
        .immediate_id(immediate_id),
        .rs_data_id(rs_data_id),
        .rt_data_id(rt_data_id),
        .valid_ex(valid_ex),
        .reg_write_enable_ex(reg_write_enable_ex),
        .mem_read_enable_ex(mem_read_enable_ex),
        .mem_write_enable_ex(mem_write_enable_ex),
        .nzp_write_enable_ex(nzp_write_enable_ex),
        .reg_input_mux_ex(reg_input_mux_ex),
        .alu_arithmetic_mux_ex(alu_arithmetic_mux_ex),
        .alu_output_mux_ex(alu_output_mux_ex),
        .pc_mux_ex(pc_mux_ex),
        .ret_ex(ret_ex),
        .rd_ex(rd_ex),
        .rs_addr_ex(rs_addr_ex),
        .rt_addr_ex(rt_addr_ex),
        .nzp_cond_ex(nzp_cond_ex),
        .immediate_ex(immediate_ex),
        .rs_data_ex(rs_data_ex),
        .rt_data_ex(rt_data_ex)
    );

    // ------------------------------------------------------------------
    // EX: forwarding + ALU + ex_result mux (per thread, in the generate below), branch unit
    // ------------------------------------------------------------------
    forward forward_instance (
        .rs_addr_ex(rs_addr_ex),
        .rt_addr_ex(rt_addr_ex),
        .valid_mem(valid_mem),
        .reg_write_enable_mem(reg_write_enable_mem),
        .rd_mem(rd_mem),
        .valid_wb(valid_wb),
        .reg_write_enable_wb(reg_write_enable_wb),
        .rd_wb(rd_wb),
        .rs_fwd_sel_ex(rs_fwd_sel_ex),
        .rt_fwd_sel_ex(rt_fwd_sel_ex)
    );

    branch #(
        .THREADS_PER_BLOCK(THREADS_PER_BLOCK)
    ) branch_instance (
        .clk(clk),
        .reset(reset),
        .thread_enable(thread_enable),
        .cmp_result(cmp_result),
        .nzp_write_enable(valid_ex && nzp_write_enable_ex && !mem_busy),   // CMP leaving EX
        .is_branch(pc_mux_ex),
        .nzp_cond(nzp_cond_ex),
        .taken(branch_taken)
    );

    ex_mem #(.THREADS_PER_BLOCK(THREADS_PER_BLOCK)) ex_mem_instance (
        .clk(clk),
        .en(!mem_busy),
        .reset(reset),
        .flush(1'b0),
        .valid_ex(valid_ex),
        .reg_write_enable_ex(reg_write_enable_ex),
        .mem_read_enable_ex(mem_read_enable_ex),
        .mem_write_enable_ex(mem_write_enable_ex),
        .ret_ex(ret_ex),
        .rd_ex(rd_ex),
        .ex_result_ex(ex_result_ex),
        .rs_data_ex(rs_fwd_ex),   // forwarded: LDR/STR address must see forwarded value
        .rt_data_ex(rt_fwd_ex),   // forwarded: STR data must see forwarded value
        .valid_mem(valid_mem),
        .reg_write_enable_mem(reg_write_enable_mem),
        .mem_read_enable_mem(mem_read_enable_mem),
        .mem_write_enable_mem(mem_write_enable_mem),
        .ret_mem(ret_mem),
        .rd_mem(rd_mem),
        .ex_result_mem(ex_result_mem),
        .rs_data_mem(rs_data_mem),
        .rt_data_mem(rt_data_mem)
    );

    // ------------------------------------------------------------------
    // MEM: LSU + wb_result mux (per thread, in the generate below), shared memory
    // ------------------------------------------------------------------
    mem_wb #(.THREADS_PER_BLOCK(THREADS_PER_BLOCK)) mem_wb_instance (
        .clk(clk),
        // Hold (don't flush) during mem_busy so a producer stays in WB and keeps forwarding
        // while its consumer is frozen behind a busy load. Rewriting the same value is harmless.
        .en(!mem_busy),
        .reset(reset),
        .flush(1'b0),
        .valid_mem(valid_mem),
        .reg_write_enable_mem(reg_write_enable_mem),
        .ret_mem(ret_mem),
        .rd_mem(rd_mem),
        .wb_result_mem(wb_result_mem),
        .valid_wb(valid_wb),
        .reg_write_enable_wb(reg_write_enable_wb),
        .ret_wb(ret_wb),
        .rd_wb(rd_wb),
        .wb_result_wb(wb_result_wb)
    );

    // ------------------------------------------------------------------
    // WB: register file write (per thread, in the generate below), done
    // ------------------------------------------------------------------
    // RET reaching WB means every older instruction (including stores) has finished.
    // Sticky until the core is reset for the next block.
    always @(posedge clk) begin
        if (reset) begin
            done <= 1'b0;
        end else if (valid_wb && ret_wb) begin
            done <= 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Per-thread datapath
    // ------------------------------------------------------------------
    genvar i;
    generate
        for (i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin : threads
            assign thread_enable[i] = (i < thread_count);

            // ID read ports / WB write port
            registers #(
                .THREADS_PER_BLOCK(THREADS_PER_BLOCK),
                .THREAD_ID(i),
                .DATA_BITS(DATA_MEM_DATA_BITS)
            ) register_instance (
                .clk(clk),
                .reset(reset),
                .enable(thread_enable[i]),
                .block_id(block_id),
                .rs_addr(rs_addr_id),
                .rt_addr(rt_addr_id),
                .rs(rs_data_id[i]),
                .rt(rt_data_id[i]),
                .we(valid_wb && reg_write_enable_wb),
                .rd_addr(rd_wb),
                .wd(wb_result_wb[i])
            );

            // EX: forwarded operands (register file / MEM / WB), per thread.
            // MEM source is wb_result_mem (= lsu_out for a load), so loads forward too.
            assign rs_fwd_ex[i] = (rs_fwd_sel_ex == 2'd1) ? wb_result_mem[i] :
                                  (rs_fwd_sel_ex == 2'd2) ? wb_result_wb[i]  :
                                                            rs_data_ex[i];
            assign rt_fwd_ex[i] = (rt_fwd_sel_ex == 2'd1) ? wb_result_mem[i] :
                                  (rt_fwd_sel_ex == 2'd2) ? wb_result_wb[i]  :
                                                            rt_data_ex[i];

            alu alu_instance (
                .decoded_alu_arithmetic_mux(alu_arithmetic_mux_ex),
                .decoded_alu_output_mux(alu_output_mux_ex),
                .rs(rs_fwd_ex[i]),
                .rt(rt_fwd_ex[i]),
                .alu_out(alu_out[i])
            );

            assign cmp_result[i]   = alu_out[i][2:0];
            assign ex_result_ex[i] = (reg_input_mux_ex == 2'b10) ? immediate_ex : alu_out[i];   // CONST : ALU

            // MEM
            assign shared_read_data[i] = shared_mem[rs_data_mem[i][6:0]];

            lsu lsu_instance (
                .clk(clk),
                .reset(reset),
                .enable(thread_enable[i]),
                .start(lsu_start),
                .mem_read_enable(mem_read_enable_mem),
                .mem_write_enable(mem_write_enable_mem),
                .rs(rs_data_mem[i]),
                .rt(rt_data_mem[i]),
                .mem_read_valid(data_mem_read_valid[i]),
                .mem_read_address(data_mem_read_address[i]),
                .mem_read_ready(data_mem_read_ready[i]),
                .mem_read_data(data_mem_read_data[i]),
                .mem_write_valid(data_mem_write_valid[i]),
                .mem_write_address(data_mem_write_address[i]),
                .mem_write_data(data_mem_write_data[i]),
                .mem_write_ready(data_mem_write_ready[i]),
                .shared_read_data(shared_read_data[i]),
                .shared_read_valid(shared_read_valid[i]),
                .shared_write_valid(shared_write_valid[i]),
                .shared_write_address(shared_write_address[i]),
                .shared_write_data(shared_write_data[i]),
                .global_read_req(global_read_req[i]),
                .global_write_req(global_write_req[i]),
                .lsu_state(lsu_state[i]),
                .lsu_out(lsu_out[i])
            );

            assign lsu_busy[i]      = (lsu_state[i] == 2'b01) || (lsu_state[i] == 2'b10);   // REQUESTING / WAITING
            assign wb_result_mem[i] = mem_read_enable_mem ? lsu_out[i] : ex_result_mem[i];   // LDR : EX result
        end
    endgenerate

    // ------------------------------------------------------------------
    // Shared memory commit + access stats (prints when core finishes a block)
    // ------------------------------------------------------------------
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
            // Accumulate per-cycle increments so multiple threads count correctly
            int inc_gR, inc_gW, inc_sR, inc_sW;
            inc_gR = 0;
            inc_gW = 0;
            inc_sR = 0;
            inc_sW = 0;

            // Commit shared writes (if multiple writes hit same addr same cycle, the last thread wins)
            for (int t = 0; t < THREADS_PER_BLOCK; t++) begin
                if (shared_write_valid[t]) begin
                    shared_mem[shared_write_address[t]] <= shared_write_data[t];
                    inc_sW++;
                end
                if (shared_read_valid[t])  inc_sR++;
                if (global_read_req[t])    inc_gR++;
                if (global_write_req[t])   inc_gW++;
            end

            stat_global_reads  <= stat_global_reads  + inc_gR;
            stat_global_writes <= stat_global_writes + inc_gW;
            stat_shared_reads  <= stat_shared_reads  + inc_sR;
            stat_shared_writes <= stat_shared_writes + inc_sW;

            done_prev <= done;
            if (!done_prev && done) begin
                $display("[core] shared/global stats: gR=%0d gW=%0d sR=%0d sW=%0d",
                         stat_global_reads, stat_global_writes, stat_shared_reads, stat_shared_writes);
            end
        end
    end
endmodule
