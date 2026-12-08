import cocotb
from cocotb.triggers import RisingEdge
from .helpers.setup import setup
from .helpers.memory import Memory
from .helpers.format import format_cycle
from .helpers.logger import logger

# PARTIAL BLOCK
# Launches 6 threads with 4 threads per block, so block 1 has thread_count = 2:
# threads 2 and 3 of that core are disabled. Each active thread computes C[i] = 3 * A[i]
# with a CMP/BRn loop, so this also checks that a branch is decided correctly when the
# last thread of a block is disabled.
# The disabled threads must not store anything: C[6] and C[7] must keep their sentinel.

THREADS = 6
SENTINEL = 99
MAX_CYCLES = 5000  # fail instead of hanging if a branch goes wrong


@cocotb.test()
async def test_partial_block(dut):
    # Program Memory
    program_memory = Memory(dut=dut, addr_bits=8, data_bits=16, channels=1, name="program")
    program = [
        0b0101000011011110, # MUL R0, %blockIdx, %blockDim
        0b0011000000001111, # ADD R0, R0, %threadIdx         ; i = blockIdx * blockDim + threadIdx
        0b1001000100000000, # CONST R1, #0                   ; baseA
        0b1001001000001000, # CONST R2, #8                   ; baseC
        0b1001001100000011, # CONST R3, #3                   ; N = 3 iterations
        0b1001010000000001, # CONST R4, #1                   ; increment
        0b1001010100000000, # CONST R5, #0                   ; acc = 0
        0b1001011000000000, # CONST R6, #0                   ; k = 0
        0b0011011100010000, # ADD R7, R1, R0                 ; addr(A[i]) = baseA + i
        0b0111011101110000, # LDR R7, R7                     ; R7 = A[i]
                            # LOOP (PC = 10):
        0b0011010101010111, #   ADD R5, R5, R7               ; acc += A[i]
        0b0011011001100100, #   ADD R6, R6, R4               ; k++
        0b0010000001100011, #   CMP R6, R3
        0b0001100000001010, #   BRn LOOP                     ; loop while k < N
        0b0011100000100000, # ADD R8, R2, R0                 ; addr(C[i]) = baseC + i
        0b1000000010000101, # STR R8, R5                     ; C[i] = acc
        0b1111000000000000, # RET
    ]

    # Data Memory
    data_memory = Memory(dut=dut, addr_bits=8, data_bits=8, channels=4, name="data")
    data = [
        1, 2, 3, 4, 5, 6, 7, 8,                     # A[0..7] (A[6], A[7] belong to no thread)
        0, 0, 0, 0, 0, 0, SENTINEL, SENTINEL,       # C[0..7]; C[6], C[7] must stay untouched
    ]

    await setup(
        dut=dut,
        program_memory=program_memory,
        program=program,
        data_memory=data_memory,
        data=data,
        threads=THREADS
    )

    data_memory.display(16)

    cycles = 0
    while dut.done.value != 1:
        assert cycles < MAX_CYCLES, f"Kernel did not finish within {MAX_CYCLES} cycles"

        data_memory.run()
        program_memory.run()

        await cocotb.triggers.ReadOnly()
        format_cycle(dut, cycles)

        await RisingEdge(dut.clk)
        cycles += 1

    logger.info(f"[partial_block] Completed in {cycles} cycles")
    logger.info(f"[partial_block] Program-memory fetches: {program_memory.read_requests}")
    data_memory.display(16)

    for i in range(THREADS):
        expected = 3 * data[i]
        result = data_memory.memory[8 + i]
        assert result == expected, f"C[{i}]: expected {expected}, got {result}"

    for i in range(THREADS, 8):
        result = data_memory.memory[8 + i]
        assert result == SENTINEL, f"C[{i}] written by a disabled thread: expected {SENTINEL}, got {result}"
