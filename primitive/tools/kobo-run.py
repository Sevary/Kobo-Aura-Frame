#!/usr/bin/env python3
"""Runs a static Kobo ARM binary (such as .adds/Primitive/bin/primitive) on the PC with the Unicorn CPU emulator.

    python tools/kobo-run.py [--root DIR] [--cpu-time] [--profile NM.txt] BINARY [ARGS...]

The binary runs unchanged, with its own newlib maths, so its results are bit-identical to the Kobo's.
Only the Linux system calls that src/primitive/sys/syscalls.c makes are emulated. Absolute paths the program opens are
taken relative to --root (default: the current directory), so "/tmp/x.pgm" becomes ROOT/tmp/x.pgm.
--profile takes "arm-none-eabi-nm -n" output of an unstripped build and prints where the instructions went.
Needs: pip install unicorn
"""
import argparse
import os
import struct
import sys
import time

from unicorn import (UC_ARCH_ARM, UC_HOOK_BLOCK, UC_HOOK_INTR, UC_MODE_ARM, UC_PROT_ALL, Uc, UcError)
from unicorn.arm_const import (UC_ARM_REG_C1_C0_2, UC_ARM_REG_CPSR, UC_ARM_REG_FPEXC, UC_ARM_REG_PC, UC_ARM_REG_R0,
                               UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3, UC_ARM_REG_R7, UC_ARM_REG_SP,
                               UC_CPU_ARM_CORTEX_A8)

PAGE = 0x1000
STACK_TOP = 0xBF000000
STACK_SIZE = 8 << 20

ENOENT, EBADF, ENOMEM, ENOTTY, ENOSYS = 2, 9, 12, 25, 38
O_ACCMODE, O_CREAT, O_EXCL, O_TRUNC, O_APPEND = 3, 0o100, 0o200, 0o1000, 0o2000


def page_down(a):
    return a & ~(PAGE - 1)


def page_up(a):
    return (a + PAGE - 1) & ~(PAGE - 1)


