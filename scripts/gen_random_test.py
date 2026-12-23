#!/usr/bin/env python3
"""Generate a random RV32I program for lockstep simulation (sim/cpu_tb.sv).

The program has no expected values of its own: cpu_tb compares every retired
instruction against its instruction-set model.  It is built to stress the
pipeline: a small register pool gives dense RAW hazards, and loads, stores,
forward branches, jumps, JALR and short backward loops are mixed in.

Reserved registers: x31 = RAM buffer base, x30 = scratch for jumps/exit,
x29 = loop counter.

Usage: gen_random_test.py --seed N [--length L] -o out.S
"""
import argparse
import random

POOL = [f"x{i}" for i in range(0, 12)]           # includes x0 as a source/dest
SRC_POOL = POOL
DST_POOL = POOL

R_OPS = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]
I_OPS = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SH_OPS = ["slli", "srli", "srai"]
BR_OPS = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
LOADS = [("lb", 1), ("lh", 2), ("lw", 4), ("lbu", 1), ("lhu", 2)]
STORES = [("sb", 1), ("sh", 2), ("sw", 4)]

BUF_BYTES = 256                                   # RAM buffer at 0x40000400

INTERESTING = [0, 1, 2, 0x7fffffff, 0x80000000, 0xffffffff, 0xfffffffe,
               0x0000001f, 0x00000020, 0x55555555, 0xaaaaaaaa]


class Gen:
    def __init__(self, rng: random.Random):
        self.rng = rng
        self.lines = []
        self.label = 0

    def new_label(self) -> str:
        self.label += 1
        return f"L{self.label}"

    def emit(self, s: str) -> None:
        self.lines.append("  " + s)

    def place(self, label: str) -> None:
        self.lines.append(f"{label}:")

    def src(self) -> str:
        return self.rng.choice(SRC_POOL)

    def dst(self) -> str:
        return self.rng.choice(DST_POOL)

    def imm12(self) -> int:
        r = self.rng.random()
        if r < 0.3:
            return self.rng.choice([0, 1, -1, 2047, -2048, 0x7f0, -0x7f0])
        return self.rng.randint(-2048, 2047)

    # ------------------------------------------------------------ instructions
    def alu(self, dst_pool=None) -> None:
        d = self.rng.choice(dst_pool) if dst_pool else self.dst()
        k = self.rng.random()
        if k < 0.45:
            self.emit(f"{self.rng.choice(R_OPS)} {d}, {self.src()}, {self.src()}")
        elif k < 0.75:
            self.emit(f"{self.rng.choice(I_OPS)} {d}, {self.src()}, {self.imm12()}")
        elif k < 0.9:
            self.emit(f"{self.rng.choice(SH_OPS)} {d}, {self.src()}, {self.rng.randint(0, 31)}")
        elif k < 0.95:
            self.emit(f"lui {d}, {self.rng.randint(0, 0xfffff)}")
        else:
            self.emit(f"auipc {d}, {self.rng.randint(0, 0xfffff)}")

    def load(self, dst=None) -> None:
        op, size = self.rng.choice(LOADS)
        off = self.rng.randrange(0, BUF_BYTES, size)
        self.emit(f"{op} {dst or self.dst()}, {off}(x31)")

    def store(self) -> None:
        op, size = self.rng.choice(STORES)
        off = self.rng.randrange(0, BUF_BYTES, size)
        self.emit(f"{op} {self.src()}, {off}(x31)")

    def load_use(self) -> None:
        d = self.rng.choice(POOL[1:])
        self.load(dst=d)
        k = self.rng.random()
        if k < 0.5:
            self.emit(f"add {self.dst()}, {d}, {self.src()}")
        elif k < 0.8:
            self.emit(f"sw {d}, {self.rng.randrange(0, BUF_BYTES, 4)}(x31)")
        else:
            lbl = self.new_label()
            self.emit(f"{self.rng.choice(BR_OPS)} {d}, {self.src()}, {lbl}")
            self.alu()
            self.place(lbl)

    def fwd_branch(self) -> None:
        lbl = self.new_label()
        self.emit(f"{self.rng.choice(BR_OPS)} {self.src()}, {self.src()}, {lbl}")
        for _ in range(self.rng.randint(0, 3)):
            self.body_op()
        self.place(lbl)

    def jal(self) -> None:
        lbl = self.new_label()
        self.emit(f"jal {self.dst()}, {lbl}")
        for _ in range(self.rng.randint(0, 2)):
            self.body_op()
        self.place(lbl)

    def jalr(self) -> None:
        lbl = self.new_label()
        odd = self.rng.choice([0, 1])               # target bit 0 must be ignored
        self.emit(f"la x30, {lbl}")
        if odd:
            self.emit("addi x30, x30, 1")
        self.emit(f"jalr {self.dst()}, 0(x30)")
        for _ in range(self.rng.randint(0, 2)):
            self.body_op()
        self.place(lbl)

    def loop(self) -> None:
        lbl = self.new_label()
        self.emit(f"li x29, {self.rng.randint(1, 5)}")
        self.place(lbl)
        for _ in range(self.rng.randint(1, 4)):
            k = self.rng.random()
            if k < 0.6:
                self.alu()
            elif k < 0.8:
                self.load()
            else:
                self.store()
        self.emit("addi x29, x29, -1")
        self.emit(f"bne x29, x0, {lbl}")

    def body_op(self) -> None:
        """Instructions allowed inside branch/jump shadows (no nested control)."""
        k = self.rng.random()
        if k < 0.6:
            self.alu()
        elif k < 0.8:
            self.load()
        else:
            self.store()

    def any_op(self) -> None:
        k = self.rng.random()
        if k < 0.45:
            self.alu()
        elif k < 0.55:
            self.load()
        elif k < 0.63:
            self.store()
        elif k < 0.73:
            self.load_use()
        elif k < 0.85:
            self.fwd_branch()
        elif k < 0.90:
            self.jal()
        elif k < 0.95:
            self.jalr()
        else:
            self.loop()

    # ---------------------------------------------------------------- program
    def program(self, length: int) -> str:
        self.lines.append(".section .text.init")
        self.lines.append(".global _start")
        self.lines.append("_start:")
        self.emit("li x31, 0x40000400")
        for i in range(1, 12):
            v = self.rng.choice(INTERESTING) if self.rng.random() < 0.4 else self.rng.getrandbits(32)
            self.emit(f"li x{i}, 0x{v:08x}")
        for off in range(0, BUF_BYTES, 4):
            self.emit(f"sw x{1 + (off // 4) % 11}, {off}(x31)")
        while len(self.lines) < length:
            self.any_op()
        # exit: pass (lockstep mismatches are reported by the testbench)
        self.emit("li x30, 0xC00000F0")
        self.emit("li x29, 1")
        self.emit("sw x29, 0(x30)")
        self.place("Lend")
        self.emit("j Lend")
        return "\n".join(self.lines) + "\n"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, required=True)
    ap.add_argument("--length", type=int, default=1500)
    ap.add_argument("-o", "--output", required=True)
    args = ap.parse_args()
    text = Gen(random.Random(args.seed)).program(args.length)
    with open(args.output, "w") as fp:
        fp.write(f"# random test, seed {args.seed}\n" + text)


if __name__ == "__main__":
    main()
