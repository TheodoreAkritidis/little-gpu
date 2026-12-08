from typing import List, Optional
from .logger import logger

def format_register(register: int) -> str:
    if register < 13:
        return f"R{register}"
    if register == 13:
        return f"%blockIdx"
    if register == 14:
        return f"%blockDim"
    if register == 15:
        return f"%threadIdx"
    
def format_instruction(instruction: str) -> str:
    opcode = instruction[0:4]
    rd = format_register(int(instruction[4:8], 2))
    rs = format_register(int(instruction[8:12], 2))
    rt = format_register(int(instruction[12:16], 2))
    n = "N" if instruction[4] == 1 else ""
    z = "Z" if instruction[5] == 1 else ""
    p = "P" if instruction[6] == 1 else ""
    imm = f"#{int(instruction[8:16], 2)}"

    if opcode == "0000":
        return "NOP"
    elif opcode == "0001":
        return f"BRnzp {n}{z}{p}, {imm}"
    elif opcode == "0010":
        return f"CMP {rs}, {rt}"
    elif opcode == "0011":
        return f"ADD {rd}, {rs}, {rt}"
    elif opcode == "0100":
        return f"SUB {rd}, {rs}, {rt}"
    elif opcode == "0101":
        return f"MUL {rd}, {rs}, {rt}"
    elif opcode == "0110":
        return f"DIV {rd}, {rs}, {rt}"
    elif opcode == "0111":
        return f"LDR {rd}, {rs}"
    elif opcode == "1000":
        return f"STR {rs}, {rt}"
    elif opcode == "1001":
        return f"CONST {rd}, {imm}"
    elif opcode == "1111":
        return "RET"
    return "UNKNOWN"

def format_fetcher_state(fetcher_state: str) -> str:
    fetcher_state_map = {
        "000": "IDLE",
        "001": "FETCHING",
        "010": "FETCHED",
        "011": "BRANCH_WAIT",
        "100": "DONE",
        "101": "FILL_WAIT"
    }
    return fetcher_state_map[fetcher_state]

def format_lsu_state(lsu_state: str) -> str:
    lsu_state_map = {
        "00": "IDLE",
        "01": "REQUESTING",
        "10": "WAITING",
        "11": "DONE"
    }
    return lsu_state_map[lsu_state]

def format_memory_controller_state(controller_state: str) -> str:
    controller_state_map = {
        "000": "IDLE",
        "010": "READ_WAITING",
        "011": "WRITE_WAITING",
        "100": "READ_RELAYING",
        "101": "WRITE_RELAYING"
    }
    return controller_state_map[controller_state]

def format_cycle(dut, cycle_id: int, thread_id: Optional[int] = None):
    logger.debug(f"\n================================== Cycle {cycle_id} ==================================")

    def b(sig) -> int:
        return int(str(sig.value), 2)

    for core in dut.cores:
        # Not exactly accurate, but good enough for now
        if int(str(dut.thread_count.value), 2) <= core.i.value * dut.THREADS_PER_BLOCK.value:
            continue

        c = core.core_instance
        logger.debug(f"\n+--------------------- Core {core.i.value} ---------------------+")

        # Pipeline view (the instruction word only exists up to ID; later stages show rd)
        def stage(valid, rd=None) -> str:
            if not b(valid):
                return "bubble"
            return "valid" if rd is None else f"valid rd={format_register(b(rd))}"

        instruction = str(c.instruction_id.value)
        logger.debug("PC:", b(c.current_pc), "| Fetcher:", format_fetcher_state(str(c.fetcher_state.value)))
        logger.debug("ID :", format_instruction(instruction) if b(c.valid_id) else "bubble")
        logger.debug("EX :", stage(c.valid_ex, c.rd_ex))
        logger.debug("MEM:", stage(c.valid_mem, c.rd_mem))
        logger.debug("WB :", stage(c.valid_wb, c.rd_wb))
        logger.debug("hazard_stall:", b(c.hazard_stall), "| mem_busy:", b(c.mem_busy))

        for thread in c.threads:
            if int(thread.i.value) < int(str(c.thread_count.value), 2): # if enabled
                block_idx = c.block_id.value
                block_dim = int(c.THREADS_PER_BLOCK)
                thread_idx = thread.register_instance.THREAD_ID.value
                idx = block_idx * block_dim + thread_idx

                if (thread_id is None or thread_id == idx):
                    logger.debug(f"\n+-------- Thread {idx} --------+")
                    logger.debug(f"ID  RS = {b(thread.register_instance.rs)}, RT = {b(thread.register_instance.rt)}")
                    logger.debug("EX  ALU Out:", b(thread.alu_instance.alu_out))
                    logger.debug("MEM LSU State:", format_lsu_state(str(thread.lsu_instance.lsu_state.value)),
                                 "| LSU Out:", b(thread.lsu_instance.lsu_out))

        logger.debug("Core Done:", str(c.done.value))
