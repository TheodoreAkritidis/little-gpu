# Shared kernel runner for the larger tests: setup, cycle loop with a hang guard, logging.
# Uses only setup / Memory / format_cycle / logger, so it also runs on older commits
# (e.g. the original multi-cycle scheduler) with their own helpers.
from typing import List, Tuple
import cocotb
from cocotb.triggers import RisingEdge
from .setup import setup
from .memory import Memory
from .format import format_cycle
from .logger import logger


async def run_kernel(dut, name: str, program: List[int], data: List[int], threads: int,
                     max_cycles: int = 50000) -> Tuple[int, List[int]]:
    assert len(data) <= 128, "global data must stay below address 128 (rs[7]=1 selects shared memory)"

    program_memory = Memory(dut=dut, addr_bits=8, data_bits=16, channels=1, name="program")
    data_memory = Memory(dut=dut, addr_bits=8, data_bits=8, channels=4, name="data")

    await setup(dut=dut, program_memory=program_memory, program=program,
                data_memory=data_memory, data=data, threads=threads)

    cycles = 0
    while dut.done.value != 1:
        assert cycles < max_cycles, f"[{name}] did not finish within {max_cycles} cycles"
        data_memory.run()
        program_memory.run()
        await cocotb.triggers.ReadOnly()
        format_cycle(dut, cycles)
        await RisingEdge(dut.clk)
        cycles += 1

    logger.info(f"[{name}] Completed in {cycles} cycles")
    print(f"KERNEL_CYCLES {name} {cycles}")
    print(f"PROGRAM_FETCHES {name} {program_memory.read_requests}")
    logger.info(f"[{name}] Program-memory fetches: {program_memory.read_requests}")
    return cycles, data_memory.memory
