# little-gpu

A small SIMT GPU in SystemVerilog with a **5-stage pipelined core, operand forwarding and a shared
instruction cache**. It began as a fork of Adam Majmudar's
[tiny-gpu](https://github.com/adam-maj/tiny-gpu), which runs one instruction at a time through a
multi-cycle state machine. little-gpu replaces that core, fixes several bugs in the original, and
measures the result in simulation and in Vivado.

![little-gpu architecture](docs/images/little_gpu_architecture.png)

Compared with the original tiny-gpu, on the same 9 test kernels with the same configuration
(2 cores × 4 threads):

| | Original tiny-gpu | little-gpu |
|---|---|---|
| Cycles per kernel (geometric mean) | 1× | **2.6× fewer** |
| Wall-clock time, each design at its own Fmax | 1× | **2.1× faster** |
| Energy per kernel (Vivado estimate) | 1,121 nJ | **648 nJ (−42%)** |
| Area (Zynq-7020, post-route) | 11.5k LUTs, 4.4k FFs | 13.5k LUTs (+17%), 5.4k FFs (+22%) |
| Kernels with a partial last block | **hang** | run correctly |

### Contents

- [What changed from tiny-gpu](#what-changed-from-tiny-gpu)
- [Bugs fixed in the original](#bugs-fixed-in-the-original)
- [Architecture](#architecture)
- [ISA](#isa)
- [Results](#results)
- [Running the simulations](#running-the-simulations)
- [Limitations](#limitations)
- [Credits](#credits)

# What changed from tiny-gpu

| | tiny-gpu | little-gpu |
|---|---|---|
| Core | multi-cycle FSM: FETCH → DECODE → REQUEST → WAIT → EXECUTE → UPDATE, ≥ 6 cycles per instruction | 5-stage in-order pipeline IF / ID / EX / MEM / WB |
| Data hazards | none possible (one instruction at a time) | forwarding from MEM and WB into EX, plus a register-file write-through bypass; no register stalls |
| Branches | PC unit per thread; the core used the **last** thread's next PC | one branch unit per core, NZP register per thread, resolved in EX; thread 0 decides |
| Instruction fetch | every instruction goes over the program-memory channel (~5 cycles) | 32-entry instruction cache shared by both cores; a hit delivers 1 instruction per cycle |
| Shared memory | none | 128-byte scratchpad per core, selected by address bit 7 |
| Tests | 2 kernels (matadd, matmul) | 10 kernels with a hang guard, plus 4 self-checking unit testbenches |

# Bugs fixed in the original

1. **Partial blocks hang.** The scheduler took the next PC from the *last* thread
   (`next_pc[THREADS_PER_BLOCK-1]`). When a block has fewer threads than the core, that thread is
   disabled, its PC unit never updates, and the PC returns to 0 forever. Any thread count that isn't
   a multiple of the block size hung the GPU. `test_partial_block` covers this.
2. **CMP / NZP was wrong in two ways that cancelled out.** `CMP` computed `rs - rt` unsigned, so
   "less than" was never true and "greater than" meant `rs != rt`. It also wrote the N and P bits in
   reverse order relative to the `BRnzp` condition field. The matmul kernel only worked because
   `BRn` ended up meaning "branch while `k != N`". Now `{N, Z, P} = {rs < rt, rs == rt, rs > rt}`.
3. **Latent: a static variable in the scheduler's WAIT state.** `reg any_lsu_waiting = 1'b0;` inside
   an `always` block is initialised once under SystemVerilog rules, so after the first memory
   operation it would never clear and the core would sit in WAIT forever. It only worked because
   `sv2v` rewrites the declaration as a per-cycle assignment. The scheduler no longer exists.

# Architecture

little-gpu runs one kernel at a time. The host loads program memory and data memory, writes the
thread count to the device control register (DCR), and raises `start`. The **dispatcher** splits the
threads into blocks of `THREADS_PER_BLOCK` and hands one block at a time to each free core. A core
processes its block to completion, with every thread executing the same instruction (SIMD).

Default configuration (`src/gpu.sv`): 2 cores, 4 threads per block, 8-bit data, 8-bit addresses,
16-bit instructions, 4 data-memory channels, 1 program-memory channel.

## Core: 5-stage pipeline

Each core has one fetcher, one decoder, one branch unit and one forward unit, plus a register file,
ALU and LSU per thread.

| Stage | What happens |
|---|---|
| **IF** | The fetcher owns the PC. It looks the PC up in the shared instruction cache; on a miss it fetches from program memory. It fetches ahead as soon as ID accepts an instruction. |
| **ID** | Decode, and read `rs`/`rt` from each thread's register file (R13–R15 are read-only `%blockIdx`, `%blockDim`, `%threadIdx`). |
| **EX** | The forward unit picks each operand from MEM (newest), WB, or the register file. ALU per thread. `CMP` writes the per-thread NZP register and `BRnzp` resolves here. |
| **MEM** | LSU per thread: global data memory through the data-memory controller, or the core's shared memory. |
| **WB** | Write the register file. `RET` reaching WB marks the block done, which guarantees earlier stores have drained. |

Design choices worth knowing:

- **No branch prediction.** After handing a `BRnzp` to ID, the fetcher stops until the branch
  resolves in EX. No wrong-path instruction is ever fetched, so nothing needs squashing. A
  program-memory request can't be cancelled, and the test kernels' branches are mostly taken loop
  back-edges, so predicting not-taken would rarely help.
- **No load-use stall.** `mem_busy` (a load or store in MEM whose LSUs haven't finished) freezes
  IF through MEM/WB. By the time a dependent instruction leaves EX, the loaded value is ready to
  forward from MEM.
- **MEM/WB holds during `mem_busy`** instead of flushing, so a producer in WB keeps forwarding while
  its consumer waits in EX.
- The original stall-only hazard unit (`src/hazard.sv`) is kept for comparison but no longer drives
  the pipeline (`hazard_stall` is tied to 0).

## Shared instruction cache

A fetch from program memory takes 5 cycles. The request is registered at every hop:
fetcher → controller → memory → controller → fetcher. Both cores also share a single channel. The
cache (`src/icache.sv`, instantiated in `src/gpu.sv`) removes that bottleneck on a hit:

- 32 entries × 16 bits, direct-mapped, with the full address stored as the tag.
- One combinational lookup port per core: a hit loads the instruction on the next clock edge.
- Fills are snooped from each fetcher's program-memory handshake, so a line fetched by one core is
  immediately available to the other.
- In-flight check: if core B misses on an address that core A is already fetching, B waits in
  `FILL_WAIT` for that fill instead of requesting the same line again.
- Reset only with the GPU, not with the per-block core reset, so later blocks of a kernel start warm.

## Memory

Program memory and data memory are separate and external (modelled by the cocotb testbench).
Memory controllers arbitrate between requesters with fixed priority (lowest index first).

- **Program memory:** 256 × 16-bit instructions, 1 channel shared by both fetchers.
- **Global data memory:** 256 × 8 bits, 4 channels shared by the 8 LSUs. Addresses with bit 7 clear
  (0–127) go to global memory.
- **Shared memory:** addresses with bit 7 set go to the core's own 128-byte scratchpad
  (`rs[6:0]`). Reads are combinational and writes are clocked. If several threads write the same
  address in one cycle, the highest-numbered thread wins.

# ISA

The instruction encoding is unchanged from tiny-gpu: 16-bit instructions, 11 opcodes, 16 registers
(R0–R12 read/write, R13–R15 read-only `%blockIdx`, `%blockDim`, `%threadIdx`).

| Encoding | Instruction | Operation |
|---|---|---|
| `0000 xxxx xxxx xxxx` | `NOP` | |
| `0001 nzpx iiii iiii` | `BRnzp imm8` | branch to `imm8` if `(NZP & nzp) != 0` |
| `0010 xxxx ssss tttt` | `CMP rs, rt` | `NZP = {rs < rt, rs == rt, rs > rt}` (unsigned) |
| `0011 dddd ssss tttt` | `ADD rd, rs, rt` | `rd = rs + rt` |
| `0100 dddd ssss tttt` | `SUB rd, rs, rt` | `rd = rs - rt` |
| `0101 dddd ssss tttt` | `MUL rd, rs, rt` | `rd = rs * rt` |
| `0110 dddd ssss tttt` | `DIV rd, rs, rt` | `rd = rs / rt` |
| `0111 dddd ssss xxxx` | `LDR rd, rs` | `rd = mem[rs]` (global if `rs[7]=0`, shared if `rs[7]=1`) |
| `1000 xxxx ssss tttt` | `STR rs, rt` | `mem[rs] = rt` (same address map) |
| `1001 dddd iiii iiii` | `CONST rd, imm8` | `rd = imm8` |
| `1111 xxxx xxxx xxxx` | `RET` | end of thread |

All arithmetic is 8-bit and wraps. Every thread in a block is assumed to take the same branch; the
core follows thread 0.

# Results

All numbers are for 2 cores × 4 threads, on the same test kernels for every design.

### Cycles

| Kernel | Original FSM | Pipeline (no cache) | + per-core I-cache | + shared I-cache |
|---|---|---|---|---|
| matadd | 178 | 154 | 154 | **97** |
| matmul | 491 | 243 | 195 | **195** |
| sum4_global | 227 | 119 | 119 | **119** |
| sum4_shared | 321 | 154 | 154 | **154** |
| saxpy | 688 | 536 | 536 | **249** |
| forwarding | 417 | 375 | 253 | **160** |
| matmul_4x4 | 1632 | 1373 | 761 | **426** |
| rowsum | 1050 | 929 | 363 | **288** |
| big_body | 1473 | 1335 | 880 | **492** |
| partial_block | hangs | 275 | 203 | **125** |

The pipeline alone helps memory-bound kernels, but every instruction still waits about 5 cycles to
be fetched. The cache lets loops run at one fetch per cycle, and sharing it helps every kernel that
runs more than one block. Kernels with a single block (matmul, sum4_*) only use one core, so sharing
changes nothing for them.

### Synthesis

Vivado 2026.1, xc7z020clg400-1 (Artix-7 fabric), out-of-context synthesis, place and route,
100 MHz constraint. Program and data memory are external, so they aren't included.

| Design | LUTs | FFs | Fmax | Power (total / dynamic) |
|---|---|---|---|---|
| Original FSM | 11,503 | 4,397 | 62.9 MHz | 0.143 W / 0.040 W |
| Pipeline + forwarding (no cache) | 11,899 | 4,587 | 49.5 MHz | 0.152 W / 0.049 W |
| Per-core I-cache + forwarding | 12,150 | 4,645 | 49.8 MHz | 0.181 W / 0.077 W |
| **Shared I-cache** | **13,483** | **5,375** | **50.7 MHz** | **0.206 W / 0.102 W** |

- **Clock:** in every design the critical path runs through the single-cycle 8-bit divider. With
  forwarding it starts at `rd_wb` (the destination register number in WB): the operand compare and
  mux now sit in the same cycle as the divide, fanned out to every thread's ALU. That costs about
  20% of Fmax (62.9 → 49.5 MHz); the instruction cache wins it back in cycles.
- **Cache cost:** each per-core cache maps to LUT-RAM (106 LUTs). The shared cache has two lookup
  ports, so it becomes 800 flip-flops and 685 LUTs of muxes.
- **Power** is Vivado's vectorless estimate (default switching rates, no simulation activity), so
  use it to compare designs, not as an absolute figure. About 0.104 W is static in every design,
  so finishing sooner is what cuts energy per kernel.

# Running the simulations

Requirements:

- [Icarus Verilog](https://steveicarus.github.io/iverilog/usage/installation.html)
- [sv2v](https://github.com/zachjs/sv2v/releases) on your `PATH`
- Python 3 with [cocotb](https://docs.cocotb.org/en/stable/install.html)

```bash
python3 -m venv .venv && source .venv/bin/activate && pip install cocotb
```

```bash
mkdir -p build
```

Run a kernel:

```bash
make test_matadd
```

The kernels are `matadd`, `matmul`, `sum4_global`, `sum4_shared`, `saxpy`, `forwarding`,
`matmul_4x4`, `rowsum`, `big_body` and `partial_block`. Each logs its cycle count and the number
of program-memory fetches. The six newer kernels also fail if they don't finish within a cycle
limit. Notable ones:

- `partial_block`: 6 threads with 4 per block, so the last block is partly empty (hung the original).
- `forwarding`: back-to-back dependencies arriving from the cache; the only kernel that exercises the
  WB → EX forwarding path.
- `big_body`: a 39-instruction loop, larger than the 32-entry cache.
- `saxpy`: 32 threads = 8 blocks, so the cache staying warm across blocks matters.

Unit testbenches (plain SystemVerilog, self-checking):

```bash
make unit_icache
```

The others are `unit_forward`, `unit_hazard` and `unit_registers`.

Each run writes a log to `test/logs` with the initial and final data memory and a per-cycle trace of
the pipeline: PC, fetcher state, the instruction in ID, valid and `rd` for EX/MEM/WB, `mem_busy`,
and per-thread operands, ALU output and LSU state.

# Limitations

- **No branch divergence.** All threads must take the same branch; the core follows thread 0.
- **Fixed-priority memory controllers.** Core 0 wins ties on the shared program-memory channel.
- **The single-cycle divider limits Fmax.** A multi-cycle divider would raise the clock.
- **Small address space.** 8-bit data and addresses; only 128 bytes of global data are addressable,
  because bit 7 selects shared memory.
- **Power figures are estimates** without simulation switching activity.
- The GDS files in `gds/` are from the original tiny-gpu tapeout, not from this design.

# Credits

- Original design, ISA and test framework: [tiny-gpu](https://github.com/adam-maj/tiny-gpu) by Adam Majmudar.
- little-gpu: Theodore Akritidis (pipeline, instruction cache, bug fixes, tests) and Brycew01 (operand forwarding).
