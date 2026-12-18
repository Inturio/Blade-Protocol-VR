"""Build and verify PhysicalCombatOverhaulVRMantisHybrid.archive + .archive.xl.

Builds the native and hybrid blade appearances, the hybrid first-person forearms,
and the material and particle effects. The otherwise unchanged native blades
keep their three original skinning joints.
"""

import argparse
from copy import deepcopy
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import subprocess

import numpy as np
from PIL import Image, ImageFilter


DEPOT = Path("pco_vr/mantis")
PACKAGE = "PhysicalCombatOverhaulVRMantisHybrid"
SIDES = ("left", "right")
BODY_RIGS = ("ma", "wa")
FPP_BLADE_DIR = Path("base/characters/cyberware/player/a0_003__mantisblade/entities/meshes")
FPP_APPEARANCES = ["default", "thermal", "electric", "chemical", "max_tac"]
HEAT_LEVELS = 30
HEAT_MASK = "pco_vr\\mantis\\blade_heat.xbm"
HEAT_APPEARANCES = ("default", "electric", "chemical", "max_tac")
HEAT_SHADER = "base\\fx\\_shaders\\multilayer_blackbody_inject.mt"
NATIVE_EDGE_APP = FPP_BLADE_DIR.parent.parent / "appearances/a0_003_wa__mantisblades_edge.app"
FRICTION_FX = "pco_vr\\mantis\\pco_mantis_friction_material.effect"
STOCK_THERMAL_FX = "w_mantisblades_idle_thermal_material.effect"
DROP_MESH = "pco_vr\\mantis\\blood_round.mesh"
# Captured frames of the native opening animation baked for the hybrid arm. The motion eases out,
# so the late frames 168 and 216 add little and are skipped.
BONE_FRAMES = (24, 48, 72, 96, 120, 144, 192, 240)
BONE_PARTS = ("mech", "edge")
BONE_STATIC_TOLERANCE_M = .0005
LUA_BONE_POSES = Path("red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/hybrid_bone_poses.lua")
GLTF_WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
GLTF_DTYPES = {5120: "<i1", 5121: "<u1", 5122: "<i2", 5123: "<u2", 5125: "<u4", 5126: "<f4"}
BLOOD_DROP_PARTICLE = "pco_vr\\mantis\\pco_mantis_blood_drop.particle"
BLOOD_FLICK_PARTICLE = "pco_vr\\mantis\\pco_mantis_blood_flick.particle"
BLOOD_TEXTURE = "base\\surfaces\\textures\\decals\\blood\\blood_decal_02_d.xbm"

# Deployed open poses in mount_frame (REDengine Z-up) from MantisDeployment.hpp.
OPEN_JOINTS = {
    "left": [
        # l_blade02_JNT
        ((-0.0199316847, -0.117530645, 0.146164446),
         (0.0667671096, 0.102171611, -0.688812788, -0.714590832)),
        # l_blade03_JNT (reference frame)
        ((-0.0224484695, 0.0621463237, 0.188576443),
         (0.0816022771, 0.0867413841, -0.68721317, -0.71662756)),
        # l_blade04_JNT
        ((-0.0112360224, 0.326790519, 0.18972463),
         (0.0876372894, 0.080473846, -0.686494833, -0.717334308)),
    ],
    "right": [
        # r_blade02_JNT
        ((0.0199223037, -0.117533893, 0.146162725),
         (-0.714594276, 0.688812664, 0.10215846, -0.0667516518)),
        # r_blade03_JNT (reference frame)
        ((0.0224364232, 0.0621421683, 0.188571576),
         (-0.71662905, 0.687214357, 0.0867321154, -0.0815890509)),
        # r_blade04_JNT
        ((0.0112237628, 0.326785392, 0.189722042),
         (-0.717335386, 0.686496482, 0.0804645264, -0.0876241074)),
    ],
}


def run(cli, *args, import_one=False):
    cmd = [str(cli), *map(str, args)]
    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    failed = res.returncode or re.search(r"\[[^\]]*:\s*Error\s*\]", res.stdout)
    if failed and not (import_one and "Imported 1/1 file(s)" in res.stdout):
        raise RuntimeError(f"WolvenKit failed: {cmd}\n{res.stdout[-3000:]}\n{res.stderr[-3000:]}")
    return res.stdout


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False), encoding="utf-8")


def cname(val):
    return {"$type": "CName", "$storage": "string", "$value": val}


def respath(val):
    return {"$type": "ResourcePath", "$storage": "string", "$value": val}


def qnorm(q):
    n = math.sqrt(sum(c * c for c in q))
    return tuple(c / n for c in q)


def qconj(q):
    return (-q[0], -q[1], -q[2], q[3])


def qmul(a, b):
    return (
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    )


def qrot(q, v):
    qv = (v[0], v[1], v[2], 0.0)
    r = qmul(qmul(q, qv), qconj(q))
    return (r[0], r[1], r[2])


def q_to_mat3(q):
    x, y, z, w = qnorm(q)
    return (
        (1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)),
        (2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)),
        (2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)),
    )


def mat4_from_pq(p, q):
    r = q_to_mat3(q)
    return [
        [r[0][0], r[0][1], r[0][2], p[0]],
        [r[1][0], r[1][1], r[1][2], p[1]],
        [r[2][0], r[2][1], r[2][2], p[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]


def gltf_joint(name, transform):
    axes = transform[:3, :3]
    scales = np.linalg.norm(axes, axis=0)
    m = axes / scales
    a, b, c = m
    sym = np.array([
        [a[0]-b[1]-c[2], a[1]+b[0], a[2]+c[0], c[1]-b[2]],
        [a[1]+b[0], b[1]-a[0]-c[2], b[2]+c[1], a[2]-c[0]],
        [a[2]+c[0], b[2]+c[1], c[2]-a[0]-b[1], b[0]-a[1]],
        [c[1]-b[2], a[2]-c[0], b[0]-a[1], a[0]+b[1]+c[2]],
    ])
    _, basis = np.linalg.eigh(sym)
    q = basis[:, -1]
    assert np.allclose(np.array(q_to_mat3(q)) * scales, axes, atol=1e-5), name
    return {"name": name, "translation": transform[:3, 3].tolist(), "rotation": q.tolist(), "scale": scales.tolist()}


def mat4_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def mat4_from_colmajor(col):
    return [[col[c * 4 + r] for c in range(4)] for r in range(4)]


def mat4_apply_pt(m, v):
    return (
        m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2] + m[0][3],
        m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2] + m[1][3],
        m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2] + m[2][3],
    )


def mat4_apply_dir(m, v):
    return (
        m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2],
        m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2],
        m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2],
    )


