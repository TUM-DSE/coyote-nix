"""Compile the original and packaged xilplmi XPlmi_GicAddTask and run the same IPI cases."""

import pathlib
import re
import subprocess
import sys

original, patched, driver, api, harness, out = map(pathlib.Path, sys.argv[1:])


def function(text, name):
    start = re.search(r"^void " + name + r"\(u32 PlmIntrId\)\n\{", text, re.M)
    assert start, name
    end = text.index("\n}", start.end()) + 2
    return text[start.start() : end]


# Use the actual installed driver structure definitions, including array bound,
# not a hand-written approximation of the fields touched by the patch.
header = driver.read_text()
structs = "\n".join(
    re.findall(r"typedef struct \{.*?\} XIpiPsu(?:_Target|_Config)?;", header, re.S)
)
assert len(re.findall(r"typedef struct", structs)) == 3
prototype = re.search(
    r"^XIpiPsu \*XPlmi_GetIpiInstance\(void\);", api.read_text(), re.M
)
assert prototype
prefix = """
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
typedef uint32_t u32;
typedef uintptr_t UINTPTR;
#define XIPIPSU_MAX_TARGETS 4U
#define XPLMI_IPI_MASK_COUNT XIPIPSU_MAX_TARGETS
#define XPLMI_IPI_DEVICE_ID 0U
#define XPLMI_IPI_INTR_ID 19U
#define XPLMI_IOMODULE_PMC_GIC_IRQ 0x10000U
#define IPI_PMC_ISR 0U
#define IPI_PMC_IMR 1U
#define IPI_PMC_IDR 2U
u32 Xil_In32(u32 address);
void XPlmi_Out32(u32 address, u32 value);
void XPlmi_GicIntrAddTask(u32 id);
u32 XPlmi_GetIpiIntrId(u32 index);
"""
out.mkdir(exist_ok=True)
cases = [
    "sparse",
    "masked",
    "low",
    "simultaneous",
    "mixed",
    "unknown",
    "idle",
    "non-ipi",
    "buffer-index",
]
red_cases = {"sparse", "simultaneous", "mixed", "buffer-index"}
for label, source in [("original", original), ("patched", patched)]:
    unit = out / (label + ".c")
    unit.write_text(
        prefix
        + structs
        + "\n"
        + prototype.group()
        + "\n"
        + function(source.read_text(), "XPlmi_GicAddTask")
        + "\n"
        + harness.read_text()
    )
    binary = out / label
    subprocess.run(
        ["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", str(unit), "-o", str(binary)],
        check=True,
    )
    log = []
    for case in cases:
        result = subprocess.run(
            [str(binary.resolve()), case], capture_output=True, text=True
        )
        expected = 1 if label == "original" and case in red_cases else 0
        line = f"{label} {case}: exit={result.returncode} expected={expected}\n{result.stdout}{result.stderr}"
        print(line, end="", flush=True)
        log.append(line)
        assert result.returncode == expected, line
    (out / (label + ".log")).write_text("".join(log))
