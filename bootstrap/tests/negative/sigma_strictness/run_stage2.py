#!/usr/bin/env python3
import subprocess
from pathlib import Path

repo = Path(__file__).resolve().parents[3]
cmd = ["qemu-x86_64", str(repo / "build" / "sigc"),
       str(Path(__file__).resolve().parent / "stage2_unresolved_op.sig")]
res = subprocess.run(cmd, capture_output=True, text=True)

output = (res.stdout or "") + (res.stderr or "")
print("output:", output)
assert res.returncode != 0, "expected non-zero exit"
assert "missing" in output, "expected missing op name in output"
print("PASS: stage 2 negative test")
