#!/usr/bin/env python3
"""Checks the R5 ELF contract's declared read-only data region.

Builds small ARM ELF32 images in memory and runs `validate` from nix/tools/check-r5-elf.py on
them. The accepted image has one read-only section inside `readOnlyData`. Each rejected image
differs from it in one way: a writable segment, an executable segment, a writable section, or a
segment outside the declared region.

usage: r5-elf-readonly-data.py CHECKER_PY
"""

import hashlib
import importlib.util
import json
import struct
import sys
import tempfile
from pathlib import Path

SHT_PROGBITS, SHT_SYMTAB, SHT_STRTAB, SHT_NOBITS = 1, 2, 3, 8
SHF_WRITE, SHF_ALLOC, SHF_EXECINSTR = 0x1, 0x2, 0x4
PF_X, PF_W, PF_R = 0x1, 0x2, 0x4
SHN_ABS = 0xFFF1
OCM_BASE = 0xFFFC0000
OCM_BYTES = 0x40000
TABLE_BYTES = 0x1000
EXPECTED_ENTRY = 0
ABSOLUTE = {
    "__stack_floor": 0x2C800,
    "__svc_stack_top": 0x2F800,
    "__abt_stack_top": 0x2FA00,
    "__und_stack_top": 0x2FC00,
    "__irq_stack_top": 0x2FE00,
    "__fiq_stack_top": 0x30000,
}


