import cocotb
from .helpers.asm import Asm, BLOCK_IDX, BLOCK_DIM, THREAD_IDX
from .helpers.kernel import run_kernel

# FORWARDING (directed)
# A loop that runs 3 times, so passes 2 and 3 hit the instruction cache and arrive back to back:
#     P: ADD R4, R4, R1      producer
#     X: LDR R5, R6          memory op, busy in MEM for several cycles
#     C: ADD R7, R4, R5      R4 from P (in WB, must be held while X is busy) and R5 from X (load-use)
# This is the only test that exercises the WB->EX forward path and the MEM/WB hold.
# Each thread i computes C[i] = sum_{k=1..3} (k + A[i]) = 6 + 3 * A[i].

THREADS = 8
A = [3, 1, 4, 1, 5, 9, 2, 6]
BASE_A, BASE_C, ITERS = 0, 8, 3


@cocotb.test()
async def test_forwarding(dut):
    a = Asm()
    a.mul(0, BLOCK_IDX, BLOCK_DIM)
    a.add(0, 0, THREAD_IDX)        # R0 = i
    a.const(1, 1)                  # R1 = 1
    a.const(2, ITERS)              # R2 = iterations
    a.const(3, 0)                  # R3 = k
    a.const(4, 0)                  # R4 = P's running value
    a.const(8, 0)                  # R8 = acc
    a.const(9, BASE_C)
    a.const(10, BASE_A)
    a.add(6, 10, 0)                # R6 = &A[i]
    a.label("LOOP")
    a.add(4, 4, 1)                 # P
    a.ldr(5, 6)                    # X
    a.add(7, 4, 5)                 # C
    a.add(8, 8, 7)
    a.add(3, 3, 1)
    a.cmp(3, 2)
    a.br("n", "LOOP")
    a.add(11, 9, 0)
    a.str_(11, 8)                  # C[i] = acc
    a.ret()

    data = A + [0] * THREADS
    _, mem = await run_kernel(dut, "forwarding", a.assemble(), data, THREADS)

    for i in range(THREADS):
        expected = (6 + 3 * A[i]) % 256
        assert mem[BASE_C + i] == expected, f"C[{i}]: expected {expected}, got {mem[BASE_C + i]}"
