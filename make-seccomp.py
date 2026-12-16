#!/usr/bin/env python3
"""Build seccomp-game.bpf: a filter that makes a few dangerous syscalls fail
with EPERM inside the sandbox. Games, Wine and Proton never need them; they
are the usual tools for breaking out of a user-namespace sandbox.

Needs libseccomp's Python bindings: `sudo apt install python3-seccomp`
(Fedora: python3-libseccomp), or `pip install pyseccomp`.

Usage: ./make-seccomp.py [output-file]   (default: seccomp-game.bpf next to this script)
"""
import os
import sys

try:
    import seccomp
except ImportError:
    try:
        import pyseccomp as seccomp
    except ImportError:
        sys.exit("error: install python3-seccomp (or: pip install pyseccomp)")

BLOCKED = [
    "mount", "umount2", "pivot_root",                # filesystem tricks
    "unshare", "setns",                              # new or other namespaces
    "kexec_load", "kexec_file_load", "reboot",       # replace or stop the kernel
    "init_module", "finit_module", "delete_module",  # kernel modules
    "bpf",                                           # eBPF programs
    "add_key", "request_key", "keyctl",              # kernel keyrings
    "swapon", "swapoff",
    "ioperm", "iopl",                                # raw hardware ports
    "acct", "quotactl", "nfsservctl", "syslog",
]

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "seccomp-game.bpf")

f = seccomp.SyscallFilter(defaction=seccomp.ALLOW)
for name in BLOCKED:
    f.add_rule(seccomp.ERRNO(1), name)  # 1 = EPERM

with open(out, "wb") as fh:
    f.export_bpf(fh)
print(f"wrote {out} ({len(BLOCKED)} syscalls blocked)")