def load_checker(path):
    spec = importlib.util.spec_from_file_location("check_r5_elf", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def contract(checker_region):
    fields = {
        "api": "coyote.v80-r5-platform/v1",
        "processor": "psv_cortexr5_0",
        "core": "r5-0",
        "xilinxVersion": "2025.1",
        "hardwareContractSha256": hashlib.sha256(b"fixture").hexdigest(),
        "entry": EXPECTED_ENTRY,
        "atcm": {"base": 0, "bytes": 0x10000},
        "btcm": {"base": 0x20000, "bytes": 0x10000},
        "scratch": {"base": 0x40000000, "bytes": 0x1000},
        "bootState": {
            "coldResetRequired": True,
            "armExceptions": True,
            "littleEndian": True,
            "cachesDisabled": True,
            "delayedHandoff": True,
            "warmRehandoffSupported": False,
            "tcmEcc": "platform-managed-unverified",
        },
        "vectorsBytes": 32,
        "statusAddress": 0x20000,
        "statusBytes": 64,
        "requiredSymbols": [
            "_start",
            "r5_main",
            "r5_exception_trap",
            "r5_internal_trap",
        ],
        "absoluteSymbols": {name: value for name, value in ABSOLUTE.items()},
    }
    if checker_region is not None:
        fields["readOnlyData"] = checker_region
    unhashed = dict(fields)
    canonical = json.dumps(unhashed, sort_keys=True, separators=(",", ":")).encode()
    fields["platformContractId"] = hashlib.sha256(canonical).hexdigest()
    return fields


def build_elf(table_base, table_segment_flags, table_section_flags):
    """ET_EXEC ARM image: vectors (ATCM, R+X), a table segment and section, and the status NOBITS."""
    shstrtab = (
        b"\0.vectors\0.fixture_status\0.correction_table\0.symtab\0.strtab\0.shstrtab\0"
    )

    def name_offset(name):
        return shstrtab.index(name.encode() + b"\0")

    strtab = b"\0_start\0r5_main\0r5_exception_trap\0r5_internal_trap\0" + b"".join(
        name.encode() + b"\0" for name in ABSOLUTE
    )
    strtab_names = {}
    cursor = 1
    for name in [
        "_start",
        "r5_main",
        "r5_exception_trap",
        "r5_internal_trap",
        *ABSOLUTE,
    ]:
        strtab_names[name] = cursor
        cursor += len(name) + 1

    vectors = b"\0" * 32
    table = bytes(TABLE_BYTES)
    phnum = 3
    ehsize, phentsize, shentsize = 52, 32, 40
    header_bytes = ehsize + phentsize * phnum
    vec_off = header_bytes
    tbl_off = vec_off + len(vectors)
    sym_entries = [(0, 0, 0, 0, 0, 0)]
    functions = [
        ("_start", 0, 4),
        ("r5_main", 8, 4),
        ("r5_exception_trap", 12, 4),
        ("r5_internal_trap", 16, 4),
    ]
    for name, value, size in functions:
        sym_entries.append((strtab_names[name], value, size, (1 << 4) | 2, 0, 1))
    for name, value in ABSOLUTE.items():
        sym_entries.append((strtab_names[name], value, 0, (1 << 4) | 0, 0, SHN_ABS))
    symtab = b"".join(struct.pack("<IIIBBH", *entry) for entry in sym_entries)
    sym_off = tbl_off + len(table)
    str_off = sym_off + len(symtab)
    shstr_off = str_off + len(strtab)
    shdr_off = shstr_off + len(shstrtab)
    shdr_off = (shdr_off + 3) & ~3
    section_count = 7

    def ehdr():
        ident = b"\x7fELF" + bytes([1, 1, 1, 0]) + bytes(8)
        return ident + struct.pack(
            "<HHIIIIIHHHHHH",
            2,
            40,
            1,
            EXPECTED_ENTRY,
            ehsize,
            shdr_off,
            0x05000000,
            ehsize,
            phentsize,
            phnum,
            shentsize,
            section_count,
            6,
        )

    def phdr(kind, offset, vaddr, filesz, memsz, flags, align):
        return struct.pack(
            "<IIIIIIII", kind, offset, vaddr, vaddr, filesz, memsz, flags, align
        )

    program = b"".join(
        [
            phdr(1, vec_off, 0, len(vectors), len(vectors), PF_R | PF_X, 4),
            phdr(
                1, tbl_off, table_base, len(table), len(table), table_segment_flags, 4
            ),
            phdr(1, 0, 0x20000, 0, 64, PF_R | PF_W, 64),
        ]
    )

    def shdr(name, kind, flags, addr, offset, size, link=0, info=0, align=4, entsize=0):
        return struct.pack(
            "<IIIIIIIIII",
            name,
            kind,
            flags,
            addr,
            offset,
            size,
            link,
            info,
            align,
            entsize,
        )

    sections = b"".join(
        [
            shdr(0, 0, 0, 0, 0, 0, align=0),
            shdr(
                name_offset(".vectors"),
                SHT_PROGBITS,
                SHF_ALLOC | SHF_EXECINSTR,
                0,
                vec_off,
                len(vectors),
            ),
            shdr(
                name_offset(".fixture_status"),
                SHT_NOBITS,
                SHF_ALLOC | SHF_WRITE,
                0x20000,
                0,
                64,
                align=64,
            ),
            shdr(
                name_offset(".correction_table"),
                SHT_PROGBITS,
                table_section_flags,
                table_base,
                tbl_off,
                len(table),
            ),
            shdr(
                name_offset(".symtab"),
                SHT_SYMTAB,
                0,
                0,
                sym_off,
                len(symtab),
                link=5,
                info=1,
                entsize=16,
            ),
            shdr(name_offset(".strtab"), SHT_STRTAB, 0, 0, str_off, len(strtab)),
            shdr(name_offset(".shstrtab"), SHT_STRTAB, 0, 0, shstr_off, len(shstrtab)),
        ]
    )
    image = ehdr() + program + vectors + table + symtab + strtab + shstrtab
    image += bytes(shdr_off - len(image)) + sections
    return image


def run_case(checker, region, image, workdir):
    path = Path(workdir) / "image.elf"
    path.write_bytes(image)
    return checker.validate(path, contract(region))


def main(argv):
    if len(argv) != 2:
        raise SystemExit(__doc__)
    checker = load_checker(argv[1])
    region = {
        "section": ".correction_table",
        "base": hex(OCM_BASE),
        "bytes": hex(OCM_BYTES),
    }
    cases = {
        "read-only table in region": (
            region,
            build_elf(OCM_BASE, PF_R, SHF_ALLOC),
            True,
        ),
        "writable segment": (
            region,
            build_elf(OCM_BASE, PF_R | PF_W, SHF_ALLOC),
            False,
        ),
        "executable segment": (
            region,
            build_elf(OCM_BASE, PF_R | PF_X, SHF_ALLOC),
            False,
        ),
        "writable section": (
            region,
            build_elf(OCM_BASE, PF_R, SHF_ALLOC | SHF_WRITE),
            False,
        ),
        "segment outside region": (
            region,
            build_elf(OCM_BASE - 0x100000, PF_R, SHF_ALLOC),
            False,
        ),
        "no read-only region declared": (
            None,
            build_elf(OCM_BASE, PF_R, SHF_ALLOC),
            False,
        ),
    }
    failures = []
    with tempfile.TemporaryDirectory() as workdir:
        for name, (declared, image, expected) in cases.items():
            try:
                report = run_case(checker, declared, image, workdir)
                accepted = True
            except checker.ContractError as error:
                accepted = False
                reason = str(error)
            if accepted != expected:
                failures.append(f"{name}: accepted={accepted} expected={expected}")
            elif accepted and report.get("readOnlyDataSections") != [
                ".correction_table"
            ]:
                failures.append(f"{name}: read-only section not reported")
            print(
                f"{name}: {'accepted' if accepted else 'rejected'}"
                + ("" if accepted else f" ({reason})")
            )
    if failures:
        raise SystemExit("R5 ELF read-only data check failed:\n" + "\n".join(failures))
    print("R5_ELF_READONLY_DATA_PASS cases=%d" % len(cases))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
