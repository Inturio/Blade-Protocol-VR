"""Check Mantis relocations against an offline copy of the Cyberpunk 2.51 map."""

import argparse
import re
import struct
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("addresses", type=Path)
    parser.add_argument("sdk", type=Path)
    parser.add_argument("dll", type=Path)
    args = parser.parse_args()

    # The map is over 130 MB. Extract only primary hashes, excluding secondary hashes.
    data = args.addresses.read_bytes()
    if not re.search(rb'"Linker map timestamp":\s*"6b0dcf48\b', data[:512], re.I):
        parser.error("Expected the 2.51 linker map (3.0.88.65183)")
    hashes = {int(m[1]) for m in re.finditer(rb'"hash":\s*"(\d+)"', data)}
    header = args.sdk / "include/RED4ext/Detail/AddressHashes.hpp"
    constants = dict(re.findall(
        r"constexpr std::uint32_t (\w+)\s*=\s*(0x[\dA-Fa-f]+|\d+)[UL]*;",
        header.read_text(encoding="utf-8")))
    if len(constants) != 128:
        parser.error("Expected 128 address constants from RED4ext.SDK bbfb4d09")

    # This is a static regression check, not a proof of runtime calls.
    binary = args.dll.read_bytes()
    stale = {"CGlobalFunction_ctor": 4201325776, "Memory_PoolStorage_OOM": 3578730042,
             "Memory_Vault_Free": 859968306, "Handle_DecWeakRef": 859509764}
    found = {name for name, value in stale.items() if struct.pack("<I", value) in binary}
    if found:
        parser.error(f"Found obsolete 2.50 constants in the DLL: {sorted(found)}")
    missing = {name for name, value in constants.items() if int(value, 0) not in hashes}
    if missing:
        parser.error(f"SDK constants missing from the game map: {sorted(missing)}")
    seen = {name for name, value in constants.items() if struct.pack("<I", int(value, 0)) in binary}
    required = {"CBaseFunction_ctor", "CBaseFunction_RegisteredHandlerCount",
                "CGlobalFunction_vtbl", "OpcodeHandlers"}
    if not required <= seen:
        parser.error(f"Missing registration constants in the DLL: {sorted(required - seen)}")
    print(f"{len(hashes)} game hashes, {len(constants)} SDK constants resolved, "
          f"{len(seen)} found in the DLL, all four registration constants present.")


if __name__ == "__main__":
    main()