class Kobo:
    def __init__(self, binary, argv, root):
        self.root = root
        self.uc = Uc(UC_ARCH_ARM, UC_MODE_ARM)
        self.uc.ctl_set_cpu_model(UC_CPU_ARM_CORTEX_A8)
        self.files = {}
        self.next_fd = 3
        self.status = None
        self.load(binary)
        self.setup_stack(argv)
        # Enable VFP/NEON for user code: CPACR full access to cp10/cp11, then FPEXC.EN.
        self.uc.reg_write(UC_ARM_REG_C1_C0_2, self.uc.reg_read(UC_ARM_REG_C1_C0_2) | (0xF << 20))
        self.uc.reg_write(UC_ARM_REG_FPEXC, 0x40000000)
        self.uc.hook_add(UC_HOOK_INTR, self.on_interrupt)

    def load(self, path):
        data = open(path, "rb").read()
        if data[:4] != b"\x7fELF" or data[4] != 1 or struct.unpack_from("<H", data, 18)[0] != 40:
            sys.exit(f"{path}: not a 32-bit ARM ELF")
        self.entry, phoff = struct.unpack_from("<II", data, 24)
        phentsize, phnum = struct.unpack_from("<HH", data, 42)
        end = 0
        for i in range(phnum):
            p_type, off, vaddr, _, filesz, memsz, _, _ = struct.unpack_from("<8I", data, phoff + i * phentsize)
            if p_type != 1:     # PT_LOAD
                continue
            lo, hi = page_down(vaddr), page_up(vaddr + memsz)
            self.uc.mem_map(lo, hi - lo, UC_PROT_ALL)
            self.uc.mem_write(vaddr, data[off:off + filesz])
            end = max(end, hi)
        self.brk_start = self.brk = self.brk_mapped = end

    def setup_stack(self, argv):
        self.uc.mem_map(STACK_TOP - STACK_SIZE, STACK_SIZE, UC_PROT_ALL)
        env = ["HOME=/", "PATH=/bin:/usr/bin"]
        strings = b""
        offsets = []
        for s in argv + env:
            offsets.append(len(strings))
            strings += s.encode() + b"\0"
        str_base = (STACK_TOP - len(strings) - 64) & ~15
        self.uc.mem_write(str_base, strings)
        words = [len(argv)] + [str_base + o for o in offsets[:len(argv)]] + [0] \
            + [str_base + o for o in offsets[len(argv):]] + [0, 0, 0]      # envp NULL, empty auxv
        sp = (str_base - 4 * len(words)) & ~15
        self.uc.mem_write(sp, struct.pack(f"<{len(words)}I", *words))
        self.uc.reg_write(UC_ARM_REG_SP, sp)

    def host_path(self, guest):
        return os.path.join(self.root, guest.lstrip("/")) if guest.startswith("/") else os.path.join(self.root, guest)

    def cstr(self, addr):
        out = b""
        while True:
            chunk = bytes(self.uc.mem_read(addr + len(out), 64))
            if b"\0" in chunk:
                return (out + chunk[:chunk.index(b"\0")]).decode("utf-8", "surrogateescape")
            out += chunk

    def run(self):
        try:
            self.uc.emu_start(self.entry, 0)
        except UcError as e:
            pc = self.uc.reg_read(UC_ARM_REG_PC)
            sys.stdout.flush()
            sys.exit(f"kobo-run: CPU fault {e} at pc=0x{pc:08x}")
        return self.status if self.status is not None else 1

    def on_interrupt(self, uc, intno, _):
        if intno != 2:      # EXCP_SWI
            pc = uc.reg_read(UC_ARM_REG_PC)
            sys.stdout.flush()
            print(f"kobo-run: exception {intno} at pc=0x{pc:08x}", file=sys.stderr)
            self.status = 128 + 4 if intno == 1 else 128 + 11
            uc.emu_stop()
            return
        nr = uc.reg_read(UC_ARM_REG_R7)
        a = [uc.reg_read(r) for r in (UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3)]
        handler = getattr(self, f"sys_{nr}", None)
        if handler is None:
            print(f"kobo-run: unhandled syscall {nr}", file=sys.stderr)
            r = -ENOSYS
        else:
            r = handler(*a)
        if r is not None:
            uc.reg_write(UC_ARM_REG_R0, r & 0xFFFFFFFF)

    # ---- system calls (Linux ARM EABI numbers) ----

    def sys_1(self, status, *_):        # exit
        self.status = status & 0xFF
        self.uc.emu_stop()

    sys_248 = sys_1                     # exit_group

    def sys_3(self, fd, buf, n, _):     # read
        if fd == 0:
            data = sys.stdin.buffer.read1(n) if hasattr(sys.stdin.buffer, "read1") else sys.stdin.buffer.read(n)
        elif fd in self.files:
            data = self.files[fd].read(n)
        else:
            return -EBADF
        self.uc.mem_write(buf, data)
        return len(data)

    def sys_4(self, fd, buf, n, _):     # write
        data = bytes(self.uc.mem_read(buf, n))
        if fd in (1, 2):
            stream = sys.stdout if fd == 1 else sys.stderr
            stream.flush()
            stream.buffer.write(data)
            stream.buffer.flush()
        elif fd in self.files:
            self.files[fd].write(data)
        else:
            return -EBADF
        return n

    def sys_5(self, path, flags, mode, _):  # open
        host = self.host_path(self.cstr(path))
        acc = flags & O_ACCMODE
        try:
            if flags & O_CREAT:
                if flags & O_EXCL and os.path.exists(host):
                    return -17
                if not os.path.exists(host) or flags & O_TRUNC:
                    open(host, "wb").close()
            elif not os.path.exists(host):
                return -ENOENT
        except OSError as e:
            return -(e.errno or ENOENT)
        if acc == 0:
            m = "rb"
        elif flags & O_APPEND:
            m = "ab" if acc == 1 else "a+b"
        else:
            m = "r+b"
            if flags & O_TRUNC:
                open(host, "wb").close()
        try:
            f = open(host, m)
        except OSError as e:
            return -(e.errno or ENOENT)
        fd = self.next_fd
        self.next_fd += 1
        self.files[fd] = f
        return fd

    def sys_6(self, fd, *_):            # close
        f = self.files.pop(fd, None)
        if f is None:
            return 0 if fd < 3 else -EBADF
        f.close()
        return 0

    def sys_19(self, fd, off, whence, _):   # lseek
        if fd not in self.files:
            return -EBADF
        off = off - (1 << 32) if off & 0x80000000 else off
        return self.files[fd].seek(off, whence)

    def sys_10(self, path, *_):         # unlink
        try:
            os.remove(self.host_path(self.cstr(path)))
            return 0
        except OSError:
            return -ENOENT

    def sys_38(self, old, new, *_):     # rename
        try:
            os.replace(self.host_path(self.cstr(old)), self.host_path(self.cstr(new)))
            return 0
        except OSError:
            return -ENOENT

    def sys_39(self, path, *_):         # mkdir
        try:
            os.mkdir(self.host_path(self.cstr(path)))
            return 0
        except FileExistsError:
            return -17
        except OSError:
            return -ENOENT

    def sys_20(self, *_):               # getpid
        return 1000

    def sys_37(self, pid, sig, *_):     # kill (abort() lands here); signal 0 only asks whether pid exists: it does
        if sig == 0:
            return 0
        print(f"kobo-run: signal {sig}", file=sys.stderr)
        self.status = 128 + sig
        self.uc.emu_stop()
        return 0

    def sys_45(self, addr, *_):         # brk
        if addr == 0 or addr < self.brk_start:
            return self.brk
        if addr > self.brk_mapped:
            hi = page_up(addr)
            try:
                self.uc.mem_map(self.brk_mapped, hi - self.brk_mapped, UC_PROT_ALL)
            except UcError:
                return self.brk
            self.brk_mapped = hi
        self.brk = addr
        return addr

    def sys_54(self, fd, req, arg, _):  # ioctl: nothing is a terminal
        return -ENOTTY

    def sys_78(self, tv, *_):           # gettimeofday
        t = time.time()
        self.uc.mem_write(tv, struct.pack("<ii", int(t), int(t % 1 * 1e6)))
        return 0

    def sys_263(self, clk, ts, *_):     # clock_gettime
        t = time.perf_counter() if clk == 1 else time.time()
        self.uc.mem_write(ts, struct.pack("<ii", int(t), int(t % 1 * 1e9)))
        return 0

    def sys_162(self, req, *_):         # nanosleep
        sec, nsec = struct.unpack("<ii", bytes(self.uc.mem_read(req, 8)))
        time.sleep(sec + nsec / 1e9)
        return 0

    def sys_122(self, buf, *_):         # uname
        fields = ["Linux", "pc", "kobo-run", "unicorn", "armv7l", ""]
        self.uc.mem_write(buf, b"".join(f.encode().ljust(65, b"\0") for f in fields))
        return 0

    def sys_197(self, fd, buf, *_):     # fstat64
        if fd in (0, 1, 2):
            mode, size = 0o20620, 0     # character device
        elif fd in self.files:
            f = self.files[fd]
            f.flush()
            mode, size = 0o100644, os.fstat(f.fileno()).st_size
        else:
            return -EBADF
        st = bytearray(104)
        struct.pack_into("<I", st, 16, mode)
        struct.pack_into("<I", st, 20, 1)
        struct.pack_into("<q", st, 48, size)
        struct.pack_into("<I", st, 56, 4096)
        self.uc.mem_write(buf, bytes(st))
        return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=".", help="directory that absolute guest paths are relative to")
    ap.add_argument("--cpu-time", action="store_true", help="print the emulation time to stderr")
    ap.add_argument("--profile", help="nm -n output of the same binary, unstripped: print instructions per function")
    ap.add_argument("binary")
    ap.add_argument("args", nargs=argparse.REMAINDER)
    o = ap.parse_args()
    t = time.perf_counter()
    k = Kobo(o.binary, [os.path.basename(o.binary)] + o.args, os.path.abspath(o.root))
    blocks = {}
    if o.profile:
        def on_block(uc, addr, size, _):
            blocks[addr] = blocks.get(addr, 0) + size // 2     # roughly instructions (Thumb-2: 2-4 bytes)
        k.uc.hook_add(UC_HOOK_BLOCK, on_block)
    status = k.run()
    if o.profile:
        import bisect
        syms = []
        for line in open(o.profile):
            f = line.split()
            if len(f) == 3 and f[1] in "tTwW":
                syms.append((int(f[0], 16), f[2]))
        syms.sort()
        addrs = [a for a, _ in syms]
        per = {}
        for addr, n in blocks.items():
            i = bisect.bisect_right(addrs, addr & ~1) - 1
            name = syms[i][1] if i >= 0 else "?"
            per[name] = per.get(name, 0) + n
        total = sum(per.values())
        for name, n in sorted(per.items(), key=lambda kv: -kv[1])[:30]:
            print(f"{n / total * 100:6.2f} %  {name}", file=sys.stderr)
    if o.cpu_time:
        print(f"kobo-run: {time.perf_counter() - t:.2f} s, exit status {status}", file=sys.stderr)
    sys.exit(status)


if __name__ == "__main__":
    main()
