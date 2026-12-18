"""Replay vertices decoded from the packed mesh buffers, including their actual joint streams."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import struct
import re

import numpy as np


def root(folder, name):
    return json.loads((folder / (name + ".json")).read_text(encoding="utf-8-sig"))["Data"]["RootChunk"]


def chunks(mesh):
    blob = mesh["renderResourceBlob"]["Data"]
    header = blob["header"]
    binary = base64.b64decode(blob["renderBuffer"]["Bytes"])
    names = [name["$value"] for name in mesh["boneNames"]]
    bind = np.array([[[m[col][row] for col in "XYZW"] for row in "XYZW"] for m in mesh["boneRigMatrices"]])
    for info in header["renderChunkInfos"]:
        v = info["chunkVertices"]
        layout = v["vertexLayout"]
        fields = [e["usage"] for e in layout["elements"]["Elements"] if e["streamIndex"] == 0]
        groups = fields.count("PS_SkinIndices")
        assert groups and groups == fields.count("PS_SkinWeights"), "unskinned geometry in package"
        n = groups * 4
        stride = layout["slotStrides"]["Elements"][0]
        packed = np.frombuffer(binary, dtype=np.uint8, offset=v["byteOffsets"]["Elements"][0],
                               count=info["numVertices"] * stride).reshape(-1, stride)
        indexes, weights = packed[:, 8:8+n], packed[:, 8+n:8+2*n].astype(float)
        assert np.all(indexes < len(names))
        assert np.all(np.abs(weights.sum(1)-255) <= 4), "missing or corrupt skin weights"
        weights /= weights.sum(1, keepdims=True)
        xyz = packed[:, :6].copy().view("<i2").astype(float) / 32767.
        xyz *= [header["quantizationScale"][k] for k in "XYZ"]
        xyz += [header["quantizationOffset"][k] for k in "XYZ"]
        yield names, bind, indexes, weights, np.c_[xyz, np.ones(len(xyz))]


def replay(chunk, bones):
    names, bind, indices, weights, points = chunk
    transforms = np.array([bones[k] for k in names]) @ bind
    return np.einsum("vk,vkij,vj->vi", weights, transforms[indices], points)[:, :3]


def recorded(folder):
    names = [row.split("\t")[1] for row in (folder / "player_names.txt").read_text().splitlines()]
    parents = struct.unpack(f"<{len(names)}h", (folder / "player_parents.bin").read_bytes())
    for file in ("reference_full.bin", "player_local.bin"):
        bones = {}
        for name, parent, row in zip(names, parents, struct.iter_unpack("<12f", (folder/file).read_bytes()), strict=True):
            x, y, z, w = row[4:8]
            pose = np.eye(4)
            pose[:3, 3] = row[:3]
            pose[:3, :3] = [
                [1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
                [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
                [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]]
            bones[name] = bones[names[parent]] @ pose if parent >= 0 else pose
        yield bones


def test_marks(check):
    for kind in ("slash", "thrust", "slash_short", "thrust_short"):
        maps = {}
        for channel in "dnr":
            tex = root(check, f"wound_{kind}_{channel}.xbm")
            assert not tex["setup"]["isGamma"] and tex["setup"]["hasMipchain"]
            assert tex["setup"]["compression"] == "TCM_None"
            resource = tex["renderTextureResource"]["renderResourceBlobPC"]["Data"]
            buf = base64.b64decode(resource["textureData"]["Bytes"])
            levels = resource["header"]["mipMapInfo"]
            height = 512 if kind.startswith("slash") else 256
            assert len(levels) >= 9 and levels[0]["placement"]["size"] == height*256*4
            assert levels[0]["layout"]["rowPitch"] == 1024
            maps[channel] = np.frombuffer(buf,np.uint8,count=height*256*4).reshape(height,256,4)
        alpha = maps["d"][:,:,3]
        assert alpha.max()==255 and not alpha[[0,-1]].any() and not alpha[:,[0,-1]].any()
        mask = alpha > 127
        assert .06 < mask.mean() < .35
        rows = np.count_nonzero(mask,axis=1)
        assert np.all(np.count_nonzero(np.diff(mask,axis=1),axis=1)<=2)
        assert np.ptp(maps["n"][:,:,0][mask])>100 and np.ptp(maps["r"][:,:,0][mask])>20
        print(kind, "coverage", round(mask.mean()*100,1), "%", "width", rows.max(), "px")


SKIN_SHA256 = {
    "ma_left": "9cf076334edf14361a1be84bba887fd7d3e426d9c6f4a1661d6b57c2c04e2b99",
    "ma_right": "624d1d9f31aaf83c3f57a097d760dc4094b328ff1ecab4c94b9746edb9479c6e",
    "wa_left": "1288eca23ecab66fb3218192ffe0de1dd29b47fd6930b315e4920aeb21462339",
    "wa_right": "fb4a0c8edf69efba394b05474f673db5e3496065cbb65f25f4b337fdc8612751"
}


def test_palm(chunk, bones, side):
    # Rotate the hand and digits while leaving the forearm twist at rest.
    hand = side.title() + "Hand"
    origin = bones[hand][:3, 3]
    index, pinky = (bones[hand + digit + "1"][:3, 3] - origin for digit in ("Index", "Pinky"))
    def unit(v):
        return v / np.linalg.norm(v)
    fore = unit(index + pinky)
    up = unit(np.cross(index, pinky)) * (1 if side == "left" else -1)
    basis = np.array([unit(np.cross(fore, up)), fore, up]).T
    p = (replay(chunk, bones) - origin) @ basis
    for angle in (35, 55, 65):
        c, s = np.cos(np.radians(angle)), np.sin(np.radians(angle))
        rot = basis @ np.array([[1, 0, 0], [0, c, -s], [0, s, c]]) @ basis.T
        transform = np.eye(4)
        transform[:3, :3], transform[:3, 3] = rot, origin - rot @ origin
        moved = {key: transform @ mat if "Hand" in key or ("mscl" in key and not any(
            x in key for x in ("elbow", "triceps", "biceps"))) else mat for key, mat in bones.items()}
        q = (replay(chunk, moved) - origin) @ (rot @ basis)
        intrusion = (np.abs(q[:, 0]) < .045) & (q[:, 1] > .005) & (q[:, 1] < .101) & (q[:, 2] < -.023) & (p[:, 2] > -.016)
        assert not intrusion.any(), (side, angle, "palm intrusion", intrusion.sum())


def test(check, fixture):
    test_marks(check)
    arms = root(check, "hybrid_arm_wa.ent")["compiledData"]["Data"]["Chunks"][1:]
    assert len(arms) == 6 and all(item["isEnabled"] and int(item["chunkMask"]) == 0 for item in arms)
    lua = (check.parent / "hybrid_bone_poses.lua").read_text(encoding="utf-8")
    masks = {part: [int(x) for x in values.split(",")] for part, values in
             re.findall(r"(mech|edge|skin) = \{([0-9, ]+)\}", lua)}
    assert all(len(set(masks[k])) == 8 for k in ("edge","mech","skin"))
    for side in ("left", "right"):
        parts = {k: list(chunks(root(check, f"hybrid_bone_{k}_{side}.mesh"))) for k in ("edge","mech")}
        twist = side[0] + "_Wrist_2_JNT"
        assert all(chunk[0] == [twist] for chunk in parts["edge"])
        for bones in recorded(fixture):
            test_palm(parts["mech"][0], bones, side)
        edge = root(check, f"hybrid_bone_edge_{side}.mesh")
        assert len(parts["edge"]) == 54
        for row in edge["appearances"]:
            app = row["Data"]["name"]["$value"]
            slots = [slot["$value"] for slot in row["Data"]["chunkMaterials"]]
            assert slots[2:24:3] == ["pco_blood_on"] * 8
            if app in ("default", "max_tac", "chemical", "electric"):
                assert slots[24:] == [f"pco_heat_{app}_{stage}" for stage in range(1, 31)]
        for stage in parts["edge"][24:]:
            assert np.allclose(stage[-1], parts["edge"][21][-1], atol=1e-5)
        for body in ("ma","wa"):
            mesh = root(check, f"hybrid_skin_{body}_{side}.mesh")
            buf = base64.b64decode(mesh["renderResourceBlob"]["Data"]["renderBuffer"]["Bytes"])
            assert hashlib.sha256(buf).hexdigest() == SKIN_SHA256[f"{body}_{side}"]
            skin = list(chunks(mesh))
            assert len(skin)==28
            assert masks["skin"] == [15 | (7 << (4+3*i)) for i in range(8)]
            assert all(len(a["Data"]["chunkMaterials"]) == 28 for a in mesh["appearances"])
            for bones in recorded(fixture):
                elbow=bones[side.title()+"ForeArm"][:3,3]
                axis=bones[side.title()+"Hand"][:3,3]-elbow
                axis/=np.linalg.norm(axis)
                baked_skin=[replay(c,bones) for c in skin]
                panels=[np.vstack(baked_skin[j:j+3]) for j in range(4,28,3)]
                assert all(len(p)==420 for p in panels)
                travel=np.linalg.norm(panels[-1]-panels[0], axis=1).max()
                assert .045 < travel < .110, "panels do not open"
                assert all(np.linalg.norm(p-q,axis=1).max()>.0001 for p,q in zip(panels,panels[1:]))
                points=np.vstack([*baked_skin[:4],panels[-1]])-elbow
                along=points@axis
                radial=np.linalg.norm(points-along[:,None]*axis,axis=1)
                extent=radial[along<.10].max()
                print(body,side,"elbow radius (mm)",round(1000*extent,2))
                assert .070 < extent < .100, "unexpected elbow geometry"
                assert (along>.35).sum()>1000, "missing hand geometry"
        for bones in recorded(fixture):
            # Compare actual weighted vertices at the moving joint to the edge, never static shell vertices.
            baked = {k: [replay(c,bones) for c in part] for k,part in parts.items()}
            def visible(k, i):
                mask = masks[k][i]
                if k == "mech":
                    mask &= ~masks[k][(i+1)%8]
                return np.vstack([v for j,v in enumerate(baked[k]) if mask & (1 << j)])
            gaps = []
            for i in range(8):
                edge, mech = visible("edge",i), visible("mech",i)
                # A subset bounds the true minimum from above. Keep the test independent of SciPy.
                distance = min(np.min(np.linalg.norm(mech-e, axis=1)) for e in edge[::45])
                gaps.append(round(float(distance)*1000, 2))
            print(side, "joint gaps (mm), upper bounds", gaps)
            assert max(gaps) < 8, "detached blade"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("check", type=Path)
    parser.add_argument("--fixture", type=Path, default=Path("build/mantis-050-reference/tools/vrik_tests/fixtures/mantis"))
    args = parser.parse_args()
    test(args.check, args.fixture)
