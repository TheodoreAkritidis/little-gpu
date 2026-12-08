import cocotb
from cocotb.triggers import RisingEdge
from .helpers.setup import setup
from .helpers.memory import Memory
from .helpers.format import format_cycle
from .helpers.logger import logger

@cocotb.test()
async def test_sum4_global(dut):
    """
    Baseline global-memory version.
    Each of 4 threads sums A[0..3] from GLOBAL memory and stores to C[tid].

    Expected behavior:
      - Outputs at data_mem[4..7] all become 10 (1+2+3+4).
      - Global reads are high (each thread reads 4 elements).
        Expected global reads (requests): 4 threads * 4 loads = 16
        Expected global writes (requests): 4 threads * 1 store = 4
      - Shared reads/writes should be 0.
    """

    # Program Memory
    program_memory = Memory(dut=dut, addr_bits=8, data_bits=16, channels=1, name="program")

    program = [
        0b1001000100000000,  # CONST R1, #0           ; acc = 0

        0b1001001000000000,  # CONST R2, #0           ; addr = 0
        0b0111001100100000,  # LDR   R3, R2           ; A[0]
        0b0011000100010011,  # ADD   R1, R1, R3

        0b1001001000000001,  # CONST R2, #1
        0b0111001100100000,  # LDR   R3, R2           ; A[1]
        0b0011000100010011,  # ADD   R1, R1, R3

        0b1001001000000010,  # CONST R2, #2
        0b0111001100100000,  # LDR   R3, R2           ; A[2]
        0b0011000100010011,  # ADD   R1, R1, R3

        0b1001001000000011,  # CONST R2, #3
        0b0111001100100000,  # LDR   R3, R2           ; A[3]
        0b0011000100010011,  # ADD   R1, R1, R3

        0b1001010000000100,  # CONST R4, #4           ; baseC = 4
        0b0011010001001111,  # ADD   R4, R4, %threadIdx
        0b1000000001000001,  # STR   R4, R1           ; C[tid] = acc

        0b1111000000000000,  # RET
    ]

    # Data Memory
    data_memory = Memory(dut=dut, addr_bits=8, data_bits=8, channels=4, name="data")

    # A[0..3] = 1,2,3,4 and reserve C[0..3] at addresses 4..7
    data = [
        1, 2, 3, 4,
        0, 0, 0, 0
    ]

    # Device Control
    threads = 4

    await setup(
        dut=dut,
        program_memory=program_memory,
        program=program,
        data_memory=data_memory,
        data=data,
        threads=threads
    )

    # data_memory.display(16)

    cycles = 0
    while dut.done.value != 1:
        data_memory.run()
        program_memory.run()

        await cocotb.triggers.ReadOnly()
        format_cycle(dut, cycles)

        await RisingEdge(dut.clk)
        cycles += 1

    logger.info(f"[sum4_global] Completed in {cycles} cycles")
    logger.info(f"[sum4_global] Program-memory fetches: {program_memory.read_requests}")
    # data_memory.display(16)

    # Validate output C[0..3] stored at addresses 4..7
    expected = 10
    for i in range(4):
        result = int(data_memory.memory[4 + i])
        assert result == expected, f"C[{i}] mismatch: expected {expected}, got {result}"
