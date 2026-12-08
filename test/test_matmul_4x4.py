import cocotb
from .helpers.asm import Asm, BLOCK_IDX, BLOCK_DIM, THREAD_IDX
from .helpers.kernel import run_kernel

# MATMUL 4x4
# C = A x B for 4x4 matrices: 16 threads = 4 blocks over 2 cores (each core runs 2 blocks),
# inner loop of N = 4 iterations. Results wrap at 8 bits.

N = 4
THREADS = N * N
BASE_A, BASE_B, BASE_C = 0, 16, 32
A = [1, 2, 3, 4,  5, 6, 7, 8,  9, 10, 11, 12,  13, 14, 15, 0]
B = [2, 0, 1, 3,  1, 4, 0, 2,  0, 1, 5, 1,  3, 2, 1, 4]


@cocotb.test()
async def test_matmul_4x4(dut):
    a = Asm()
    a.mul(0, BLOCK_IDX, BLOCK_DIM)
    a.add(0, 0, THREAD_IDX)        # i
    a.const(1, 1)
    a.const(2, N)
    a.const(3, BASE_A)
    a.const(4, BASE_B)
    a.const(5, BASE_C)
    a.div(6, 0, 2)                 # row = i / N
    a.mul(7, 6, 2)
    a.sub(7, 0, 7)                 # col = i % N
    a.const(8, 0)                  # acc
    a.const(9, 0)                  # k
    a.label("LOOP")
    a.mul(10, 6, 2)
    a.add(10, 10, 9)
    a.add(10, 10, 3)
    a.ldr(10, 10)                  # A[row][k]
    a.mul(11, 9, 2)
    a.add(11, 11, 7)
    a.add(11, 11, 4)
    a.ldr(11, 11)                  # B[k][col]
    a.mul(12, 10, 11)
    a.add(8, 8, 12)
    a.add(9, 9, 1)
    a.cmp(9, 2)
    a.br("n", "LOOP")
    a.add(9, 5, 0)
    a.str_(9, 8)
    a.ret()

    data = A + B + [0] * THREADS
    _, mem = await run_kernel(dut, "matmul_4x4", a.assemble(), data, THREADS)

    for r in range(N):
        for c in range(N):
            expected = sum(A[r * N + k] * B[k * N + c] for k in range(N)) % 256
            got = mem[BASE_C + r * N + c]
            assert got == expected, f"C[{r}][{c}]: expected {expected}, got {got}"
