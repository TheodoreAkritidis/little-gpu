import cocotb
from cocotb.triggers import RisingEdge
from .helpers.setup import setup
from .helpers.memory import Memory
from .helpers.format import format_cycle
from .helpers.logger import logger

@cocotb.test()
async def test_sum4_shared(dut):
    """
    Shared-memory version using the new address space:
      - rs[7] = 1 indicates SHARED memory, indexed by rs[6:0].
      - We use shared addresses 0x80..0x83.

    Algorithm:
      1) Each thread loads A[tid] from GLOBAL and stores it into SHARED[tid].
      2) Each thread reads SHARED[0..3], sums them, and stores to C[tid] (GLOBAL).

    Expected behavior:
      - Outputs at data_mem[4..7] all become 10.
      - Global reads drop:
          global reads: 4 (each thread loads one element)
          global writes: 4 (each thread stores its result)
      - Shared accesses:
          shared writes: 4 (one per thread)
          shared reads: 16 (4 reads per thread)
    """

    # Program Memory
    program_memory = Memory(dut=dut, addr_bits=8, data_bits=16, channels=1, name="program")

    program = [
        0b1001000000000000,  # CONST R0, #0               ; R0 = 0
        0b0011000000001111,  # ADD   R0, R0, %threadIdx    ; R0 = tid

        0b0111000100000000,  # LDR   R1, R0               ; val = A[tid] (GLOBAL)

        0b1001001010000000,  # CONST R2, #128             ; baseShared = 0x80
        0b0011001100100000,  # ADD   R3, R2, R0           ; addrShared = 0x80 + tid
        0b1000000000110001,  # STR   R3, R1               ; SHARED[tid] = val

        0b1001010000000000,  # CONST R4, #0               ; acc = 0

        # Read SHARED[0]
        0b1001010100000000,  # CONST R5, #0
        0b0011010100100101,  # ADD   R5, R2, R5           ; addr = 0x80 + 0
        0b0111011001010000,  # LDR   R6, R5               ; (SHARED)
        0b0011010001000110,  # ADD   R4, R4, R6

        # Read SHARED[1]
        0b1001010100000001,  # CONST R5, #1
        0b0011010100100101,  # ADD   R5, R2, R5           ; addr = 0x80 + 1
        0b0111011001010000,  # LDR   R6, R5
        0b0011010001000110,  # ADD   R4, R4, R6

        # Read SHARED[2]
        0b1001010100000010,  # CONST R5, #2
        0b0011010100100101,  # ADD   R5, R2, R5           ; addr = 0x80 + 2
        0b0111011001010000,  # LDR   R6, R5
        0b0011010001000110,  # ADD   R4, R4, R6

        # Read SHARED[3]
        0b1001010100000011,  # CONST R5, #3
        0b0011010100100101,  # ADD   R5, R2, R5           ; addr = 0x80 + 3
        0b0111011001010000,  # LDR   R6, R5
        0b0011010001000110,  # ADD   R4, R4, R6

        0b1001011100000100,  # CONST R7, #4               ; baseC = 4
        0b0011011101110000,  # ADD   R7, R7, R0           ; addrC = 4 + tid
        0b1000000001110100,  # STR   R7, R4               ; C[tid] = acc (GLOBAL)

        0b1111000000000000,  # RET
    ]

    # Data Memory
    data_memory = Memory(dut=dut, addr_bits=8, data_bits=8, channels=4, name="data")

    data = [
        1, 2, 3, 4,
        0, 0, 0, 0
    ]

    threads = 4

    await setup(
        dut=dut,
        program_memory=program_memory,
        program=program,
        data_memory=data_memory,
        data=data,
        threads=threads
    )

    cycles = 0
    while dut.done.value != 1:
        data_memory.run()
        program_memory.run()

        await cocotb.triggers.ReadOnly()
        format_cycle(dut, cycles)

        await RisingEdge(dut.clk)
        cycles += 1

    logger.info(f"[sum4_shared] Completed in {cycles} cycles")
    logger.info(f"[sum4_shared] Program-memory fetches: {program_memory.read_requests}")

    expected = 10
    for i in range(4):
        result = int(data_memory.memory[4 + i])
        assert result == expected, f"C[{i}] mismatch: expected {expected}, got {result}"
