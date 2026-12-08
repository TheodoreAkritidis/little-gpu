# Tiny assembler for the tiny-gpu ISA, so larger kernels can be written readably.
#
#   a = Asm()
#   a.const(1, 5)            # CONST R1, #5
#   a.label("LOOP")
#   a.add(2, 2, 1)           # ADD R2, R2, R1
#   a.cmp(2, 3)
#   a.br("n", "LOOP")        # BRn LOOP
#   a.ret()
#   program = a.assemble()   # list of 16-bit ints
#
# Encodings (instruction[15:12] = opcode):
#   NOP 0000 | BRnzp 0001 nzp 0 imm8 | CMP 0010 0000 rs rt | ADD/SUB/MUL/DIV 0011..0110 rd rs rt
#   LDR 0111 rd rs 0000 | STR 1000 0000 rs rt | CONST 1001 rd imm8 | RET 1111
from typing import Dict, List, Tuple

BLOCK_IDX, BLOCK_DIM, THREAD_IDX = 13, 14, 15


class Asm:
    def __init__(self):
        self.code: List[int] = []
        self.labels: Dict[str, int] = {}
        self.fixups: List[Tuple[int, str]] = []

    def _r(self, *regs):
        for r in regs:
            assert 0 <= r <= 15, f"bad register {r}"

    def _rrr(self, op, rd, rs, rt):
        self._r(rd, rs, rt)
        self.code.append((op << 12) | (rd << 8) | (rs << 4) | rt)

    def label(self, name: str):
        assert name not in self.labels, f"duplicate label {name}"
        self.labels[name] = len(self.code)

    def nop(self):              self.code.append(0x0000)
    def cmp(self, rs, rt):      self._rrr(0b0010, 0, rs, rt)
    def add(self, rd, rs, rt):  self._rrr(0b0011, rd, rs, rt)
    def sub(self, rd, rs, rt):  self._rrr(0b0100, rd, rs, rt)
    def mul(self, rd, rs, rt):  self._rrr(0b0101, rd, rs, rt)
    def div(self, rd, rs, rt):  self._rrr(0b0110, rd, rs, rt)
    def ldr(self, rd, rs):      self._rrr(0b0111, rd, rs, 0)
    def str_(self, rs, rt):     self._rrr(0b1000, 0, rs, rt)   # mem[rs] = rt
    def ret(self):              self.code.append(0xF000)

    def const(self, rd, imm):
        self._r(rd)
        assert 0 <= imm <= 255, f"immediate {imm} out of range"
        self.code.append((0b1001 << 12) | (rd << 8) | imm)

    def br(self, cond: str, label: str):
        """cond is any of 'n', 'z', 'p' combined, e.g. 'n', 'zp', 'nzp'."""
        nzp = (4 if "n" in cond else 0) | (2 if "z" in cond else 0) | (1 if "p" in cond else 0)
        assert nzp, "branch needs a condition"
        self.fixups.append((len(self.code), label))
        self.code.append((0b0001 << 12) | (nzp << 9))

    def assemble(self) -> List[int]:
        code = list(self.code)
        for pc, label in self.fixups:
            assert label in self.labels, f"unknown label {label}"
            code[pc] |= self.labels[label]
        assert len(code) <= 256, "program memory holds 256 instructions"
        return code
