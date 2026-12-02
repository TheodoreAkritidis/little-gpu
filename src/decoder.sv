`default_nettype none
`timescale 1ns/1ns

// INSTRUCTION DECODER
// > Decodes an instruction into the control signals necessary to execute it
// > Each core has it's own decoder
module decoder (
    input reg [15:0] instruction,
    
    // Instruction Signals
    output reg [3:0] decoded_rd_address,
    output reg [3:0] decoded_rs_address,
    output reg [3:0] decoded_rt_address,
    output reg [2:0] decoded_nzp,
    output reg [7:0] decoded_immediate,
    
    // Control Signals
    output reg decoded_reg_write_enable,           // Enable writing to a register
    output reg decoded_mem_read_enable,            // Enable reading from memory
    output reg decoded_mem_write_enable,           // Enable writing to memory
    output reg decoded_nzp_write_enable,           // Enable writing to NZP register
    output reg [1:0] decoded_reg_input_mux,        // Select input to register
    output reg [1:0] decoded_alu_arithmetic_mux,   // Select arithmetic operation
    output reg decoded_alu_output_mux,             // Select operation in ALU
    output reg decoded_pc_mux,                     // Select source of next PC

    // Return (finished executing thread)
    output reg decoded_ret
);
    localparam NOP = 4'b0000,
        BRnzp = 4'b0001,
        CMP = 4'b0010,
        ADD = 4'b0011,
        SUB = 4'b0100,
        MUL = 4'b0101,
        DIV = 4'b0110,
        LDR = 4'b0111,
        STR = 4'b1000,
        CONST = 4'b1001,
        RET = 4'b1111;

     always @(*) begin
        // Fields: always extracted
        decoded_rd_address = instruction[11:8];
        decoded_rs_address = instruction[7:4];
        decoded_rt_address = instruction[3:0];
        decoded_immediate  = instruction[7:0];
        decoded_nzp        = instruction[11:9];

        // Controls: default off (also what NOP / a 16'b0 bubble decodes to)
        decoded_reg_write_enable   = 1'b0;
        decoded_mem_read_enable    = 1'b0;
        decoded_mem_write_enable   = 1'b0;
        decoded_nzp_write_enable   = 1'b0;
        decoded_reg_input_mux      = 2'b00;
        decoded_alu_arithmetic_mux = 2'b00;
        decoded_alu_output_mux     = 1'b0;
        decoded_pc_mux             = 1'b0;
        decoded_ret                = 1'b0;

        case (instruction[15:12])
            NOP:   ;                                    // no-op: all controls stay 0
            BRnzp: decoded_pc_mux = 1'b1;
            CMP:   begin decoded_alu_output_mux = 1'b1; decoded_nzp_write_enable = 1'b1; end
            ADD:   begin decoded_reg_write_enable = 1'b1; decoded_alu_arithmetic_mux = 2'b00; end
            SUB:   begin decoded_reg_write_enable = 1'b1; decoded_alu_arithmetic_mux = 2'b01; end
            MUL:   begin decoded_reg_write_enable = 1'b1; decoded_alu_arithmetic_mux = 2'b10; end
            DIV:   begin decoded_reg_write_enable = 1'b1; decoded_alu_arithmetic_mux = 2'b11; end
            LDR:   begin decoded_reg_write_enable = 1'b1; decoded_reg_input_mux = 2'b01;
                         decoded_mem_read_enable  = 1'b1; end
            STR:   decoded_mem_write_enable = 1'b1;
            CONST: begin decoded_reg_write_enable = 1'b1; decoded_reg_input_mux = 2'b10; end
            RET:   decoded_ret = 1'b1;
            default: ;                                  // unused opcodes 1010–1110: treated as NOP
        endcase
    end
endmodule