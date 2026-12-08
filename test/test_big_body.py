import cocotb
from .helpers.asm import Asm, BLOCK_IDX, BLOCK_DIM, THREAD_IDX
from .helpers.kernel import run_kernel

# BIG LOOP BODY (cache conflicts + long dependency chain)
# The loop body is 39 instructions, longer than the 32-entry direct-mapped instruction cache,
# so its first and last instructions evict each other on every iteration.
# The body is 16 x (acc = acc * 3 + x): a back-to-back dependency chain on R9 (forwarding).
# 8 threads, 3 iterations; thread i uses x = A[8k + i] in iteration k.

THREADS, ITERS, UNROLL = 8, 3, 16
BASE_A, BASE_OUT = 0, 24
A = [(5 * j + 2) % 23 for j in range(ITERS * THREADS)]


@cocotb.test()
async def test_big_body(dut):
    a = Asm()
    a.mul(0, BLOCK_IDX, BLOCK_DIM)
    a.add(0, 0, THREAD_IDX)        # i
    a.const(1, 1)
    a.const(2, ITERS)
    a.const(3, 3)                  # multiplier
    a.const(4, THREADS)            # stride
    a.const(5, BASE_A)
    a.const(6, BASE_OUT)
    a.const(7, 0)                  # k
    a.const(9, 1)                  # acc
    a.label("LOOP")
    a.mul(10, 7, 4)
    a.add(10, 10, 0)
    a.add(10, 10, 5)
    a.ldr(8, 10)                   # x = A[8k + i]
    for _ in range(UNROLL):
        a.mul(9, 9, 3)
        a.add(9, 9, 8)
    a.add(7, 7, 1)
    a.cmp(7, 2)
    a.br("n", "LOOP")
    a.add(11, 6, 0)
    a.str_(11, 9)
    a.ret()
    program = a.assemble()
    assert len(program) > 32 + 10, "loop body must not fit the 32-entry cache"

    data = A + [0] * THREADS
    _, mem = await run_kernel(dut, "big_body", program, data, THREADS)

    for i in range(THREADS):
        acc = 1
        for k in range(ITERS):
            x = A[k * THREADS + i]
            for _ in range(UNROLL):
                acc = (acc * 3 + x) % 256
        assert mem[BASE_OUT + i] == acc, f"out[{i}]: expected {acc}, got {mem[BASE_OUT + i]}"
