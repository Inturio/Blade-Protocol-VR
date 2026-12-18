"""Generate local animation data for the VR port patch from a WolvenKit GLB export."""

import argparse
import bisect
import json
import math
import re
import struct
from pathlib import Path


def elements(doc, binary, index):
    accessor = doc["accessors"][index]
    view = doc["bufferViews"][accessor["bufferView"]]
    dimensions = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}[accessor["type"]]
    assert accessor["componentType"] == 5126 and view["buffer"] == 0 and "sparse" not in accessor
    start = accessor.get("byteOffset", 0) + view.get("byteOffset", 0)
    stride = view.get("byteStride", dimensions * 4)
    fmt = "<" + "f" * dimensions
    return [struct.unpack_from(fmt, binary, start + n * stride) for n in range(accessor["count"])]


def channel_at(times, values, time, orientation):
    upper = bisect.bisect_right(times, time)
    if upper == 0:
        return values[0]
    if upper == len(times):
        return values[-1]
    left, right = values[upper - 1], values[upper]
    weight = (time - times[upper - 1]) / (times[upper] - times[upper - 1])
    if orientation and sum(a * b for a, b in zip(left, right)) < 0:
        right = tuple(-v for v in right)
    out = [a + (b - a) * weight for a, b in zip(left, right)]
    if orientation:
        norm = math.sqrt(sum(v * v for v in out))
        out = [v / norm for v in out]
    return out


def floats(values, rust=False):
    literals = []
    for value in values:
        assert math.isfinite(value)
        literal = f"{value:.9g}"
        literals.append(literal + ("f32" if rust else ("f" if "." in literal or "e" in literal else ".0f")))
    left, right = ("[", "]") if rust else ("{", "}")
    return left + ",".join(literals) + right


def clip(doc, binary, name, bones, samples, rust=False):
    animation, = (a for a in doc["animations"] if a["name"] == name)
    nodes = {node["name"]: node for node in doc["nodes"]}
    tracks = {}
    for channel in animation["channels"]:
        target = channel["target"]
        node = doc["nodes"][target["node"]]["name"]
        if node not in bones or target["path"] not in ("translation", "rotation"):
            continue
        sampler = animation["samplers"][channel["sampler"]]
        times = [v[0] for v in elements(doc, binary, sampler["input"])]
        assert sampler.get("interpolation", "LINEAR") == "LINEAR" or len(times) == 1
        tracks[node, target["path"]] = times, elements(doc, binary, sampler["output"])
    assert len(tracks) == len(bones) * 2 and all(node in nodes for node in bones)
    duration = max(times[-1] for times, _ in tracks.values())
    assert .48 < duration < .80
    frames = []
    for index in range(samples):
        now = duration * index / (samples - 1)
        frame = []
        for node in bones:
            x, y, z = channel_at(*tracks[node, "translation"], now, False)
            i, j, k, r = channel_at(*tracks[node, "rotation"], now, True)
            # WolvenKit rotates the REDengine Z-up basis by -90 degrees about X for GLTF.
            position = floats((x, -z, y), rust)
            rotation = floats((i, -k, j, r), rust)
            frame.append(f"Pose::new({position},{rotation})" if rust else f"{{{position},{rotation}}}")
        frames.append("    [" + ",".join(frame) + "]," if rust else "    {" + ",".join(frame) + "},")
    return frames


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gltf", required=True, type=Path)
    parser.add_argument("--port-source", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--format", choices=("cpp", "rust"), default="cpp")
    args = parser.parse_args()
    raw = args.gltf.read_bytes()
    size, kind = struct.unpack_from("<II", raw, 12)
    assert raw[:4] == b"glTF" and kind == 0x4E4F534A
    doc = json.loads(raw[20:20 + size])
    binary = raw[28 + size:]
    profile = (args.port_source / "include/Anim/MantisDeployment.hpp").read_text()
    bones = re.findall(r'\{"([lr]_[^"\n]+)",', profile)
    assert len(bones) == len(set(bones)) == 54
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if args.format == "rust":
        rust_profile = (args.port_source / "rust/crates/cvr-rig/src/data.rs").read_text(encoding="utf-8")
        profile_names = re.findall(r'MantisDeploymentBone\s*\{\s*name:\s*"([^"]+)"', rust_profile)
        if profile_names != bones:
            raise ValueError("The order of the native Rust Mantis rig differs from the clip export.")
        lines = ["// Local game animation export. Do not distribute this generated file."]
        for variable, name, count in (("EQUIP", "melee_equip", 24), ("UNEQUIP", "melee_unequip", 16)):
            lines += [f"const {variable}: [[Pose; {len(bones)}]; {count}] = [",
                      *clip(doc, binary, name, bones, count, rust=True), "];"]
        args.output.write_text("\n".join(lines + [""]), encoding="ascii")
        return
    parents = {}
    for node in doc["nodes"]:
        for child in node.get("children", []):
            parents[doc["nodes"][child]["name"]] = node["name"]
    order = {name: index for index, name in enumerate(bones)}
    hierarchy = [order.get(parents[name], -1) for name in bones]
    half = len(bones) // 2
    if any(parent >= index or (parent >= 0 and parent // half != index // half)
           or (parent < 0) != (index % half == 0) for index, parent in enumerate(hierarchy)):
        raise ValueError("Unexpected hierarchy in the Mantis animation export.")
    lines = ["#pragma once", "#include <cstdint>", "// Local game animation export. Do not distribute this generated file.",
             "namespace cvr::pco_mantis {", "struct Pose { float position[3], rotation[4]; };",
             f"inline constexpr unsigned BoneCount = {len(bones)};",
             "inline constexpr std::int16_t Parent[BoneCount] = {" + ", ".join(map(str, hierarchy)) + "};"]
    for variable, name, count in (("Equip", "melee_equip", 24), ("Unequip", "melee_unequip", 16)):
        lines += [f"inline constexpr Pose {variable}[{count}][BoneCount] = {{",
                  *clip(doc, binary, name, bones, count), "};"]
    args.output.write_text("\n".join(lines + ["}", ""]), encoding="ascii")


if __name__ == "__main__":
    main()
