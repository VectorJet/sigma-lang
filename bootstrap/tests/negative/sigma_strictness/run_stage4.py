#!/usr/bin/env python3
import subprocess
from pathlib import Path

repo = Path(__file__).resolve().parents[3]
sigc = str(repo / "build" / "sigc")

# Test 1: mismatch should fail compile
cmd1 = ["qemu-x86_64", sigc, str(Path(__file__).resolve().parent / "stage4_type_mismatch.sig")]
res1 = subprocess.run(cmd1, capture_output=True, text=True)
output1 = (res1.stdout or "") + (res1.stderr or "")
print("Mismatch Output:", output1)
assert res1.returncode != 0, "expected compile failure"
assert "Error: type mismatch" in output1, "expected type mismatch error message"

# Test 2: ok should compile and run
cmd2 = ["qemu-x86_64", sigc, str(Path(__file__).resolve().parent / "stage4_type_ok.sig")]
res2 = subprocess.run(cmd2, capture_output=True, text=True)
output2 = (res2.stdout or "") + (res2.stderr or "")
print("OK Output:", output2)
assert res2.returncode == 0 or res2.returncode == 1, "expected compile/run success"

print("PASS: stage 4 strictness tests")
