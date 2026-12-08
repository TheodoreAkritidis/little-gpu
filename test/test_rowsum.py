import cocotb
from .helpers.asm import Asm, BLOCK_IDX, BLOCK_DIM, THREAD_IDX
from .helpers.kernel import run_kernel

# ROW SUM (long loop)
# 8 threads; thread i sums row i of an 8 x 12 matrix with a 12-iteration loop.
# The 6-instruction loop body is fetched 12 times, so this is where the instruction cache pays off.

THREADS, L = 8, 12
BASE_A, BASE_OUT = 0, 96
A = [(7 * r + 3 * k + 1) % 41 for r in range(THREADS) for k in range(L)]


@cocotb.test()
async def test_rowsum(dut):
    a = Asm()
    a.mul(0, BLOCK_IDX, BLOCK_DIM)
    a.add(0, 0, THREAD_IDX)        # i
    a.const(1, 1)
    a.const(2, L)
    a.const(3, BASE_A)
    a.const(4, BASE_OUT)
    a.mul(5, 0, 2)
    a.add(5, 5, 3)                 # &A[i][0]
    a.const(6, 0)                  # acc
    a.const(7, 0)                  # k
    a.label("LOOP")
    a.add(8, 5, 7)
    a.ldr(8, 8)
    a.add(6, 6, 8)
    a.add(7, 7, 1)
    a.cmp(7, 2)
    a.br("n", "LOOP")
    a.add(9, 4, 0)
    a.str_(9, 6)
    a.ret()

    data = A + [0] * THREADS
    _, mem = await run_kernel(dut, "rowsum", a.assemble(), data, THREADS)

    for i in range(THREADS):
        expected = sum(A[i * L:(i + 1) * L]) % 256
        assert mem[BASE_OUT + i] == expected, f"out[{i}]: expected {expected}, got {mem[BASE_OUT + i]}"
