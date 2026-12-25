"""Small 6502 assembler for uart.asm.
Function: makes uart.mem (one line per byte: address and value, read by HighMem)
          and uart.lst (listing).
Use     : python asm_uart.py [output folder of uart.mem]"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else HERE
# Zones that can be modified in the KERNAL 901486-06: patches of the entry points,
# then the old tape routines
ZONES = [(0xFD27, 0xFD29), (0xF86C, 0xF86D), (0xF894, 0xF895), (0xF8B7, 0xF8B8), (0xF8C6, 0xF8CB), (0xF8EA, 0xF8EC),
         (0xF95D, 0xFBD1), (0xFBEA, 0xFCCE)]
# Opcodes: i implied, A accumulator, # immediate, z zero page, a absolute, r relative,
# n (abs), "(x" (zp,X), y (zp),Y
OPS = {
  "ADC": {"(x": 0x61, "z": 0x65, "#": 0x69, "a": 0x6D, "y": 0x71, "zx": 0x75, "ay": 0x79, "ax": 0x7D},
  "AND": {"(x": 0x21, "z": 0x25, "#": 0x29, "a": 0x2D, "y": 0x31, "zx": 0x35, "ay": 0x39, "ax": 0x3D},
  "ASL": {"z": 0x06, "A": 0x0A, "a": 0x0E, "zx": 0x16, "ax": 0x1E},
  "BCC": {"r": 0x90},
  "BCS": {"r": 0xB0},
  "BEQ": {"r": 0xF0},
  "BIT": {"z": 0x24, "a": 0x2C},
  "BMI": {"r": 0x30},
  "BNE": {"r": 0xD0},
  "BPL": {"r": 0x10},
  "BRK": {"i": 0x00},
  "BVC": {"r": 0x50},
  "BVS": {"r": 0x70},
  "CLC": {"i": 0x18},
  "CLD": {"i": 0xD8},
  "CLI": {"i": 0x58},
  "CLV": {"i": 0xB8},
  "CMP": {"(x": 0xC1, "z": 0xC5, "#": 0xC9, "a": 0xCD, "y": 0xD1, "zx": 0xD5, "ay": 0xD9, "ax": 0xDD},
  "CPX": {"#": 0xE0, "z": 0xE4, "a": 0xEC},
  "CPY": {"#": 0xC0, "z": 0xC4, "a": 0xCC},
  "DEC": {"z": 0xC6, "a": 0xCE, "zx": 0xD6, "ax": 0xDE},
  "DEX": {"i": 0xCA},
  "DEY": {"i": 0x88},
  "EOR": {"(x": 0x41, "z": 0x45, "#": 0x49, "a": 0x4D, "y": 0x51, "zx": 0x55, "ay": 0x59, "ax": 0x5D},
  "INC": {"z": 0xE6, "a": 0xEE, "zx": 0xF6, "ax": 0xFE},
  "INX": {"i": 0xE8},
  "INY": {"i": 0xC8},
  "JMP": {"a": 0x4C, "n": 0x6C},
  "JSR": {"a": 0x20},
  "LDA": {"(x": 0xA1, "z": 0xA5, "#": 0xA9, "a": 0xAD, "y": 0xB1, "zx": 0xB5, "ay": 0xB9, "ax": 0xBD},
  "LDX": {"#": 0xA2, "z": 0xA6, "a": 0xAE, "zy": 0xB6, "ay": 0xBE},
  "LDY": {"#": 0xA0, "z": 0xA4, "a": 0xAC, "zx": 0xB4, "ax": 0xBC},
  "LSR": {"z": 0x46, "A": 0x4A, "a": 0x4E, "zx": 0x56, "ax": 0x5E},
  "NOP": {"i": 0xEA},
  "ORA": {"(x": 0x01, "z": 0x05, "#": 0x09, "a": 0x0D, "y": 0x11, "zx": 0x15, "ay": 0x19, "ax": 0x1D},
  "PHA": {"i": 0x48},
  "PHP": {"i": 0x08},
  "PLA": {"i": 0x68},
  "PLP": {"i": 0x28},
  "ROL": {"z": 0x26, "A": 0x2A, "a": 0x2E, "zx": 0x36, "ax": 0x3E},
  "ROR": {"z": 0x66, "A": 0x6A, "a": 0x6E, "zx": 0x76, "ax": 0x7E},
  "RTI": {"i": 0x40},
  "RTS": {"i": 0x60},
  "SBC": {"(x": 0xE1, "z": 0xE5, "#": 0xE9, "a": 0xED, "y": 0xF1, "zx": 0xF5, "ay": 0xF9, "ax": 0xFD},
  "SEC": {"i": 0x38},
  "SED": {"i": 0xF8},
  "SEI": {"i": 0x78},
  "STA": {"(x": 0x81, "z": 0x85, "a": 0x8D, "y": 0x91, "zx": 0x95, "ay": 0x99, "ax": 0x9D},
  "STX": {"z": 0x86, "a": 0x8E, "zy": 0x96},
  "STY": {"z": 0x84, "a": 0x8C, "zx": 0x94},
  "TAX": {"i": 0xAA},
  "TAY": {"i": 0xA8},
  "TSX": {"i": 0xBA},
  "TXA": {"i": 0x8A},
  "TXS": {"i": 0x9A},
  "TYA": {"i": 0x98},
}
SYM = {}
SRC = open(os.path.join(HERE, "uart.asm")).read().split("\n")


def value(e, final):
    e = e.strip()
    low = {"<": lambda v: v & 255, ">": lambda v: v >> 8}.get(e[0])
    if low:
        e = e[1:]
    e = re.sub(r"\$([0-9A-Fa-f]+)", r"0x\1", e)
    try:
        v = eval(e, {"__builtins__": {}}, SYM)
    except NameError:
        if final:
            raise SystemExit("unknown symbol: " + e)
        v = 0xF000
    return low(v) if low else v


def run(final):
    pc, mem, lst = 0, {}, []
    for n, line in enumerate(SRC, 1):
        l = line.split(";")[0].rstrip()
        b, start = [], pc
        m = re.match(r"\s*\*\s*=\s*(.+)", l)
        q = re.match(r"(\w+)\s*=\s*(.+)", l)
        if m:
            pc = start = value(m[1], final)
        elif q:
            SYM[q[1]] = value(q[2], final)
        elif l.strip():
            t = re.match(r"(\w+):\s*(.*)", l)
            if t:
                SYM[t[1]], l = pc, t[2]
            op, _, a = l.strip().partition(" ")
            a = a.strip()
            if op == ".byte":
                b = [value(x, final) & 255 for x in a.split(",")]
            elif op:
                if op not in OPS:
                    raise SystemExit("line %d: unknown instruction %s" % (n, op))
                o = OPS[op]
                y = re.match(r"\((.+)\),Y$", a)
                i = re.match(r"([^,]+),([XY])$", a)
                if a in ("", "A"):
                    b = [o["A" if a else "i"]]
                elif a[0] == "#":
                    b = [o["#"], value(a[1:], final) & 255]
                elif "r" in o:
                    d = value(a, final) - pc - 2
                    if final and not -128 <= d < 128:
                        raise SystemExit("line %d: branch too far" % n)
                    b = [o["r"], d & 255]
                elif y:
                    b = [o["y"], value(y[1], final)]
                else:
                    x = i[2].lower() if i else ""
                    v = value(i[1] if i else a, final)
                    b = [o["z" + x], v] if v < 256 and "z" + x in o else [o["a" + x], v & 255, v >> 8]
        for k, v in enumerate(b):
            if final:
                if pc + k in mem or not any(s <= pc + k <= e for s, e in ZONES):
                    raise SystemExit("line %d: address %04X not free" % (n, pc + k))
                mem[pc + k] = v
        pc += len(b)
        lst.append("%-5s %-9s %s" % ("%04X" % start if b else "", " ".join("%02X" % v for v in b), line))
    return mem, lst


run(False)
run(False)
MEM, LST = run(True)
open(os.path.join(OUT, "uart.mem"), "w", newline="\n").write("".join("%04X %02X\n" % x for x in sorted(MEM.items())))
open(os.path.join(HERE, "uart.lst"), "w").write("\n".join(LST) + "\n")
print("uart.mem: %d bytes" % len(MEM))
