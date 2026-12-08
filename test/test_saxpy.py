import cocotb
from .helpers.asm import Asm, BLOCK_IDX, BLOCK_DIM, THREAD_IDX
from .helpers.kernel import run_kernel

# SAXPY (many blocks)
# y[i] = a * x[i] + y[i] for 32 threads = 8 blocks, so each core runs 4 blocks back to back
# (core reset + cold instruction cache for every block). Straight-line code, two loads per thread.

THREADS, ALPHA = 32, 3
BASE_X, BASE_Y = 0, 32
X = [(3 * i + 1) % 17 for i in range(THREADS)]
Y = [(11 * i + 5) % 29 for i in range(THREADS)]


@cocotb.test()
async def test_saxpy(dut):
    a = Asm()
    a.mul(0, BLOCK_IDX, BLOCK_DIM)
    a.add(0, 0, THREAD_IDX)        # i
    a.const(1, ALPHA)
    a.const(2, BASE_X)
    a.const(3, BASE_Y)
    a.add(4, 2, 0)
    a.ldr(4, 4)                    # x[i]
    a.add(5, 3, 0)
    a.ldr(6, 5)                    # y[i]
    a.mul(7, 1, 4)
    a.add(7, 7, 6)
    a.str_(5, 7)                   # y[i] = a * x[i] + y[i]
    a.ret()

    data = X + Y
    _, mem = await run_kernel(dut, "saxpy", a.assemble(), data, THREADS)

    for i in range(THREADS):
        expected = (ALPHA * X[i] + Y[i]) % 256
        assert mem[BASE_Y + i] == expected, f"y[{i}]: expected {expected}, got {mem[BASE_Y + i]}"
