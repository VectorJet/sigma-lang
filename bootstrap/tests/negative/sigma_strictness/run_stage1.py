#!/usr/bin/env python3
import subprocess
from pathlib import Path

repo = Path(__file__).resolve().parents[3]
cmd = ["qemu-x86_64", str(repo / "build" / "sigc"),
       str(Path(__file__).resolve().parent / "stage1_cascade.sig")]
res = subprocess.run(cmd, capture_output=True, text=True)

output = (res.stdout or "") + (res.stderr or "")
errors = [ln for ln in output.splitlines() if "Error:" in ln]
print("stdout:", res.stdout)
print("stderr:", res.stderr)
print("errors found:", len(errors))
assert res.returncode != 0, "expected non-zero exit"
assert len(errors) == 1, f"expected exactly one Error line, got {len(errors)}"
print("PASS: stage 1 negative test")
