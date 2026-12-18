"""Generate local finisher poses from three WolvenKit NPC animation exports."""

import argparse
import json
import struct
from pathlib import Path

from build_mantis_tracks import channel_at, elements, floats


def load_clip(path):
    raw = path.read_bytes()
    size, tag = struct.unpack_from("<II", raw, 12)
    if raw[:4] != b"glTF" or tag != 0x4E4F534A:
        raise ValueError(f"{path} is not a glTF binary")
    doc = json.loads(raw[20:20 + size])
    binary = raw[28 + size:]
    animation, = (clip for clip in doc["animations"] if clip["name"] == "finisher_mantis_blades_01")
    nodes = doc["nodes"]
    children = [next(i for i, node in enumerate(nodes) if node["name"] == "Hips")]
    for index in children:
        children.extend(nodes[index].get("children", ()))
    joints = tuple(nodes[i]["name"] for i in doc["skins"][0]["joints"] if i in children)
    parents = {nodes[child]["name"]: node["name"] for node in nodes for child in node.get("children", ())}
    tracks = {}
    for channel in animation["channels"]:
        target = channel["target"]
        name, prop = nodes[target["node"]]["name"], target["path"]
        if name not in joints or prop not in ("translation", "rotation"):
            continue
        sampler = animation["samplers"][channel["sampler"]]
        times = [value[0] for value in elements(doc, binary, sampler["input"])]
        if len(times) > 1 and sampler.get("interpolation", "LINEAR") != "LINEAR":
            raise ValueError(f"{path} contains a non-linear track for {name}")
        tracks[name, prop] = times, elements(doc, binary, sampler["output"])
    if len(joints) < 60 or len(tracks) != 2 * len(joints):
        raise ValueError(f"{path} has incomplete finisher poses")
    return joints, tuple(parents[joint] for joint in joints), tracks


def interpolate_pose(left, right, weight, rotation):
    # channel_at takes a time on a pair of keys, including shortest-arc quaternion blending.
    return channel_at((0, 1), (left, right), weight, rotation)


def fall_value(track, time, rotation):
    if time <= .18:
        return channel_at(*track, (53 + time * 28) / 30, rotation)
    if time >= .39:
        return channel_at(*track, min(114, 90 + (time - .39) * 33) / 30, rotation)
    progress = (time - .18) / .21
    return interpolate_pose(channel_at(*track, 58.04 / 30, rotation),
                            channel_at(*track, 90 / 30, rotation),
                            progress * progress * (3 - 2 * progress), rotation)


def pose_row(joints, tracks, sample, is_fall=False):
    row = []
    for name in joints:
        position, rotation = tracks[name, "translation"], tracks[name, "rotation"]
        if is_fall:
            x, y, z = fall_value(position, sample, False)
            i, j, k, r = fall_value(rotation, sample, True)
            if name == "Hips":
                start_x, _, start_z = channel_at(*position, 53 / 30, False)
                x, z = start_x + .65 * (x - start_x), start_z + .47 * (z - start_z)
        else:
            x, y, z = channel_at(*position, sample, False)
            i, j, k, r = channel_at(*rotation, sample, True)
        row.append(f"{{{floats((x, -z, y))},{floats((i, -k, j, r))}}}")
    return "    {" + ",".join(row) + "},"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for rig in ("ma", "mb", "wa"):
        parser.add_argument(f"--{rig}", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    lines = ["#pragma once", "// Generated from local Cyberpunk animation exports.",
             "namespace pco::victim::tracks {"]
    reference = None
    for rig in ("ma", "mb", "wa"):
        joints, parents, tracks = load_clip(getattr(args, rig))
        if reference is None:
            reference = joints, parents
            lines.extend([
                f"inline constexpr size_t JointCount = {len(joints)};",
                "using Frame = std::array<JointPose, JointCount>;",
                "inline constexpr const char* Joints[] = {" + ", ".join(map(json.dumps, joints)) + "};",
                "inline constexpr const char* Parents[] = {" + ", ".join(map(json.dumps, parents)) + "};",
            ])
        elif reference != (joints, parents):
            raise ValueError("The three rigs have different body joint mappings")
        for name, first, last, is_fall in (("Hit", 9, 53, False), ("Fall", 0, 36, True)):
            lines.append(f"inline constexpr Frame {rig.upper()}{name}[] = {{")
            lines.extend(pose_row(joints, tracks, frame / 30, is_fall) for frame in range(first, last + 1))
            lines.append("};")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(lines + ["}", ""]), encoding="ascii")


if __name__ == "__main__":
    main()