def cp_to_gltf_mat4(m_cp):
    """Conjugate REDengine Z-up transform into glTF Y-up: (x,y,z)_cp -> (x, z, -y)_gltf."""
    c = [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, -1.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    cinv = [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, -1.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    return mat4_mul(mat4_mul(c, m_cp), cinv)


def read_accessor(spec, buf, idx):
    acc = spec["accessors"][idx]
    bv = spec["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = bv.get("byteStride", 0)
    ct_map = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
    n_map = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
    fmt_c, csz = ct_map[acc["componentType"]]
    n = n_map[acc["type"]]
    step = stride or (csz * n)
    out = []
    for i in range(acc["count"]):
        out.append(struct.unpack_from("<" + fmt_c * n, buf, off + i * step))
    return out


def write_accessor_floats(spec, buf, idx, values):
    acc = spec["accessors"][idx]
    assert acc["componentType"] == 5126
    bv = spec["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    n_map = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
    n = n_map[acc["type"]]
    step = bv.get("byteStride", 0) or (4 * n)
    mins = [float("inf")] * n
    maxs = [float("-inf")] * n
    for i, val in enumerate(values):
        struct.pack_into("<" + "f" * n, buf, off + i * step, *val)
        for k in range(n):
            if val[k] < mins[k]:
                mins[k] = val[k]
            if val[k] > maxs[k]:
                maxs[k] = val[k]
    if "min" in acc:
        acc["min"] = mins
    if "max" in acc:
        acc["max"] = maxs


def fixture_skeleton(names_file):
    names = [row.split("\t", 1)[1] for row in names_file.read_text().splitlines()]
    parents = struct.unpack(f"<{len(names)}h", (names_file.parent / "player_parents.bin").read_bytes())
    return names, parents


def raw_model(names_file, pose_file):
    """Model-space bone matrices (REDengine Z-up) of one captured player pose."""
    names, parents = fixture_skeleton(names_file)
    bones = list(struct.iter_unpack("<12f", pose_file.read_bytes()))
    assert len(bones) == len(names)
    model = []
    for data, parent in zip(bones, parents):
        local = mat4_from_pq(data[:3], qnorm(data[4:8]))
        model.append(mat4_mul(model[parent], local) if 0 <= parent < len(model) else local)
    return names, model


def fixture_model(names_file, pose_file):
    """Transport rig_test's identity-mount replay to the tracked arm, as in mount_frame."""
    names, parents = fixture_skeleton(names_file)
    _, model = raw_model(names_file, pose_file)
    _, ref = raw_model(names_file, names_file.parent / "reference_full.bin")
    ref = np.asarray(ref)
    # Rebuild the deployment in the neutral bind pose. The captured controller pose
    # already contains wrist flexion and pronation. Baking them here applies them twice.
    replay = np.asarray(model)
    pose = ref.copy()
    for side, sign in (("Left", 1), ("Right", -1)):
        prefix = side[0].lower() + "_"
        hand = names.index(side + "Hand")
        forearm = names.index(side + "ForeArm")
        axis = pose[hand, :3, 3] - pose[forearm, :3, 3]
        axis /= np.linalg.norm(axis)
        fingers = [ref[names.index(side + "Hand" + digit + "1"), :3, 3] - ref[hand, :3, 3]
                   for digit in ("Index", "Pinky")]
        dorsal = pose[hand, :3, :3] @ ref[hand, :3, :3].T @ (sign * np.cross(*fingers))
        lateral = np.cross(axis, dorsal)
        lateral /= np.linalg.norm(lateral)
        rotation = np.column_stack((lateral, axis, np.cross(lateral, axis)))

        # The port aligns the mechanical index metacarpal, then welds the entire wrist.
        wrist = names.index(prefix + "innerWrist01_JNT")
        index = names.index(prefix + "handIndex01_JNT")
        source = names.index(side + "InHandIndex")
        weld = pose[source] @ np.linalg.inv(replay[index])
        mount = np.eye(4)
        mount[:3, :3] = rotation
        mount[:3, 3] = (weld @ replay[wrist])[:3, 3] - rotation @ replay[wrist, :3, 3]
        transforms = {names.index(prefix + "wristSuspension01_JNT"): mount, wrist: weld}
        for j, parent in enumerate(parents):
            if parent in transforms:
                transforms.setdefault(j, transforms[parent])
            if j in transforms:
                pose[j] = transforms[j] @ replay[j]
        assert np.allclose(pose[index], pose[source], atol=1e-5)
        assert np.allclose(rotation.T @ rotation, np.eye(3), atol=1e-5)
        if pose_file.name == f"{side.lower()}-open-240.bin":
            blade = pose[names.index(prefix + "blade03_JNT")]
            alignment = sign * blade[:3, 0].dot(axis)
            assert alignment > .95, (side, "blade/arm alignment", alignment)
    return names, pose.tolist()


def read_fixture_pose(names_file, pose_file, side=None):
    names, model = fixture_model(names_file, pose_file)
    if side is None:
        return {name: cp_to_gltf_mat4(matrix) for name, matrix in zip(names, model)}
    root = model[names.index(f"{side[0]}_blade03_JNT")]
    inverse = [[root[j][i] for j in range(3)] + [-sum(root[k][i]*root[k][3] for k in range(3))] for i in range(3)]
    inverse.append([0., 0., 0., 1.])
    return {name: cp_to_gltf_mat4(mat4_mul(inverse, matrix)) for name, matrix in zip(names, model)}


def read_glb(source):
    raw = source.read_bytes()
    json_len, json_type = struct.unpack_from("<II", raw, 12)
    if raw[:4] != b"glTF" or json_type != 0x4E4F534A:
        raise ValueError("Unexpected glTF header")
    spec = json.loads(raw[20 : 20 + json_len])
    bin_len, bin_type = struct.unpack_from("<II", raw, 20 + json_len)
    if bin_type != 0x004E4942:
        raise ValueError("Unexpected glTF BIN chunk")
    buf = bytearray(raw[20 + json_len + 8 : 20 + json_len + 8 + bin_len])
    return spec, buf


def write_glb(destination, spec, buf):
    jbytes = json.dumps(spec, separators=(",", ":")).encode("utf-8")
    jbytes += b" " * (-len(jbytes) % 4)
    buf += b"\x00" * (-len(buf) % 4)
    total = 12 + 8 + len(jbytes) + 8 + len(buf)
    destination.write_bytes(
        struct.pack("<4sIII", b"glTF", 2, total, len(jbytes))
        + b"JSON"
        + jbytes
        + struct.pack("<II", len(buf), 0x004E4942)
        + buf
    )


def add_blood_surface(source, rigid, destination, side, skinned):
    spec, buf = read_glb(source)
    sample_spec, sample_buf = read_glb(rigid)
    mesh = deepcopy(spec["meshes"][0])
    primitive = mesh["primitives"][0]
    attrs = primitive["attributes"]
    sample = sample_spec["meshes"][0]["primitives"][0]["attributes"]
    positions = read_accessor(spec, buf, attrs["POSITION"])
    normals = read_accessor(spec, buf, attrs["NORMAL"])
    opened = read_accessor(sample_spec, sample_buf, sample["POSITION"])
    sign = 1 if side == "left" else -1
    coords = [(max(0., min(1., .32 + sign * x * 1.5)), max(0., min(1., .51 + y * 11.))) for x, y, _ in opened]
    shifted = [tuple(v + .0007 * n for v, n in zip(point, normal)) for point, normal in zip(positions, normals)]
    assert len(shifted) == len(coords)
    for attr, values, fields in (("POSITION", shifted, 3), ("TEXCOORD_0", coords, 2)):
        acc = deepcopy(spec["accessors"][attrs[attr]])
        acc["bufferView"] = len(spec["bufferViews"])
        acc["byteOffset"] = 0
        spec["bufferViews"].append({"buffer": 0, "byteOffset": len(buf), "byteLength": 4 * len(values) * fields,
                                    "target": 34962})
        attrs[attr] = len(spec["accessors"])
        spec["accessors"].append(acc)
        buf.extend(bytes(4 * len(values) * fields))
        write_accessor_floats(spec, buf, attrs[attr], values)
    mesh["name"] = "submesh_02_LOD_1"
    node = {"name": mesh["name"], "mesh": len(spec["meshes"])}
    if skinned:
        node["skin"] = 0
    spec["scenes"][spec.get("scene", 0)]["nodes"].append(len(spec["nodes"]))
    spec["nodes"].append(node)
    spec["meshes"].append(mesh)
    spec["buffers"][0]["byteLength"] = len(buf)
    write_glb(destination, spec, buf)


def arm_retarget(opened, closed, side):
    title, prefix = side.title(), side[0] + "_"
    forearm, hand = title + "ForeArm", title + "Hand"
    inverse_binds = {}
    for resource in (opened, closed):
        root = resource["Data"]["RootChunk"]
        for bone, mat in zip(root["boneNames"], root["boneRigMatrices"], strict=True):
            inverse_binds[bone["$value"]] = cp_to_gltf_mat4([[mat[col][row] for col in "XYZW"] for row in "XYZW"])
    closed_names = {b["$value"] for b in closed["Data"]["RootChunk"]["boneNames"]}
    manual = {"elbowRealSkinn02": forearm, "innerWrist01": hand, "wristRealSkinn01": hand,
              "handPinky01_botMuscle": prefix + "pinkyBase_A_bot_mscl_JNT",
              "handThumb01_sideMuscle": prefix + "thumb_side_mscl_JNT",
              "handThumb01_botMuscle": prefix + "thumb_thumb_A_bot_mscl_JNT",
              "handThumb01_topMuscle": prefix + "thumb_thumb_A_top_mscl_JNT"}
    manual.update({f"forearmTwist0{i+1}": f"{prefix}Wrist_{i}_JNT" for i in range(3)})
    for joint in ("bladeLeftRealSkinn", "bladeRightRealSkinn", "wristSuspensionRealSkinn"):
        for i in (1, 2):
            manual[f"{joint}0{i}"] = prefix + "Wrist_2_JNT"
    digits = {"Index": "ind", "Middle": "mid", "Ring": "ring", "Pinky": "pinky"}
    mapping = {}
    for bone in opened["Data"]["RootChunk"]["boneNames"]:
        name = bone["$value"]
        if name in closed_names or name in (title + "Arm", prefix + "SHL_0_JNT"):
            mapping[name] = name
            continue
        key = name[len(prefix):-4]
        driver = manual.get(key)
        if not driver:
            digit, segment, muscle = re.fullmatch(r"hand(Thumb|Index|Middle|Ring|Pinky)0([1-4])(?:_knuckle(Top|Bot)Muscle)?", key).groups()
            segment = int(segment) - 1
            if muscle:
                knuckle = "_knuckle_B" if segment == 2 else "_knuckle"
                driver = f"{prefix}{digits[digit]}{knuckle}_{muscle.lower()}_mscl_JNT"
            else:
                driver = f"{hand}{digit}{segment}" if segment else f"{title}InHand{digit}"
        assert driver in closed_names, (name, driver)
        mapping[name] = driver
    return {"mapping": mapping, "inverse_bind": {n: inverse_binds[n] for n in dict.fromkeys(mapping.values())}}


def skin_poses(names, mapping, side, inverse_binds, target_binds, remap, before, after):
    """Keep the original hand alignment. Only the six articulated panel bones deploy."""
    anatomical = [i for i, name in enumerate(names) if re.fullmatch(r"[lr]_hand(Thumb|Index|Middle|Ring|Pinky)0[1-4]_JNT", name)]
    source_hand = np.linalg.inv(inverse_binds[anatomical])[:, :3, 3]
    target_hand = np.linalg.inv(target_binds[remap[anatomical]])[:, :3, 3]
    center, target_center = source_hand.mean(0), target_hand.mean(0)
    u, _, vh = np.linalg.svd((source_hand - center).T @ (target_hand - target_center))
    if np.linalg.det(u @ vh) < 0:
        u[:, -1] *= -1
    rotation = u @ vh
    align = np.eye(4)
    align[:3, :3] = rotation.T
    align[:3, 3] = target_center - center @ rotation
    assert np.max(np.linalg.norm(source_hand @ rotation + align[:3, 3] - target_hand, axis=1)) < .00001
    driven = np.array(["RealSkinn" in n and ("blade" in n or "Suspension" in n) for n in names])
    hand_prefixes = (side.title() + "Hand", side.title() + "InHand")
    hand = np.array([mapping[name].startswith(hand_prefixes) or ("hand" in name and "Muscle" in name)
                     for name in names])
    assert driven.sum() == 6
    for i, original in enumerate(before):
        corrections = after[i][remap].copy()
        corrections[hand] = corrections[hand] @ align
        corrections[driven] = original[driven]
        before[i] = corrections


def deskin_blade_glb(source: Path, destination: Path, side: str):
    """Bake the 3-joint deployed Mantis blade into rigid blade03_JNT space (glTF Y-up)."""
    spec, buf = read_glb(source)
    skin = spec["skins"][0]
    ibms = [mat4_from_colmajor(m) for m in read_accessor(spec, buf, skin["inverseBindMatrices"])]

    # Relative open transforms in REDengine blade03_JNT space -> converted to glTF Y-up.
    p3, q3 = OPEN_JOINTS[side][1]
    q3_inv = qconj(q3)
    rel_mats_gltf = []
    for pj, qj in OPEN_JOINTS[side]:
        dp = (pj[0] - p3[0], pj[1] - p3[1], pj[2] - p3[2])
        rel_p = qrot(q3_inv, dp)
        rel_q = qnorm(qmul(q3_inv, qj))
        # In REDengine blade03 space, blade03 itself is identity.
        rel_mats_gltf.append(cp_to_gltf_mat4(mat4_from_pq(rel_p, rel_q)))

    # Skinning matrix per joint: M_j = T_rel_open(j)_gltf * IBM_j
    joint_mats = [mat4_mul(pose, inverse) for pose, inverse in zip(rel_mats_gltf, ibms, strict=True)]
    retained_meshes = []

    for mesh in spec["meshes"]:
        for prim in mesh["primitives"]:
            attrs = prim["attributes"]
            positions = read_accessor(spec, buf, attrs["POSITION"])
            joints = read_accessor(spec, buf, attrs["JOINTS_0"])
            weights = read_accessor(spec, buf, attrs["WEIGHTS_0"])
            if "JOINTS_1" in attrs:
                joints = [a + b for a, b in zip(joints, read_accessor(spec, buf, attrs["JOINTS_1"]), strict=True)]
                weights = [a + b for a, b in zip(weights, read_accessor(spec, buf, attrs["WEIGHTS_1"]), strict=True)]
            normals = read_accessor(spec, buf, attrs["NORMAL"]) if "NORMAL" in attrs else None
            tangents = read_accessor(spec, buf, attrs["TANGENT"]) if "TANGENT" in attrs else None

            new_pos = []
            new_nrm = [] if normals is not None else None
            new_tan = [] if tangents is not None else None

            for i, v in enumerate(positions):
                jv = joints[i]
                wv = weights[i]
                wsum = sum(wv)
                if wsum <= 1e-6:
                    bm = joint_mats[1]
                else:
                    bm = [[0.0] * 4 for _ in range(4)]
                    for k in range(len(jv)):
                        w = wv[k] / wsum
                        if w == 0.0:
                            continue
                        jm = joint_mats[jv[k]]
                        for r in range(4):
                            for c in range(4):
                                bm[r][c] += w * jm[r][c]
                pt = mat4_apply_pt(bm, v)
                if normals is not None:
                    nx, ny, nz = mat4_apply_dir(bm, normals[i])
                    nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
                    new_nrm.append((nx / nl, ny / nl, nz / nl))
                new_pos.append(pt)
                if tangents is not None:
                    tx, ty, tz = mat4_apply_dir(bm, tangents[i][:3])
                    tl = math.sqrt(tx * tx + ty * ty + tz * tz) or 1.0
                    new_tan.append((tx / tl, ty / tl, tz / tl, tangents[i][3]))

            write_accessor_floats(spec, buf, attrs["POSITION"], new_pos)
            if normals is not None:
                write_accessor_floats(spec, buf, attrs["NORMAL"], new_nrm)
            if tangents is not None:
                write_accessor_floats(spec, buf, attrs["TANGENT"], new_tan)

            attrs.pop("JOINTS_0", None)
            attrs.pop("WEIGHTS_0", None)
            attrs.pop("JOINTS_1", None)
            attrs.pop("WEIGHTS_1", None)
            retained_meshes.append(mesh)

    remap = {i: retained_meshes.index(m) for i, m in enumerate(spec["meshes"]) if m in retained_meshes}
    mesh_nodes = [n for n in spec["nodes"] if "mesh" in n and n["mesh"] in remap]
    for n in mesh_nodes:
        n["mesh"] = remap[n["mesh"]]
        n.pop("skin", None)
        n.pop("translation", None)
        n.pop("rotation", None)
        n.pop("scale", None)
        n.pop("matrix", None)
    spec.pop("skins", None)
    spec["nodes"] = mesh_nodes
    spec["scenes"] = [{"nodes": list(range(len(mesh_nodes)))}]
    spec["scene"] = 0

    write_glb(destination, spec, buf)
    return list(remap)


def set_material_value(material, name, value_type, value):
    for existing in material["values"]:
        if name in existing:
            existing.update({"$type": value_type, name: value})
            return
    material["values"].append({"$type": value_type, name: value})


def color_blood_mesh(doc):
    root = doc["Data"]["RootChunk"]
    instance = root["preloadLocalMaterialInstances"][0]["Data"]
    assert instance["baseMaterial"]["DepotPath"]["$value"] == "engine\\materials\\metal_base.remt"
    for name in ("BaseColor",):
        set_material_value(instance, name, "rRef:ITexture", {"DepotPath": respath("engine\\textures\\small_white.xbm"), "Flags": "Default"})
    set_material_value(instance, "BaseColorScale", "Vector4",
                       {"$type": "Vector4", "X": .15, "Y": .009, "Z": .012, "W": 1})
    set_material_value(instance, "MetalnessScale", "Float", 0.)
    set_material_value(instance, "RoughnessBias", "Float", .52)
    return doc


def smoothstep(start, end, value):
    weight = np.clip((value - start) / (end - start), 0., 1.)
    return weight * weight * (3. - 2. * weight)


def build_heat_mask(rigid_glb, stock_map, destination):
    spec, buf = read_glb(rigid_glb)
    metal = spec["meshes"][0]["primitives"][0]
    attrs = metal["attributes"]
    uv = np.array(read_accessor(spec, buf, attrs["TEXCOORD_0"]))
    x = np.array(read_accessor(spec, buf, attrs["POSITION"]))[:, 0]
    along = np.clip((x - x.min()) / (x.max() - x.min()), 0., 1.)
    triangles = np.array(read_accessor(spec, buf, metal["indices"])).reshape(-1, 3)
    size = 1024
    dist = np.full((size, size), -1., dtype=np.float32)
    assert 0. < uv.min() and uv.max() < 1.
    for tri in triangles:
        (ax, ay), (bx, by), (cx, cy) = uv[tri] * size
        det = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if abs(det) < 1e-8:
            continue
        x0, y0 = np.floor((min(ax, bx, cx), min(ay, by, cy))).astype(int)
        x1, y1 = np.ceil((max(ax, bx, cx), max(ay, by, cy))).astype(int)
        ygrid, xgrid = np.ogrid[y0:y1, x0:x1]
        u = ((xgrid + .5 - ax) * (cy - ay) - (ygrid + .5 - ay) * (cx - ax)) / det
        v = ((bx - ax) * (ygrid + .5 - ay) - (by - ay) * (xgrid + .5 - ax)) / det
        active = (u >= 0.) & (v >= 0.) & (u + v <= 1.)
        a, b, c = along[tri]
        pixels = dist[y0:y1, x0:x1]
        np.maximum(pixels, np.where(active, a + u * (b - a) + v * (c - a), -1.), out=pixels)
    stock = np.asarray(Image.open(stock_map).convert("RGB").resize((size, size), Image.Resampling.BILINEAR))
    height = .36 + .64 * smoothstep(.16, .98, dist)
    red = np.maximum(stock[..., 0] / 255. * height, .20 * height)
    red = np.maximum(np.minimum(red, .78 + .22 * smoothstep(.86, .995, dist)), smoothstep(.84, .995, dist))
    assert np.count_nonzero(red > .8) < np.count_nonzero(dist >= 0.) * .30
    assert np.max(red[(dist >= 0.) & (dist < .82)]) < .85 and np.max(red) > .9
    rgb = np.stack((red, np.zeros_like(red), np.zeros_like(red)), axis=-1)
    image = Image.fromarray(np.uint8(np.where(dist[..., None] >= 0., rgb, 0.) * 255.))
    padding = Image.fromarray(np.uint8(dist >= 0.) * 255)
    Image.composite(image, image.filter(ImageFilter.MaxFilter(7)), padding).save(destination)


def with_blade_appearances(doc):
    root = doc["Data"]["RootChunk"]
    buffer = root["localMaterialBuffer"]
    names = {m["name"]["$value"]: m["index"] for m in root["materialEntries"]}
    source_appearances = list(root["appearances"])
    next_handle = max(int(entry["HandleId"]) for entry in (*source_appearances, root["renderResourceBlob"])) + 1
    donor = next(a["Data"] for a in source_appearances if a["Data"]["name"]["$value"] == "thermal")
    thermal = buffer["materials"][names[donor["chunkMaterials"][0]["$value"]]]
    assert thermal["baseMaterial"]["DepotPath"] == respath(HEAT_SHADER)
    stains = blood_decal(buffer["materials"][names["Red_low"]])

    def add_material(name, material):
        root["materialEntries"].append({"$type": "CMeshMaterialEntry", "index": len(buffer["materials"]),
                                         "isLocalInstance": 1, "name": cname(name)})
        buffer["materials"].append(material)
        buffer["rawDataHeaders"].append({"$type": "meshLocalMaterialHeader", "offset": 0, "size": 0})

    add_material("pco_blood_on", stains)
    blank = deepcopy(stains)
    for prop in ("DiffuseAlpha", "NormalAlpha", "RoughnessMetalnessAlpha"):
        set_material_value(blank, prop, "Float", 0.)
    add_material("pco_blood_off", blank)

    def add_appearance(template, name, material, stained):
        nonlocal next_handle
        look = deepcopy(template)
        look["HandleId"] = str(next_handle)
        next_handle += 1
        look["Data"]["name"] = cname(name)
        look["Data"]["chunkMaterials"] = [cname(material), template["Data"]["chunkMaterials"][1],
                                           cname("pco_blood_on" if stained else "pco_blood_off")]
        root["appearances"].append(look)

    for entry in source_appearances:
        cold = entry["Data"]
        variant = cold["name"]["$value"]
        metal = cold["chunkMaterials"][0]["$value"]
        cold["chunkMaterials"].append(cname("pco_blood_off"))
        add_appearance(entry, f"pco_blood_{variant}", metal, True)
        if variant not in HEAT_APPEARANCES:
            continue
        base = buffer["materials"][names[metal]]
        for stage in range(1, HEAT_LEVELS + 1):
            name = f"pco_heat_{variant}_{stage}"
            mat = deepcopy(thermal)
            for binding in ("GlobalNormal", "MultilayerMask", "MultilayerSetup"):
                replacement = next(deepcopy(v) for v in base["values"] if binding in v)
                mat["values"] = [v for v in mat["values"] if binding not in v]
                mat["values"].append(replacement)
            level = stage / HEAT_LEVELS
            set_material_value(mat, "Temperature", "Float", 18. * level)
            if level < 1:
                peak = next((v["Emissive"] for v in thermal["values"] if "Emissive" in v), 2.)
                set_material_value(mat, "Emissive", "Float", peak * (.40 + .60 * level))
            set_material_value(mat, "DamageTypeRGBMask", "rRef:ITexture",
                               {"DepotPath": respath(HEAT_MASK), "Flags": "Default"})
            add_material(name, mat)
            add_appearance(entry, name, name, False)
            add_appearance(entry, name + "_blood", name, True)
    return doc


def make_world_visual(template, mesh_path, scale=(1., 1., 1.), mask=None, appearance="default"):
    doc = deepcopy(template)
    root = doc["Data"]["RootChunk"]
    package = root["compiledData"]["Data"]
    entity, *components = package["Chunks"]
    assert entity["$type"] == "entEntity"
    component = next(c for c in components if c["$type"] == "entMeshComponent")
    component["mesh"]["DepotPath"] = respath(mesh_path)
    component["meshAppearance"] = cname(appearance)
    component["name"] = cname("pco_mantis_visual")
    component["visualScale"].update(zip(("X", "Y", "Z"), scale))
    if mask is not None:
        component["chunkMask"] = str(mask)
    component["isEnabled"] = 1
    component["parentTransform"] = None
    component["renderingPlane"] = "RPl_Scene"
    package["Chunks"] = [entity, component]
    package["CruidDict"] = {"0": "0", "1": component["id"]}
    root["components"] = [deepcopy(component)]
    root["resolvedDependencies"] = [{"DepotPath": respath(mesh_path), "Flags": "Default"}]
    return doc


def thermal_material_spawner(edge_doc):
    root = edge_doc["Data"]["RootChunk"]
    app = root["appearances"][0]["Data"]
    for c in app["compiledData"]["Data"]["Chunks"]:
        for fx in c.get("effectDescs", []):
            entry = fx.get("Data", {})
            if entry.get("effect", {}).get("DepotPath", {}).get("$value", "").endswith(STOCK_THERMAL_FX):
                return deepcopy(c), deepcopy(entry)
    raise ValueError("Material effect descriptor not found on the stock Mantis blades")


def friction_descriptor(donor, handle, event_name, target):
    fx = deepcopy(donor)
    fx["effectName"] = cname(event_name)
    fx["id"] = str(int.from_bytes(hashlib.sha256(event_name.encode()).digest()[:8], "little"))
    fx["effect"]["DepotPath"] = respath(FRICTION_FX)
    bindings = fx["compiledEffectInfo"]
    bindings["componentNames"] = [cname(target)]
    for event in bindings["eventsSortedByRUID"]:
        assert event["componentIndexMask"] == "3" and event["placementIndexMask"] == "0"
        event["componentIndexMask"] = "1"
    return {"HandleId": str(handle), "Data": fx}


def bind_native_friction(edge_doc, donor):
    fx_ref = {"DepotPath": respath(FRICTION_FX), "Flags": "Default"}
    for row in edge_doc["Data"]["RootChunk"]["appearances"]:
        app = row["Data"]
        effect = next(c for c in app["compiledData"]["Data"]["Chunks"] if c.get("effectDescs"))
        summaries = [c for c in app["components"] if c["name"] == effect["name"]]
        assert len(summaries) == 1
        look = app["name"]["$value"]
        for side in SIDES:
            handle = 5000 + int(hashlib.sha256((look + side).encode()).hexdigest()[:8], 16)
            name, target = f"pco_friction_{side}", f"a0_003_wa__mantisblade_{side}_blade"
            effect["effectDescs"].append(friction_descriptor(donor, handle, name, target))
            summaries[0]["effectDescs"].append({"HandleRefId": str(handle)})
        if fx_ref not in app["resolvedDependencies"]:
            app["resolvedDependencies"].append(fx_ref)
    return edge_doc


def bind_hybrid_friction(doc, spawner, donor):
    root = doc["Data"]["RootChunk"]
    package = root["compiledData"]["Data"]
    fx = deepcopy(spawner)
    fx["name"] = cname("pco_mantis_friction_fx")
    fx["id"] = "13082514559701768414"
    fx["effectDescs"] = [friction_descriptor(donor, 8000, "pco_friction_blade", "pco_mantis_visual")]
    package["Chunks"].append(fx)
    package["CruidDict"]["2"] = fx["id"]
    summary = deepcopy(fx)
    summary["effectDescs"] = [{"HandleRefId": "8000"}]
    root["components"].append(summary)
    root["resolvedDependencies"].append({"DepotPath": respath(FRICTION_FX), "Flags": "Default"})
    return doc


def make_friction_material_effect(doc):
    effect = doc["Data"]["RootChunk"]
    tracks = [e["Data"] for e in effect["events"] if e["Data"]["$type"] == "effectTrackItemMaterialParameter"]
    assert len(tracks) == 2 and not doc["Data"]["EmbeddedFiles"]
    track = next(t for t in tracks if t["customParameter0"]["evaluator"])
    heat = track["customParameter0"]
    curves = heat["evaluator"]["Data"]["curves"]
    curves["InterpolationType"] = "Linear"
    curves["Elements"] = [{"Point": 0., "Value": 0.}, {"Point": 1., "Value": 1.}]
    heat["inputParameterOverride"] = cname("heatValue")
    effect["inputParameterNames"] = [cname("heatValue")]
    return doc


def make_open_arm_patch(template, body):
    """Two persistent skinned components per side. The selected chunks carry the pose."""
    root = template["Data"]["RootChunk"]
    package = root["compiledData"]["Data"]
    refs, poses = [], []
    handle = 10
    for side, arm in zip(SIDES, package["Chunks"][1:], strict=True):
        assert arm["$type"] == "entSkinnedMeshComponent" and arm["chunkMask"] == "0"
        ref = {"DepotPath": respath(f"pco_vr\\mantis\\hybrid_skin_{body}_{side}.mesh"), "Flags": "Default"}
        arm["mesh"] = ref
        arm["name"] = cname(f"pco_mantis_hybrid_skin_{side}")
        arm["id"] = str(int.from_bytes(hashlib.sha256((body + side + "open_skin").encode()).digest()[:8], "little"))
        refs.append(ref)
        for part in BONE_PARTS:
            mesh = {"DepotPath": respath(f"pco_vr\\mantis\\hybrid_bone_{part}_{side}.mesh"), "Flags": "Default"}
            refs.append(mesh)
            tag = f"pco_mantis_hybrid_{part}_{side}"
            comp = deepcopy(arm)
            comp["mesh"] = deepcopy(mesh)
            comp["name"] = cname(tag)
            comp["id"] = str(int.from_bytes(hashlib.sha256((body + tag).encode()).digest()[:8], "little"))
            comp["chunkMask"] = "0"
            comp["isEnabled"] = 1
            comp["meshAppearance"] = cname("default")
            for binding in ("parentTransform", "skinning"):
                comp[binding]["HandleId"] = str(handle)
                handle += 1
            poses.append(comp)
    package["Chunks"] += poses
    package["CruidDict"] = {str(i): c.get("id", "0") for i, c in enumerate(package["Chunks"])}
    root["components"] = deepcopy(package["Chunks"][1:])
    root["resolvedDependencies"] = refs
    return template


def blood_decal(template):
    mat = deepcopy(template)
    assert mat["baseMaterial"]["DepotPath"]["$value"] == "base\\materials\\mesh_decal.mt"
    for key, path in (("DiffuseTexture", BLOOD_TEXTURE),
                      ("NormalTexture", BLOOD_TEXTURE.replace("_d.xbm", "_n.xbm")),
                      ("RoughnessTexture", BLOOD_TEXTURE.replace("_d.xbm", "_r.xbm"))):
        set_material_value(mat, key, "rRef:ITexture", {"DepotPath": respath(path), "Flags": "Default"})
    set_material_value(mat, "DiffuseColor", "Color", {"$type": "Color", "Alpha": 255, "Red": 172, "Green": 78, "Blue": 70})
    set_material_value(mat, "DiffuseAlpha", "Float", 1.)
    set_material_value(mat, "RoughnessMetalnessAlpha", "Float", .45)
    return mat


def make_blood_drop_particle(doc):
    root = doc["Data"]["RootChunk"]
    emitter, = [item["Data"] for item in root["emitters"]]
    blob = emitter["renderResourceBlob"]["Data"]
    cooked = blob["header"]["emitterInfo"]
    assert emitter["particleDrawer"]["Data"]["$type"] == "CParticleDrawerBillboard"
    # This vanilla environmental emitter is already a finite burst of round drops.
    emitter["maxParticles"] = cooked["maxParticles"] = 1
    for lod in (*emitter["lods"], *cooked["lods"]):
        burst, = lod["burstList"]
        assert burst["spawnCount"] == 4 and burst["repeatTime"] == 0.
        burst["spawnCount"] = 1
    return doc


def make_blood_drop_effect(effect_doc):
    effect = effect_doc["Data"]
    root = effect["RootChunk"]
    track, = [item["Data"] for item in root["events"]]
    assert track["$type"] == "effectTrackItemParticles" and not root["effectLoops"]
    track["particleSystem"] = {"DepotPath": respath(BLOOD_DROP_PARTICLE), "Flags": "Default"}
    track["size"]["evaluator"]["Data"]["value"] = .50
    track["timeDuration"] = root["length"] = .65
    effect["EmbeddedFiles"] = []
    return effect_doc


def make_blood_flick_particle(doc):
    root = doc["Data"]["RootChunk"]
    entry, = [e for e in root["emitters"] if e["Data"]["editorName"] == "drops_core_long"]
    root["emitters"] = [entry]
    emitter = entry["Data"]
    blob = emitter["renderResourceBlob"]["Data"]
    cooked = blob["header"]["emitterInfo"]
    emitter["maxParticles"] = cooked["maxParticles"] = 4
    burst = {"burstTime": 0., "repeatTime": 0., "spawnCount": 4, "spawnTimeRange": 0.}
    for lod in emitter["lods"]:
        lod["birthRate"] = {"HandleRefId": "-1"}
        lod["burstList"] = [{"$type": "ParticleBurst", **burst, "spawnTimeRange": .025}]
    for lod in cooked["lods"]:
        lod["birthRate"] = []
        lod["burstList"] = [{"$type": "rendParticleBurst", **burst, "spawnTimeRange": .025}]
    return doc


def make_blood_flick_effect(doc):
    doc = make_blood_drop_effect(doc)
    root = doc["Data"]["RootChunk"]
    event = root["events"][0]["Data"]
    event["particleSystem"]["DepotPath"] = respath(BLOOD_FLICK_PARTICLE)
    event["size"]["evaluator"]["Data"]["value"] = .86
    event["timeDuration"] = root["length"] = .45
    return doc


def make_blood_trail_decal(doc):
    event, = [e["Data"] for e in doc["Data"]["RootChunk"]["events"]]
    assert event["$type"] == "effectTrackItemDecal"
    event["additionalRotation"] = event["randomAtlasing"] = 0
    event["atlasFrameStart"] = event["atlasFrameEnd"] = 0
    event["scale"]["Data"]["value"].update(X=.16, Y=.51, Z=.20)
    return doc


def make_flip_camera(template, donor):
    # ArchiveXL adds this secondary, initially inactive camera to the player.
    doc = deepcopy(template)
    root = doc["Data"]["RootChunk"]
    package = root["compiledData"]["Data"]
    entity = package["Chunks"][0]
    camera, = [c for c in donor["Data"]["RootChunk"]["compiledData"]["Data"]["Chunks"]
               if c["$type"] == "gameCameraComponent"]
    assert entity["$type"] == "entEntity" and not camera["parentTransform"]
    ident = int.from_bytes(hashlib.sha256(b"pco_flip_camera").digest()[:8], "little")
    camera.update(name=cname("pco_flip_camera"), motionBlurScale=0, id=str(ident))
    package["Chunks"] = [entity, camera]
    package["CruidDict"] = {"0": "0", "1": camera["id"]}
    root.update(components=[deepcopy(camera)], resolvedDependencies=[])
    return doc


WOUND_SIZES = {"slash": (.054, .224), "slash_short": (.038, .121),
               "thrust": (.043, .072), "thrust_short": (.032, .052)}


def wound_maps(kind):
    """Linear albedo/coverage, tangent normals and roughness from one continuous surface."""
    slash = kind.startswith("slash")
    rows = 512 if slash else 256
    v, u = np.mgrid[-1:1:complex(rows), -1:1:256j]
    rng = np.random.default_rng(140 + list(WOUND_SIZES).index(kind))
    def noise(n):
        return np.interp(v, np.linspace(-1, 1, n), rng.uniform(-1, 1, n))
    # A slightly curved, tapered cut with uneven lips. No disconnected droplets.
    taper = np.maximum(0., 1. - (v / .92)**2)
    mid = (.13 if slash else .07)*np.sin(3*v) + .038*noise(10) + .014*noise(52)
    width = (.19 if slash else .36)*taper**(.92 if slash else .64)*(1+.12*noise(16)+.06*noise(70))
    # Asymmetric edges and fine changes in depth along the stroke, shared by all maps.
    left = u < mid
    width *= 1 + np.where(left, .12*noise(36), .10*noise(49))
    dist = np.abs(u-mid) - width
    grain = rng.normal(0, .04, u.shape)
    core = 1 - smoothstep(-.075, .018, dist)
    rim = np.exp(-((dist+.018)/(.088 if slash else .115))**2)
    film = np.exp(-np.maximum(0., dist)/(.08+.024*noise(18)))
    alpha = np.maximum(core, smoothstep(.10,.025,dist)*.68 + film*.32)*smoothstep(0, .14, taper)
    alpha[alpha < .024] = 0
    # Keep a readable edge in stereo on dark fabrics without enlarging the
    # alpha silhouette or washing out the central crease.
    red = ((.07 + .075*film)*(1-.88*core) + .225*rim)*(1+grain+.12*noise(48))
    # Preserve a dark centre even under grazing lights. Desaturate just the broken lip.
    lip = rim * (.64+.24*noise(75)+.10*noise(11))
    crease = 1-smoothstep(.03, .14, np.abs(u-mid))
    red *= 1-.52*crease
    rgba = np.stack((red+.058*lip, red*.048+.030*lip, red*.033+.020*lip, alpha), -1)
    height = (lip*.55 - core*(.88+.20*crease+.10*noise(25)))*taper**.55
    # PNG rows are reversed on import. The normal points up the outside wall.
    gy, gx = np.gradient(height, (2.1 if slash else 1.), 1.)
    normal = np.stack((-gx*5., gy*5., np.ones_like(gx)), -1)
    normal /= np.linalg.norm(normal, axis=-1, keepdims=True)
    rough = np.clip(.58-.22*film-.20*lip+.12*crease+.025*noise(60), .16, .60)
    return {"d": rgba, "n": .5+.5*normal, "r": np.repeat(rough[..., None], 3, axis=2)}


def wound_material(template, kind, dynamic):
    doc = deepcopy(template)
    shader = r"engine\materials\metal_base.remt" if dynamic else r"base\materials\decal_normal_roughness_metalness.mt"
    mat = {"$type": "CMaterialInstance", "audioTag": cname("None"), "cookingPlatform": "PLATFORM_PC",
           "enableMask": 0, "metadata": None, "resourceVersion": 4,
           "baseMaterial": {"DepotPath": respath(shader), "Flags": "Default"}, "values": []}
    doc["Data"].update(RootChunk=mat, EmbeddedFiles=[])
    channels = ("BaseColor", "Normal", "Roughness") if dynamic else ("DiffuseTexture", "NormalTexture", "RoughnessTexture")
    for name, suffix in zip(channels, "dnr", strict=True):
        path = f"pco_vr\\mantis\\wound_{kind}_{suffix}.xbm"
        set_material_value(mat, name, "rRef:ITexture", {"DepotPath": respath(path), "Flags": "Default"})
    if not dynamic:
        set_material_value(mat, "MetalnessTexture", "rRef:ITexture",
                           {"DepotPath": respath(r"engine\textures\editor\black.xbm"), "Flags": "Default"})
    return doc


def make_wound_decal(doc, kind):
    """Character-only projection with native albedo, alpha, normal and fade."""
    root = doc["Data"]["RootChunk"]
    track, = [e for e in root["events"] if e["Data"]["$type"] == "effectTrackItemDecal"]
    event = track["Data"]
    assert event["isAttached"] and event["surfaceType"] == "ROT_Character"
    assert event["decalRenderMode"] == "DRM_ObjectType"
    # Keep both the character projection and one native dynamic track for the skinned surface.
    dynamic, = [e for e in root["events"] if e["Data"]["$type"] == "effectTrackItemDynamicDecal"
                and e["Data"]["material"]["DepotPath"]["$value"].endswith(
                    "05_dynamic.mi" if kind.startswith("slash") else "01_dynamic.mi")]
    width, length = WOUND_SIZES[kind]
    for item, name in ((event, "surface"), (dynamic["Data"], "dynamic")):
        item["material"]["DepotPath"] = respath(f"pco_vr\\mantis\\wound_{kind}_{name}.mi")
        item.update(additionalRotation=0, randomRotation=0)
    event["scale"]["Data"]["value"].update(X=width, Y=length, Z=.32 if kind.endswith("_short") else .38)
    event.update(normalThreshold=41, randomRotation=0, fadeInTime=.015, fadeOutTime=1.0,
                 timeBegin=0, timeDuration=16)
    dynamic["Data"].update(width=width, height=length, timeBegin=0, timeDuration=16,
                           fadeInTime=.015, fadeOutTime=1.0)
    root.update(length=16, events=[track, dynamic], effectLoops=[])
    group = root["trackRoot"]["Data"]
    ids = {track["HandleId"], dynamic["HandleId"]}
    group["tracks"] = [t for t in group["tracks"] if t["Data"]["items"][0]["HandleRefId"] in ids]
    assert len(group["tracks"]) == 2
    return doc


def make_blood_drop_mark(doc):
    root = doc["Data"]["RootChunk"]
    track = root["events"][0]
    event = track["Data"]
    assert event["$type"] == "effectTrackItemDecal" and not root["effectLoops"]
    scale = event["scale"]["Data"]["value"]
    assert .79 < scale["X"] < .81 and .79 < scale["Y"] < .81
    scale.update(X=.046, Y=.039)
    root["events"] = [track]
    group = root["trackRoot"]["Data"]
    group["tracks"] = [
        row for row in group["tracks"]
        if any(item.get("HandleRefId") == track["HandleId"] for item in row["Data"]["items"])
    ]
    assert len(group["tracks"]) == 1
    return doc


def make_slot(slot_name, bone_name):
    return {
        "$type": "entSlot",
        "boneName": cname(bone_name),
        "relativePosition": {"$type": "Vector3", "X": 0, "Y": 0, "Z": 0},
        "relativeRotation": {"$type": "Quaternion", "i": 0, "j": 0, "k": 0, "r": 1},
        "slotName": cname(slot_name),
    }


def make_binding(handle_id, bind_name, slot_name="None"):
    return {
        "HandleId": str(handle_id),
        "Data": {
            "$type": "entHardTransformBinding",
            "bindName": cname(bind_name),
            "enabled": 1,
            "enableMask": {
                "$type": "entTagMask",
                "excludedTags": {"$type": "redTagList", "tags": [cname("NoBinding")]},
                "hardTags": {"$type": "redTagList", "tags": []},
                "softTags": {"$type": "redTagList", "tags": []},
            },
            "slotName": cname(slot_name),
        },
    }


def make_hybrid_ent_patch(template_donor, body):
    """Build the per-body ArchiveXL arm slots patch."""
    doc = deepcopy(template_donor)
    r = doc["Data"]["RootChunk"]
    encoded = r["compiledData"]["Data"]
    base_ent = deepcopy(encoded["Chunks"][0])
    assert base_ent["$type"] == "entEntity"

    def stable_id(tag):
        return str(int.from_bytes(hashlib.sha256((body + tag).encode()).digest()[:8], "little"))

    zero_transform = {
        "$type": "WorldTransform",
        "Orientation": {"$type": "Quaternion", "i": 0, "j": 0, "k": 0, "r": 1},
        "Position": {
            "$type": "WorldPosition",
            "x": {"$type": "FixedPoint", "Bits": 0},
            "y": {"$type": "FixedPoint", "Bits": 0},
            "z": {"$type": "FixedPoint", "Bits": 0},
        },
    }

    slot_comp = {
        "$type": "entSlotComponent",
        "fallbackSlots": [],
        "id": stable_id("pco_mantis_hybrid_slots"),
        "isReplicable": 0,
        "localTransform": deepcopy(zero_transform),
        "name": cname("pco_mantis_hybrid_slots"),
        "parentTransform": make_binding(10, "root", "None"),
        "slots": [
            make_slot("hybrid_arm_left", "LeftArm"),
            make_slot("hybrid_forearm_left", "LeftForeArm"),
            make_slot("hybrid_twist_left", "l_Wrist_2_JNT"),
            make_slot("hybrid_arm_right", "RightArm"),
            make_slot("hybrid_forearm_right", "RightForeArm"),
            make_slot("hybrid_twist_right", "r_Wrist_2_JNT"),
        ],
    }

    all_comps = [slot_comp]
    encoded["Chunks"] = [base_ent, *all_comps]
    encoded["CruidDict"] = {str(i): c.get("id", "0") for i, c in enumerate(encoded["Chunks"])}
    r["components"] = deepcopy(all_comps)
    r["entity"] = {"HandleId": "20", "Data": {"$type": "entEntity"}}
    r["resolvedDependencies"] = []
    r["inplaceResources"] = []
    return doc


def make_wall_smoke(doc):
    effect = doc["Data"]
    root = effect["RootChunk"]
    particle_track = next(e for e in root["events"] if
                          e["Data"].get("particleSystem", {}).get("DepotPath", {}).get("$value", "").endswith("idle_thermal.particle"))
    particle_path = particle_track["Data"]["particleSystem"]["DepotPath"]
    assert particle_track["Data"]["particleSystem"]["Flags"] == "Embedded"
    root["events"] = [e for e in root["events"] if e is particle_track or e["Data"]["$type"] == "effectTrackItemLoopMarker"]
    handles = {e["HandleId"] for e in root["events"]}
    tracks = root["trackRoot"]["Data"]["tracks"]
    root["trackRoot"]["Data"]["tracks"] = [
        track for track in tracks if any(item.get("HandleRefId") in handles for item in track["Data"]["items"])
    ]
    effect["EmbeddedFiles"] = [item for item in effect["EmbeddedFiles"] if item["FileName"] == particle_path]
    assert len(effect["EmbeddedFiles"]) == 1
    return doc


def accessor_array(spec, buf, idx):
    acc = spec["accessors"][idx]
    view = spec["bufferViews"][acc["bufferView"]]
    dtype = np.dtype(GLTF_DTYPES[acc["componentType"]])
    width = GLTF_WIDTHS[acc["type"]]
    stride = view.get("byteStride") or dtype.itemsize * width
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    return np.ndarray((acc["count"], width), dtype=dtype, buffer=buf, offset=start,
                      strides=(stride, dtype.itemsize)).copy()


class GlbWriter:
    def __init__(self):
        self.spec = {"asset": {"version": "2.0", "generator": "PCO Mantis hybrid bone baker"},
                     "buffers": [{}], "bufferViews": [], "accessors": [], "materials": [{"name": "Default"}],
                     "meshes": [], "nodes": [], "skins": [], "scenes": [{"nodes": []}], "scene": 0}
        self.buf = bytearray()

    def accessor(self, values, kind, component, target=None, normalized=False, bounds=False):
        values = np.ascontiguousarray(values, dtype=np.dtype(GLTF_DTYPES[component]))
        self.buf += b"\x00" * (-len(self.buf) % 4)
        view = {"buffer": 0, "byteOffset": len(self.buf), "byteLength": values.nbytes}
        if target:
            view["target"] = target
        self.buf += values.tobytes()
        self.spec["bufferViews"].append(view)
        acc = {"bufferView": len(self.spec["bufferViews"]) - 1, "componentType": component,
               "count": int(values.shape[0]), "type": kind}
        if normalized:
            acc["normalized"] = True
        if bounds:
            acc["min"], acc["max"] = values.min(0).tolist(), values.max(0).tolist()
        self.spec["accessors"].append(acc)
        return len(self.spec["accessors"]) - 1

    def node(self, node):
        self.spec["nodes"].append(node)
        self.spec["scenes"][0]["nodes"].append(len(self.spec["nodes"]) - 1)
        return len(self.spec["nodes"]) - 1

    def write(self, destination):
        self.spec["buffers"][0]["byteLength"] = len(self.buf)
        write_glb(destination, self.spec, self.buf)


def matrix_quat(m):
    """Unit quaternion (x, y, z, w) of a 3x3 rotation matrix."""
    m = np.asarray(m, dtype=np.float64)
    trace = m[0, 0] + m[1, 1] + m[2, 2]
    if trace > 0:
        s = 2 * math.sqrt(trace + 1)
        q = ((m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s, s / 4)
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = 2 * math.sqrt(1 + m[0, 0] - m[1, 1] - m[2, 2])
        q = (s / 4, (m[0, 1] + m[1, 0]) / s, (m[0, 2] + m[2, 0]) / s, (m[2, 1] - m[1, 2]) / s)
    elif m[1, 1] > m[2, 2]:
        s = 2 * math.sqrt(1 + m[1, 1] - m[0, 0] - m[2, 2])
        q = ((m[0, 1] + m[1, 0]) / s, s / 4, (m[1, 2] + m[2, 1]) / s, (m[0, 2] - m[2, 0]) / s)
    else:
        s = 2 * math.sqrt(1 + m[2, 2] - m[0, 0] - m[1, 1])
        q = ((m[0, 2] + m[2, 0]) / s, (m[1, 2] + m[2, 1]) / s, s / 4, (m[1, 0] - m[0, 1]) / s)
    q = qnorm(q)
    if q[3] < 0:
        q = tuple(-c for c in q)
    assert np.allclose(np.array(q_to_mat3(q)), m, atol=1e-5)
    return q


def live_bone_binds(closed_mesh):
    """Inverse bind matrices (glTF Y-up) of the bones a closed forearm skins to: they stay animated with a gun.

    With the shoulder bones the open forearm skin also keeps, they are the bones the hybrid arm may follow.
    """
    root = closed_mesh["Data"]["RootChunk"]
    return {bone["$value"]: np.array(cp_to_gltf_mat4([[mat[col][row] for col in "XYZW"] for row in "XYZW"]))
            for bone, mat in zip(root["boneNames"], root["boneRigMatrices"], strict=True)}


def live_drivers(joint_names, names_file, opened_mapping, live):
    """Map each Mantis joint to the bone that keeps animating it while the other hand holds a gun.

    A joint the open forearm skin already retargets keeps that bone; any other one follows its
    nearest ancestor that is either retargeted or animated itself (the whole blade hangs on ForeArm).
    """
    names, parents = fixture_skeleton(names_file)
    drivers = {}
    for joint in joint_names:
        bone = joint
        while bone not in opened_mapping and bone not in live:
            parent = parents[names.index(bone)]
            assert parent >= 0, joint
            bone = names[parent]
        drivers[joint] = opened_mapping.get(bone, bone)
        if joint.startswith(("l_blade", "r_blade", "l_wristSuspension", "r_wristSuspension")):
            drivers[joint] = joint[:2] + "Wrist_2_JNT"
        # This distal pin is inside the palm, ahead of the wrist flexion axis.
        # Keeping it on the twist bone pushes it through the hand in extension.
        if joint.endswith("_wristSuspension04_JNT"):
            drivers[joint] = "LeftHand" if joint.startswith("l_") else "RightHand"
        assert drivers[joint] in live, (joint, drivers[joint])
    return drivers


def bake_bone_poses(source, destination, poses, drivers_of, inverse_bind, skin_side=None):
    """Bake the skinned Mantis part at every opening pose onto the live arm bones.

    Each vertex keeps the place the native animation gives it at that pose, relative to the bones
    the player still animates. Triangles that hold still through the whole opening are written once;
    the others get one chunk per pose. Returns the source chunk of every written chunk, the chunk
    mask of each pose and the driving bones.
    """
    spec, buf = read_glb(source)
    skin = spec["skins"][0]
    joint_names = [spec["nodes"][i]["name"] for i in skin["joints"]]
    drivers = list(dict.fromkeys(drivers_of[n] for n in joint_names))
    remap = np.array([drivers.index(drivers_of[n]) for n in joint_names])
    ibm_src = np.array([mat4_from_colmajor(m) for m in read_accessor(spec, buf, skin["inverseBindMatrices"])])
    ibm_dst = np.array([inverse_bind[d] for d in drivers])
    before = [np.array([pose[n] for n in joint_names]) @ ibm_src for pose in poses]
    after = [np.array([pose[d] for d in drivers]) @ ibm_dst for pose in poses]
    if skin_side:
        skin_poses(joint_names, drivers_of, skin_side, ibm_src, ibm_dst, remap, before, after)
    still_chunks, pose_chunks = [], [[] for _ in poses]
    moved_vertices = 0
    for node in spec["nodes"]:
        if "mesh" not in node:
            continue
        mesh = spec["meshes"][node["mesh"]]
        source_chunk = int(re.fullmatch(r"submesh_(\d+)_LOD_1", mesh["name"])[1])
        prim, = mesh["primitives"]
        attrs = dict(prim["attributes"])
        meta = {key: spec["accessors"][idx] for key, idx in attrs.items()}
        data = {key: accessor_array(spec, buf, idx) for key, idx in attrs.items()}
        tris = accessor_array(spec, buf, prim["indices"]).reshape(-1, 3).astype(np.int64)
        channels = [c for c in ("0", "1") if f"JOINTS_{c}" in data]
        assert all(meta[f"WEIGHTS_{c}"]["componentType"] == 5126 for c in channels)
        joints = np.concatenate([data.pop(f"JOINTS_{c}").astype(np.int64) for c in channels], axis=1)
        weights = np.concatenate([data.pop(f"WEIGHTS_{c}").astype(np.float64) for c in channels], axis=1)
        total = weights.sum(1)
        assert np.all(total > 0), f"unweighted vertex in {source.name} {mesh['name']}"
        weights /= total[:, None]
        count = len(weights)
        merged = np.zeros((count, len(drivers)))
        np.add.at(merged, (np.repeat(np.arange(count), joints.shape[1]), remap[joints].ravel()), weights.ravel())
        order = np.argsort(-merged, axis=1)[:, :8]
        kept = np.take_along_axis(merged, order, 1)
        assert np.all(merged.sum(1) - kept.sum(1) < 1e-6), "a vertex needs more than eight driving bones"
        kept[kept < 1e-7] = 0.
        kept /= kept.sum(1, keepdims=True)
        order[kept == 0] = 0
        width = 8 if kept[:, 4:].any() else 4
        # A palette of one still requires a complete VEC4. Without padding the
        # writer emitted zero JOINTS/WEIGHTS blocks and the edge became static.
        if kept.shape[1] < width:
            pad = ((0, 0), (0, width - kept.shape[1]))
            kept = np.pad(kept, pad)
            order = np.pad(order, pad)
        point = np.c_[data["POSITION"].astype(np.float64), np.ones(count)]
        baked = []
        for joint_mats, driver_mats in zip(before, after, strict=True):
            native = np.einsum("vk,vkij->vij", weights, joint_mats[joints])
            live = np.einsum("vk,vkij->vij", weights, driver_mats[remap[joints]])
            bake = np.linalg.solve(live, native)
            p = np.einsum("vij,vj->vi", bake, point)
            assert np.allclose(np.einsum("vij,vj->vi", live, p), np.einsum("vij,vj->vi", native, point), atol=1e-5)
            n = np.linalg.solve(np.transpose(bake[:, :3, :3], (0, 2, 1)),
                                data["NORMAL"].astype(np.float64)[..., None])[..., 0]
            t = np.einsum("vij,vj->vi", bake[:, :3, :3], data["TANGENT"][:, :3].astype(np.float64))
            baked.append((p[:, :3], n / np.linalg.norm(n, axis=1, keepdims=True),
                          t / np.linalg.norm(t, axis=1, keepdims=True)))
        drift = np.max([np.linalg.norm(p - baked[0][0], axis=1) for p, _, _ in baked], axis=0)
        moved_vertices += int(np.count_nonzero(drift >= BONE_STATIC_TOLERANCE_M))
        still = drift[tris].max(1) < BONE_STATIC_TOLERANCE_M

        def chunk(subset, pose):
            used, local = np.unique(subset.ravel(), return_inverse=True)
            p, n, t = baked[pose]
            out = {"POSITION": p[used], "NORMAL": n[used],
                   "TANGENT": np.c_[t[used], data["TANGENT"][used, 3]]}
            extra = {key: data[key][used] for key in data if key not in out}
            return {"source": source_chunk, "attrs": out, "extra": extra, "meta": meta,
                    "joints": order[used, :width], "weights": kept[used, :width],
                    "indices": local.reshape(-1).astype(np.int64), "vertices": len(used)}

        if still.any():
            still_chunks.append(chunk(tris[still], 0))
        if not still.all():
            for pose in range(len(poses)):
                pose_chunks[pose].append(chunk(tris[~still], pose))

    writer = GlbWriter()
    joint_nodes = [writer.node(gltf_joint(name, np.linalg.inv(bind))) for name, bind in zip(drivers, ibm_dst)]
    ibm_cols = np.transpose(ibm_dst, (0, 2, 1)).reshape(len(drivers), 16)
    writer.spec["skins"].append({"joints": joint_nodes,
                                 "inverseBindMatrices": writer.accessor(ibm_cols, "MAT4", 5126)})
    chunks = [*still_chunks, *(c for pose in pose_chunks for c in pose)]
    if destination.stem.startswith("hybrid_bone_edge_"):
        # The fully deployed metal has one material slot per level, exactly
        # one visible at a time. Never reload the mesh while scraping a wall.
        assert [c["source"] for c in chunks] == [0, 1, 2] * 8 and HEAT_LEVELS == 30
        metal = chunks[-3]
        chunks.extend(dict(metal, source=3+stage) for stage in range(HEAT_LEVELS))
    for index, c in enumerate(chunks):
        attributes = {
            "POSITION": writer.accessor(c["attrs"]["POSITION"], "VEC3", 5126, 34962, bounds=True),
            "NORMAL": writer.accessor(c["attrs"]["NORMAL"], "VEC3", 5126, 34962),
            "TANGENT": writer.accessor(c["attrs"]["TANGENT"], "VEC4", 5126, 34962),
        }
        for key, values in c["extra"].items():
            acc = c["meta"][key]
            attributes[key] = writer.accessor(values, acc["type"], acc["componentType"], 34962,
                                              normalized=acc.get("normalized", False))
        for block in range(c["joints"].shape[1] // 4):
            columns = slice(4 * block, 4 * block + 4)
            attributes[f"JOINTS_{block}"] = writer.accessor(c["joints"][:, columns], "VEC4", 5123, 34962)
            attributes[f"WEIGHTS_{block}"] = writer.accessor(c["weights"][:, columns], "VEC4", 5126, 34962)
        indices = writer.accessor(c["indices"], "SCALAR", 5123 if c["vertices"] < 65536 else 5125, 34963)
        name = f"submesh_{index:02d}_LOD_1"
        writer.spec["meshes"].append({"name": name, "primitives": [
            {"attributes": attributes, "indices": indices, "material": 0}]})
        writer.node({"name": name, "mesh": len(writer.spec["meshes"]) - 1, "skin": 0})
    writer.write(destination)
    still_mask = (1 << len(still_chunks)) - 1
    masks, first = [], len(still_chunks)
    for pose in pose_chunks:
        masks.append(still_mask | (((1 << len(pose)) - 1) << first))
        first += len(pose)
    assert len(chunks) <= 64 and len(set(masks)) == len(poses)
    print(f"Bone bake {destination.stem}: {len(chunks)} chunks ({len(still_chunks)} still), "
          f"{sum(c['vertices'] for c in chunks)} vertices, {moved_vertices} moving per pose, drivers {len(drivers)}")
    return [c["source"] for c in chunks], masks, drivers


def cook_bone_mesh(cli, template_doc, name, chunk_sources, static_dir, edits_dir):
    """Import `static_dir/<name>.glb` over a copy of the native mesh and give every chunk its native material."""
    doc = deepcopy(template_doc)
    root = doc["Data"]["RootChunk"]
    for field in ("boneNames", "boneRigMatrices", "boneVertexEpsilons"):
        root[field] = []
    root["renderResourceBlob"]["Data"]["header"]["bonePositions"] = []
    looks = {a["Data"]["name"]["$value"]: a["Data"]["chunkMaterials"] for a in root["appearances"]}
    if name.startswith("hybrid_bone_edge_"):
        # Independent blood geometry in every pose. Toggle only bit 2 of the
        # active triplet, even on a hot blade. No appearance reload for a stain.
        assert chunk_sources == [0, 1, 2] * len(BONE_FRAMES) + list(range(3, 3 + HEAT_LEVELS))
        looks = deepcopy(looks)
        for variant, slots in looks.items():
            assert slots[2]["$value"] in ("pco_blood_off", "pco_blood_on")
            slots[2] = cname("pco_blood_on")
            slots.extend(deepcopy(looks[f"pco_heat_{variant}_{stage}"][0] if variant in HEAT_APPEARANCES else slots[0])
                         for stage in range(1, HEAT_LEVELS+1))
    write_json(static_dir / f"{name}.mesh.json", doc)
    run(cli, "convert", "deserialize", static_dir / f"{name}.mesh.json", "-o", static_dir)
    run(cli, "import", static_dir / f"{name}.glb", "-o", static_dir, "-k", import_one=True)
    run(cli, "convert", "serialize", static_dir / f"{name}.mesh", "-o", edits_dir)
    cooked = read_json(edits_dir / f"{name}.mesh.json")
    cooked_root = cooked["Data"]["RootChunk"]
    assert len(cooked_root["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]) == len(chunk_sources)
    for entry in cooked_root["appearances"]:
        app = entry["Data"]
        app["chunkMaterials"] = [deepcopy(looks[app["name"]["$value"]][s]) for s in chunk_sources]
    write_json(edits_dir / f"{name}.mesh.json", cooked)
    return looks


def blade3_from_twist(names_file, pose_file, side):
    """`blade03_JNT` in the distal twist bone frame (REDengine), as the native opening places it."""
    names, model = fixture_model(names_file, pose_file)
    forearm = np.array(model[names.index(side[0] + "_Wrist_2_JNT")])
    blade = np.array(model[names.index(f"{side[0]}_blade03_JNT")])
    rel = np.linalg.inv(forearm) @ blade
    return rel[:3, 3].tolist(), matrix_quat(rel[:3, :3])


def write_bone_lua(path, blade3, layout):
    lines = [
        "-- Généré par tools/build_mantis_hybrid_assets.py depuis les poses capturées de l'ouverture native Mantis.",
        "-- `blade3[côté][pose]` : `blade03_JNT` dans le repère de l'os Wrist_2_JNT (REDengine, mètres, quaternion i j k r).",
        "-- Les composants `pco_mantis_hybrid_{mech,edge,skin}_{left,right}` du joueur affichent la même pose.",
        "-- Ne pas modifier à la main : relancer le constructeur.",
        "return {",
        "    frames = {" + ", ".join(map(str, BONE_FRAMES)) + "},",
        "    masks = {",
    ]
    for part in (*BONE_PARTS, "skin"):
        left, right = (layout[part, s]["masks"] for s in SIDES)
        assert left == right and max(left) < 2**53
        lines.append("        " + part + " = {" + ", ".join(map(str, left)) + "},")
    lines += [
        "    },",
        "    blade3 = {",
    ]
    for side in SIDES:
        lines.append(f"        {{ -- {side}")
        for pos, q in blade3[side]:
            lines.append("            {x=%.6f, y=%.6f, z=%.6f, i=%.7f, j=%.7f, k=%.7f, r=%.7f}," % (*pos, *q))
        lines.append("        },")
    lines += ["    },", "}", ""]
    path.write_text("\n".join(lines), encoding="utf-8", newline="\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--audit", type=Path, required=True, help="Directory containing a0_003_wa__mantisblade_{left,right}_blade.glb and .mesh")
    parser.add_argument("--donor-ent", type=Path, required=True, help="Donor .ent.json (e.g. a0_003_wa__mantisblade_holstered.ent.json)")
    parser.add_argument("--donor-thermal-fx", type=Path, default=Path("build/mantis-0413-fx/base/fx/weapons/cyberware/mantisblades/idle/w_mantisblades_idle_thermal.effect.json"))
    parser.add_argument("--thermal-map", type=Path, default=Path("build/mantis-heat-material-evidence/fx_mantis_blades_heatmap.png"))
    parser.add_argument("--thermal-material-fx", type=Path, default=Path("build/mantis-native-thermal-audit/w_mantisblades_idle_thermal_material.effect.json"))
    parser.add_argument("--edge-app", type=Path, default=Path("build/mantis-heat-material-evidence/a0_003_wa__mantisblades_edge.app.json"))
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--drip-effect", type=Path, default=Path("build/cold-drip-donors/q203_blood_driping_hand.effect.json"))
    parser.add_argument("--drip-particle", type=Path, default=Path("build/blood-research-agent/vanilla/e_blood_drip_fast.particle.json"))
    parser.add_argument("--flick-particle", type=Path, default=Path("build/blood-shiburi-retest/native-projection/base/fx/characters/common/dismemberment/impact_blood_small_trail.particle.json"))
    parser.add_argument("--world-visual", type=Path, default=Path("build/upstream-0.2.5/mods/archive/source/raw/vrport/ui/vr_menu_beam.ent.json"))
    parser.add_argument("--drop-mesh", type=Path, default=Path("build/blood-research-agent/stock-ball/fx_sphere_highpoly.mesh.json"))
    parser.add_argument("--mechanism-fixture", type=Path, default=Path("build/mantis-050-reference"))
    parser.add_argument("--arm-native", type=Path, default=Path("build/hybrid-arm-audit-sources"))
    parser.add_argument("--arm-gltf", type=Path, default=Path("build/hybrid-arm-audit-gltf"))
    parser.add_argument("--arm-patch-donor", type=Path, default=Path("build/mantis-071-arms/output-3/source"))
    parser.add_argument("--trail-decal", type=Path, default=Path("build/fx-blood-scan-json/imp_character_decal_blood_streak.effect.json"))
    parser.add_argument("--camera", type=Path, default=Path("build/bpvr-camera-12c/simple_free_camera.ent.json"))
    parser.add_argument("--wound-decal", type=Path, default=Path("build/fx-blood-scan-json/sq026_blood_chest.effect.json"))
    parser.add_argument("--drop-decal", type=Path, default=Path("build/fx-blood-scan-json/boss_blood_ground.effect.json"))
    parser.add_argument("--lua-data", type=Path, default=LUA_BONE_POSES,
                        help="Lua module receiving the blade03_JNT poses of the baked hybrid arm")
    args = parser.parse_args()

    cli = args.cli.resolve()
    work = args.work.resolve()
    out_dir = args.output.resolve()
    work.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)

    stock_dir = work / "stock"
    static_dir = work / "static"
    edits_dir = work / "edits"
    packed_root = work / PACKAGE
    cooked_dir = packed_root / DEPOT
    native_edits = work / "native-edits"
    native_cooked = packed_root / FPP_BLADE_DIR
    app_cooked = packed_root / NATIVE_EDGE_APP.parent
    check_dir = work / "check"
    for d in (stock_dir, static_dir, edits_dir, cooked_dir, native_edits, native_cooked, app_cooked, check_dir):
        d.mkdir(parents=True, exist_ok=True)

    world_template = read_json(args.world_visual)
    edge_doc = read_json(args.edge_app)
    effect_spawner, effect_descriptor = thermal_material_spawner(edge_doc)
    native_app = work / (NATIVE_EDGE_APP.name + ".json")
    write_json(native_app, bind_native_friction(edge_doc, effect_descriptor))
    run(cli, "convert", "deserialize", native_app, "-o", app_cooked)
    fixture_names = args.mechanism_fixture / "tools/vrik_tests/fixtures/mantis/player_names.txt"
    arm_sources = args.arm_native / FPP_BLADE_DIR
    bone_layout, blade3 = {}, {}
    # 1. Native blades (blood and heat looks), then the hybrid mechanism and blade baked on the live arm bones.
    for side in SIDES:
        glb_src = args.audit.resolve() / f"a0_003_wa__mantisblade_{side}_blade.glb"
        mesh_src = args.audit.resolve() / FPP_BLADE_DIR / f"a0_003_wa__mantisblade_{side}_blade.mesh"
        stock_mesh = stock_dir / f"stock_{side}.mesh"
        stock_mesh.write_bytes(mesh_src.read_bytes())
        run(cli, "convert", "serialize", stock_mesh, "-o", stock_dir)
        # The blade straightened in blade03_JNT space gives the heat mask and the blood surface its texture space.
        rigid = static_dir / f"blade_{side}_rigid.glb"
        deskin_blade_glb(glb_src, rigid, side)
        native_glb = static_dir / (mesh_src.stem + ".glb")
        (static_dir / mesh_src.name).write_bytes(mesh_src.read_bytes())
        add_blood_surface(glb_src, rigid, native_glb, side, True)
        run(cli, "import", native_glb, "-o", static_dir, "-k", import_one=True)
        run(cli, "convert", "serialize", static_dir / mesh_src.name, "-o", native_edits)
        native_json = native_edits / (mesh_src.name + ".json")
        native_doc = with_blade_appearances(read_json(native_json))
        write_json(native_json, native_doc)
        if side == "left":
            mask_png = static_dir / "blade_heat.png"
            build_heat_mask(rigid, args.thermal_map, mask_png)
            run(cli, "import", mask_png, "-o", cooked_dir)

        closed = {body: read_json(arm_sources / f"a0_003_{body}__mantisblade_holstered_{side}.mesh.json")
                  for body in BODY_RIGS}
        retargets = {body: arm_retarget(read_json(arm_sources / f"a0_003_{body}__mantisblade_{side}.mesh.json"),
                                        closed[body], side) for body in BODY_RIGS}
        live = {**live_bone_binds(closed["wa"]),
                **{bone: np.array(bind) for bone, bind in retargets["wa"]["inverse_bind"].items()}}
        mapping = retargets["wa"]["mapping"]
        frames = [args.mechanism_fixture / "replay" / f"{side}-open-{frame}.bin" for frame in BONE_FRAMES]
        poses = [read_fixture_pose(fixture_names, frame) for frame in frames]
        blade3[side] = [blade3_from_twist(fixture_names, frame, side) for frame in frames]
        mechanism_source = args.audit / f"a0_003_wa__mantisblade_{side}_mechanisms.glb"
        mechanism_mesh = args.audit / FPP_BLADE_DIR / f"a0_003_wa__mantisblade_{side}_mechanisms.mesh"
        run(cli, "convert", "serialize", mechanism_mesh, "-o", stock_dir)
        mechanism_stock = read_json(stock_dir / (mechanism_mesh.name + ".json"))
        for part, source, template in (("mech", mechanism_source, mechanism_stock), ("edge", native_glb, native_doc)):
            name = f"hybrid_bone_{part}_{side}"
            spec, _ = read_glb(source)
            joints = [spec["nodes"][i]["name"] for i in spec["skins"][0]["joints"]]
            drivers_of = live_drivers(joints, fixture_names, mapping, live)
            sources, masks, drivers = bake_bone_poses(source, static_dir / f"{name}.glb", poses, drivers_of, live)
            for body in BODY_RIGS:
                missing = set(drivers) - set(live_bone_binds(closed[body])) - set(retargets[body]["inverse_bind"])
                assert not missing, (body, name, missing)
            looks = cook_bone_mesh(cli, template, name, sources, static_dir, edits_dir)
            bone_layout[part, side] = {"sources": sources, "masks": masks, "drivers": drivers, "looks": looks}
        for body, maps in retargets.items():
            name = f"hybrid_skin_{body}_{side}"
            base = f"a0_003_{body}__mantisblade_{side}"
            arm = args.arm_gltf / FPP_BLADE_DIR / f"{base}.glb"
            sources, masks, drivers = bake_bone_poses(arm, static_dir / f"{name}.glb", poses,
                                                       maps["mapping"], maps["inverse_bind"], side)
            assert len(drivers) == 46 and len(sources) == 4 + 3 * len(poses)
            skin_layout = bone_layout.setdefault(("skin", side), {"masks": masks})
            assert skin_layout["masks"] == masks
            cook_bone_mesh(cli, read_json(arm_sources / f"{base}.mesh.json"), name, sources, static_dir, edits_dir)
    write_bone_lua(args.lua_data, blade3, bone_layout)

    # 2. Build ArchiveXL entity patches for ma and wa FPP entities.
    donor = read_json(args.donor_ent.resolve())
    xl_lines = ["resource:", "  patch:", "    pco_vr\\mantis\\flip_camera.ent:",
                "      props: [components]", "      targets:"]
    for body in BODY_RIGS:
        xl_lines += [f"        - base\\characters\\entities\\player\\player_{body}_fpp.ent",
                     f"        - ep1\\characters\\entities\\player\\player_{body}_fpp_ep1.ent"]
    for body in BODY_RIGS:
        ent_name = f"hybrid_blade_{body}.ent"
        write_json(edits_dir / f"{ent_name}.json", make_hybrid_ent_patch(donor, body))
        arm_ent = f"hybrid_arm_{body}.ent"
        arm_donor = read_json(args.arm_patch_donor / f"stowed_arms_{body}.ent.json")
        write_json(edits_dir / f"{arm_ent}.json", make_open_arm_patch(arm_donor, body))
        for target in (ent_name, arm_ent):
            xl_lines += [
                f"    pco_vr\\mantis\\{target}:",
                "      props: [components, resolvedDependencies]",
                "      targets:",
                f"        - base\\characters\\entities\\player\\player_{body}_fpp.ent",
                f"        - ep1\\characters\\entities\\player\\player_{body}_fpp_ep1.ent",
            ]

    smoke_fx = make_wall_smoke(read_json(args.donor_thermal_fx))
    write_json(edits_dir / "pco_mantis_wall_smoke.effect.json", smoke_fx)
    write_json(edits_dir / "pco_mantis_friction_material.effect.json", make_friction_material_effect(read_json(args.thermal_material_fx)))
    write_json(edits_dir / "pco_mantis_blood_drop.particle.json", make_blood_drop_particle(read_json(args.drip_particle)))
    write_json(edits_dir / "pco_mantis_blood_drop.effect.json", make_blood_drop_effect(read_json(args.drip_effect)))
    write_json(edits_dir / "pco_mantis_blood_flick.particle.json", make_blood_flick_particle(read_json(args.flick_particle)))
    write_json(edits_dir / "pco_mantis_blood_flick.effect.json", make_blood_flick_effect(read_json(args.drip_effect)))
    write_json(edits_dir / "pco_mantis_blood_trail.effect.json", make_blood_trail_decal(read_json(args.trail_decal)))
    write_json(edits_dir / "pco_mantis_blood_dot.effect.json", make_blood_drop_mark(read_json(args.drop_decal)))
    write_json(edits_dir / "blood_round.mesh.json", color_blood_mesh(read_json(args.drop_mesh)))
    write_json(edits_dir / "blood_drop_red.ent.json", make_world_visual(world_template, DROP_MESH, (.0045, .0045, .006)))
    write_json(edits_dir / "blood_flick_red.ent.json", make_world_visual(world_template, DROP_MESH, (.006, .030, .006)))

    write_json(edits_dir / "flip_camera.ent.json", make_flip_camera(world_template, read_json(args.camera)))
    for kind in WOUND_SIZES:
        for channel, values in wound_maps(kind).items():
            png = static_dir / f"wound_{kind}_{channel}.png"
            Image.fromarray(np.rint(values.clip(0, 1)*255).astype(np.uint8)).save(png)
            run(cli, "import", png, "-o", cooked_dir)
        for label in ("surface", "dynamic"):
            write_json(edits_dir / f"wound_{kind}_{label}.mi.json",
                       wound_material(world_template, kind, label == "dynamic"))
        write_json(edits_dir / f"wound_{kind}.effect.json", make_wound_decal(
            read_json(args.wound_decal), kind))

    # 3. Cook & pack archive.
    run(cli, "convert", "deserialize", edits_dir, "-o", cooked_dir)
    run(cli, "convert", "deserialize", native_edits, "-o", native_cooked)
    run(cli, "pack", packed_root, "-o", out_dir)
    archive = out_dir / f"{PACKAGE}.archive"
    xl_path = out_dir / f"{PACKAGE}.archive.xl"
    xl_path.write_text("\n".join(xl_lines) + "\n", encoding="utf-8")
    verify_package(cli, archive, xl_path, check_dir, stock_dir, bone_layout, arm_sources)


def verify_package(cli, archive, xl_path, check_dir, stock_dir, bone_layout, arm_sources):
    # 4. Round-trip verification: extract & inspect cooked archive.
    run(cli, "extract", archive, "-o", check_dir)
    extracted = sorted(p.name for p in check_dir.rglob("*") if p.is_file())
    assert extracted == sorted([
        "blade_heat.xbm",
        *(f"wound_{kind}_{name}" for kind in WOUND_SIZES
          for name in ("surface.mi", "dynamic.mi", "d.xbm", "n.xbm", "r.xbm")),
        *(f"a0_003_wa__mantisblade_{s}_blade.mesh" for s in SIDES),
        *(f"hybrid_arm_{body}.ent" for body in BODY_RIGS),
        *(f"hybrid_skin_{body}_{s}.mesh" for body in BODY_RIGS for s in SIDES),
        *(f"hybrid_bone_{part}_{s}.mesh" for part in BONE_PARTS for s in SIDES),
        NATIVE_EDGE_APP.name,
        "blood_drop_red.ent", "blood_flick_red.ent", "blood_round.mesh",
        *(f"wound_{kind}.effect" for kind in WOUND_SIZES), "flip_camera.ent",
        "hybrid_blade_ma.ent",
        "hybrid_blade_wa.ent",
        "pco_mantis_blood_drop.effect",
        "pco_mantis_blood_drop.particle",
        "pco_mantis_blood_flick.effect",
        "pco_mantis_blood_flick.particle",
        "pco_mantis_blood_trail.effect",
        "pco_mantis_blood_dot.effect",
        "pco_mantis_friction_material.effect",
        "pco_mantis_wall_smoke.effect",
    ]), f"Unexpected archive contents: {extracted}"
    run(cli, "convert", "serialize", check_dir, "-o", check_dir)
    smoke_data = read_json(check_dir / "pco_mantis_wall_smoke.effect.json")["Data"]
    smoke = smoke_data["RootChunk"]
    assert len(smoke["effectLoops"]) == 1 and not smoke["inputParameterNames"]
    assert {e["Data"]["$type"] for e in smoke["events"]} == {"effectTrackItemParticles", "effectTrackItemLoopMarker"}
    smoke_track = next(e["Data"] for e in smoke["events"] if "particleSystem" in e["Data"])
    assert smoke_track["particleSystem"]["DepotPath"] == smoke_data["EmbeddedFiles"][0]["FileName"]
    trail = read_json(check_dir / "pco_mantis_blood_trail.effect.json")["Data"]["RootChunk"]
    assert len(trail["events"]) == 1 and trail["events"][0]["Data"]["$type"] == "effectTrackItemDecal"
    dot = read_json(check_dir / "pco_mantis_blood_dot.effect.json")["Data"]["RootChunk"]
    dot_event, = [e["Data"] for e in dot["events"]]
    assert dot_event["$type"] == "effectTrackItemDecal" and not dot["effectLoops"]
    dot_scale = dot_event["scale"]["Data"]["value"]
    assert .038 < dot_scale["Y"] < dot_scale["X"] < .047 and dot_scale["Z"] > .14
    drop = read_json(check_dir / "pco_mantis_blood_drop.effect.json")["Data"]
    particle = read_json(check_dir / "pco_mantis_blood_drop.particle.json")["Data"]["RootChunk"]
    drop_track, = drop["RootChunk"]["events"]
    assert not drop["RootChunk"]["effectLoops"]
    assert drop_track["Data"]["particleSystem"]["DepotPath"] == respath(BLOOD_DROP_PARTICLE)
    emitter, = [item["Data"] for item in particle["emitters"]]
    blob = emitter["renderResourceBlob"]["Data"]
    cooked = blob["header"]["emitterInfo"]
    assert cooked["initialParticleCount"] == 0 and cooked["maxParticles"] == 1
    assert all(not lod["birthRate"] and [p["spawnCount"] for p in lod["burstList"]] == [1] for lod in cooked["lods"])
    assert drop_track["Data"]["size"]["evaluator"]["Data"]["value"] == .50
    proj = read_json(check_dir / "pco_mantis_blood_flick.particle.json")["Data"]["RootChunk"]
    spray, = [e["Data"] for e in proj["emitters"]]
    assert spray["maxParticles"] == 4 and spray["editorName"] == "drops_core_long"
    assert spray["particleDrawer"]["Data"]["$type"] == "CParticleDrawerMotionBlur"
    proj_lod, = spray["renderResourceBlob"]["Data"]["header"]["emitterInfo"]["lods"]
    assert not proj_lod["birthRate"] and proj_lod["burstList"][0]["spawnCount"] == 4
    fx = read_json(check_dir / "pco_mantis_friction_material.effect.json")["Data"]["RootChunk"]
    assert fx["inputParameterNames"] == [cname("heatValue")]
    assert {e["Data"]["ruid"] for e in fx["events"] if e["Data"]["$type"] == "effectTrackItemMaterialParameter"} == {
        "2495508975395250176", "2495523528355061760"}
    edge = read_json(check_dir / (NATIVE_EDGE_APP.name + ".json"))["Data"]["RootChunk"]
    for app in edge["appearances"]:
        spawner = next(c for c in app["Data"]["compiledData"]["Data"]["Chunks"] if c.get("effectDescs"))
        for side in SIDES:
            fx = next(x["Data"] for x in spawner["effectDescs"] if x.get("Data", {}).get("effectName") == cname(f"pco_friction_{side}"))
            info = fx["compiledEffectInfo"]
            assert info["componentNames"] == [cname(f"a0_003_wa__mantisblade_{side}_blade")]
            assert all(item["componentIndexMask"] == "1" for item in info["eventsSortedByRUID"])
    for name in ("blood_drop_red", "blood_flick_red"):
        root = read_json(check_dir / f"{name}.ent.json")["Data"]["RootChunk"]
        entity, component = root["compiledData"]["Data"]["Chunks"]
        assert entity["$type"] == "entEntity" and component["$type"] == "entMeshComponent"
        assert component["isEnabled"] == 1 and component["renderingPlane"] == "RPl_Scene"
    for kind in WOUND_SIZES:
        wound = read_json(check_dir / f"wound_{kind}.effect.json")["Data"]["RootChunk"]
        decal, dynamic = wound["events"]
        assert dynamic["Data"]["$type"] == "effectTrackItemDynamicDecal"
        assert dynamic["Data"]["timeDuration"] == 16 and len(wound["trackRoot"]["Data"]["tracks"]) == 2
        event = decal["Data"]
        assert not wound["effectLoops"] and event["isAttached"] and event["surfaceType"] == "ROT_Character"
        assert event["decalRenderMode"] == "DRM_ObjectType" and event["timeDuration"] == 16
        for item, suffix in ((event, "surface"), (dynamic["Data"], "dynamic")):
            name = f"wound_{kind}_{suffix}.mi"
            assert item["material"]["DepotPath"] == respath(f"pco_vr\\mantis\\{name}")
            assert not item["additionalRotation"] and not item["randomRotation"]
            mat = read_json(check_dir / (name+".json"))["Data"]["RootChunk"]
            refs = {v["DepotPath"]["$value"] for row in mat["values"] for v in row.values() if isinstance(v, dict)}
            assert {f"pco_vr\\mantis\\wound_{kind}_{c}.xbm" for c in "dnr"} <= refs
        width, length = WOUND_SIZES[kind]
        assert abs(dynamic["Data"]["width"]-width)<1e-5 and abs(dynamic["Data"]["height"]-length)<1e-5
        assert event["scale"]["Data"]["value"]["Z"] > .25
    xl = xl_path.read_text(encoding="utf-8").split("hybrid_blade_", 1)[0]
    assert r"pco_vr\mantis\flip_camera.ent:" in xl and "props: [components]" in xl
    for body in BODY_RIGS:
        assert f"player_{body}_fpp.ent" in xl and f"player_{body}_fpp_ep1.ent" in xl
    camera = read_json(check_dir / "flip_camera.ent.json")["Data"]["RootChunk"]
    root, cam = camera["compiledData"]["Data"]["Chunks"]
    assert root["$type"] == "entEntity" and cam["$type"] == "gameCameraComponent"
    assert cam["name"] == cname("pco_flip_camera") and not cam["parentTransform"]
    sphere = read_json(check_dir / "blood_round.mesh.json")["Data"]["RootChunk"]
    scale = next(v["BaseColorScale"] for v in sphere["preloadLocalMaterialInstances"][0]["Data"]["values"] if "BaseColorScale" in v)
    assert max(scale["Y"], scale["Z"]) < .015 and .10 < scale["X"] <= .16
    for side in SIDES:
        stock = read_json(stock_dir / f"stock_{side}.mesh.json")["Data"]["RootChunk"]
        native = read_json(check_dir / f"a0_003_wa__mantisblade_{side}_blade.mesh.json")["Data"]["RootChunk"]
        assert native["boneNames"] == stock["boneNames"]
        originals = stock["localMaterialBuffer"]["materials"]
        materials = native["localMaterialBuffer"]["materials"]
        assert materials[:len(originals)] == originals
        apps = {a["Data"]["name"]["$value"]: a["Data"] for a in native["appearances"]}
        assert len(apps) == 2 * (len(FPP_APPEARANCES) + HEAT_LEVELS * len(HEAT_APPEARANCES))
        infos = native["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]
        assert [(e["numVertices"], e["numIndices"]) for e in infos] == [(4424, 21258), (56, 120), (4424, 21258)]
        by_name = {e["name"]["$value"]: materials[e["index"]] for e in native["materialEntries"]}
        assert any(row.get("DiffuseTexture", {}).get("DepotPath") == respath(BLOOD_TEXTURE)
                   for row in by_name["pco_blood_on"]["values"])
        for variant in FPP_APPEARANCES:
            assert apps[f"pco_blood_{variant}"]["chunkMaterials"] == [
                *apps[variant]["chunkMaterials"][:2], cname("pco_blood_on")]
        for variant in HEAT_APPEARANCES:
            for stage in range(1, HEAT_LEVELS + 1):
                name = f"pco_heat_{variant}_{stage}"
                assert apps[name]["chunkMaterials"][1:] == apps[variant]["chunkMaterials"][1:]
                index = next(e["index"] for e in native["materialEntries"] if e["name"] == cname(name))
                mat = materials[index]
                properties = {k:v for row in mat["values"] for k,v in row.items() if not k.startswith("$")}
                assert properties["DamageTypeRGBMask"]["DepotPath"] == respath(HEAT_MASK)
                assert mat["baseMaterial"]["DepotPath"] == respath(HEAT_SHADER)
                assert math.isclose(properties["Temperature"], stage * 18 / HEAT_LEVELS, abs_tol=1e-6)
                assert properties["MaximumTemperature"] == 20
                cold = by_name[apps[variant]["chunkMaterials"][0]["$value"]]
                for binding in ("GlobalNormal", "MultilayerMask", "MultilayerSetup"):
                    assert next(v[binding] for v in cold["values"] if binding in v) == properties[binding]
        live = {body: {b["$value"] for b in read_json(
                    arm_sources / f"a0_003_{body}__mantisblade_holstered_{side}.mesh.json")["Data"]["RootChunk"]["boneNames"]}
                | {side.title() + "Arm", f"{side[0]}_SHL_0_JNT"} for body in BODY_RIGS}
        for part in BONE_PARTS:
            layout = bone_layout[part, side]
            mesh = read_json(check_dir / f"hybrid_bone_{part}_{side}.mesh.json")["Data"]["RootChunk"]
            infos = mesh["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]
            bones = {b["$value"] for b in mesh["boneNames"]}
            assert len(infos) == len(layout["sources"]) <= 64
            assert bones == set(layout["drivers"]) and all(bones <= names for names in live.values()), bones
            twist = side[0] + "_Wrist_2_JNT"
            assert twist in bones and (part != "edge" or bones == {twist})
            for info in infos:
                elements = info["chunkVertices"]["vertexLayout"]["elements"]["Elements"]
                usage = {e["usage"] for e in elements}
                assert {"PS_SkinWeights", "PS_SkinIndices", "PS_InstanceSkinningData"} <= usage, (part, side, usage)
            assert not any("blade" in b or "Suspension" in b or "RealSkinn" in b for b in bones), bones
            for entry in mesh["appearances"]:
                app = entry["Data"]
                look = layout["looks"][app["name"]["$value"]]
                assert app["chunkMaterials"] == [look[source] for source in layout["sources"]]
            if part == "edge":
                assert len(mesh["appearances"]) == len(native["appearances"])
                assert mesh["localMaterialBuffer"]["materials"] == materials
            masks = layout["masks"]
            assert len(masks) == len(BONE_FRAMES) and len(set(masks)) == len(masks)
            assert all(mask < (1 << len(infos)) for mask in masks)
    for body in BODY_RIGS:
        arm = read_json(check_dir / f"hybrid_arm_{body}.ent.json")["Data"]["RootChunk"]
        bound = arm["compiledData"]["Data"]["Chunks"][1:]
        expected = [(f"pco_mantis_hybrid_skin_{side}", None, "0", 1) for side in SIDES]
        for side in SIDES:
            for part in BONE_PARTS:
                expected.append((f"pco_mantis_hybrid_{part}_{side}", f"pco_vr\\mantis\\hybrid_bone_{part}_{side}.mesh",
                                 "0", 1))
        assert len(arm["components"]) == len(bound) == len(expected)
        for comp, native_comp, (name, mesh, mask, enabled) in zip(arm["components"], bound, expected, strict=True):
            assert comp["name"] == cname(name) and native_comp["name"] == cname(name)
            assert comp["chunkMask"] == native_comp["chunkMask"] == mask
            assert comp["isEnabled"] == native_comp["isEnabled"] == enabled
            assert comp["skinning"]["HandleRefId"] == native_comp["skinning"]["HandleId"]
            assert native_comp["skinning"]["Data"]["bindName"] == cname("root")
            if mesh:
                assert native_comp["mesh"]["DepotPath"] == respath(mesh)
        depends = {ref["DepotPath"]["$value"] for ref in arm["resolvedDependencies"]}
        assert {f"pco_vr\\mantis\\hybrid_bone_{part}_{side}.mesh" for part in BONE_PARTS for side in SIDES} <= depends
        for side in SIDES:
            skin = read_json(check_dir / f"hybrid_skin_{body}_{side}.mesh.json")["Data"]["RootChunk"]
            assert len(skin["boneNames"]) == 46 and len(skin["appearances"]) == 16
            assert all(not name["$value"].startswith((f"{side[0]}_hand", f"{side[0]}_innerWrist"))
                       and "RealSkinn" not in name["$value"] for name in skin["boneNames"])
            assert len(skin["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]) == 4 + 3 * len(BONE_FRAMES)
        e = read_json(check_dir / f"hybrid_blade_{body}.ent.json")["Data"]["RootChunk"]
        names = [c["name"]["$value"] for c in e["components"]]
        assert names == ["pco_mantis_hybrid_slots"], names

    for p in (archive, xl_path):
        print(f"OK {hashlib.sha256(p.read_bytes()).hexdigest()}  {p}")


if __name__ == "__main__":
    main()
