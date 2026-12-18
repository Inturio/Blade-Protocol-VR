"""Bind the graded finish mesh to 2.51 katana templates through ArchiveXL."""
import argparse
from copy import deepcopy
from hashlib import sha256
from pathlib import Path
from build_mantis_hybrid_assets import cname, make_world_visual, read_json, run, write_json

NAME = "PhysicalCombatOverhaulVRMantisKatana"
MESH = r"pco_vr\katana\finish.mesh"


def smoke_rows(doc):
    particle, = doc["Data"]["EmbeddedFiles"]
    emitters = particle["Content"]["emitters"]
    assert len(emitters) == 2
    for item in emitters:
        e = item["Data"]
        box, = [v["Data"] for v in e["modules"] if v["Data"]["$type"] == "CParticleInitializerSpawnBox"]
        assert box["isEnabled"] and not box["surfaceOnly"] and not box["worldSpace"]
        yield e, e["renderResourceBlob"]["Data"]["header"]["emitterInfo"], box["extents"]["Data"]["value"]


SMOKE = {"tip_smoke": .090, "mid_smoke": .145, "edge_smoke": .212}


def line_smoke(doc, name, half):
    # Local +Y follows the measured segment. Retain the native initializer types.
    particle, = doc["Data"]["EmbeddedFiles"]
    track, = [t["Data"]["particleSystem"] for t in doc["Data"]["RootChunk"]["events"] if "particleSystem" in t["Data"]]
    assert track["Flags"] == "Embedded" and track["DepotPath"] == particle["FileName"]
    track["DepotPath"]["$value"] = particle["FileName"]["$value"] = rf"pco_vr\katana\{name}.particle"
    for (e, baked, box), (lo, hi, cap) in zip(smoke_rows(doc), [(18, 24, 24), (42, 60, 42)]):
        box.update(X=.009, Y=half, Z=.004)
        assert e["keepSimulationLocal"] == baked["keepSimulationLocal"] == 1
        e["maxParticles"] = baked["maxParticles"] = cap
        e["lods"][0]["birthRate"]["Data"].update(min=lo, max=hi)
        baked["lods"][0]["birthRate"] = [lo, hi]
    return doc


TEXTURES = {
    "blood_1.xbm": "7da88587c7780e1f7f8ed5f092a99d465e173304e9e21eabef3514e9ce3de6bb",
    "blood_2.xbm": "f503b576dec21fb8dc3efcbb7285ecc7a8acacddd1ce3989472bee1a98ec1627",
    "blood_3.xbm": "423bb4c2cf424965463ce61dd97b0bb1e4975394bc3fc84d9d093c622676cee6",
    "heat_mask_1.xbm": "131f1314666d2c06f6194d8241d40bcdb035265e11ffc1a7f509922511725d73",
    "heat_dist_1.xbm": "052309d88e817b6072ef1f4327d4b297dc1562b0d7cc34bfbbcaca667713a62c",
    "heat_mask_2.xbm": "919f769a81d55b25187dd467607cb027b5b68e45a13c516f268cddd2d4350d6c",
    "heat_dist_2.xbm": "e57836e7ef5615db1c6e330c8ea40f808629dc7fafe4b1803a3791e0cdd76512",
    "heat_mask_3.xbm": "5ed3bbe982ceeea0608fe739f83d2a200c88d50f7c734af57e7785313bc691b9",
    "heat_dist_3.xbm": "821f1e9c03714e2e331fc31bead20c6726dd60ab308a6babed64b4d8fed08b8f",
    "heat_mask_4.xbm": "691c48a76e3d9330bd6fa849ffb4d73ee503615e4321cd6a5df1d6128a8a4275",
    "heat_dist_4.xbm": "ce7c75a291ae89b666511b768543fa0d9607477c52c05ab05b558cb662107727",
    "heat_mask_5.xbm": "bec41e2fef8c1feb974f88beb9b353e7f499707789017fc27b8ae2c394d88cfa",
    "heat_dist_5.xbm": "a4f982d2ac7dc67c860759b69485748cccdbe2acdd0b491f75b0b6b30a862ca2",
    "heat_mask_6.xbm": "c07c40d32eeb4084863b3439c02408a0ccc09e61d847eaf457776491232b1a90",
    "heat_dist_6.xbm": "0902a972dbbde0309a4fcd1f7a9c539e57aa38772af2a5ce410065ae33fd40c5",
    "heat_mask_7.xbm": "e66b7916aa3ca3318a827a881dcaa92bf209f4f05ed7cad3358342d22f21e883",
    "heat_dist_7.xbm": "6f9505c4fe0f2e70a7b7fdef5b49cdd315d0e6e766e77842a86cf3d21bd4febe",
    "heat_mask_8.xbm": "91345a9b1d6be1f815b790f959ad32333f422300b86255a398cdea0d1bdc273b",
    "heat_dist_8.xbm": "12d5bebeb0a42d496354cd23eec16d01b42df8ab200d150f09948667d3784868",
}


def build(cli, donor, mesh, refs, serialized, work, smoke):
    checks = [
        (smoke, "2de76ca39dce55b19162df2ca10747bddc7345ea421b49be4228b8e506fb9f4e"),
        (serialized / "w_katana__grip1.ent.json", "2de11f5931c115e59ff0e77f6e567f438a32d512e2087dc57b888606638c4e80"),
        (cli, "d7ba3ce3fcd479dcc3e608627e549007879fae307587b973d7a0a2acd2c5267b"),
        (donor, "3479720d5b7c56a723fa8bb542fc1390a752f62fc31ded47ec8e9dc5ebc040f8"),
        (mesh, "657459761cae2c11f193ed8a85a652cf6eca204e4eb0f21b08896d0445b63553"),
    ] + [(mesh.with_name(name), digest) for name, digest in TEXTURES.items()]
    for src, digest in checks:
        if sha256(src.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Unexpected input {src.name}")

    pack = work / NAME
    out = pack / "pco_vr" / "katana"
    edits, check = work / "edits", work / "check"
    for folder in (out, edits, check):
        folder.mkdir(parents=True, exist_ok=False)
    (out / "finish.mesh").write_bytes(mesh.read_bytes())
    for name in TEXTURES:
        (out / name).write_bytes(mesh.with_name(name).read_bytes())
    extras = {"surface.ent": make_world_visual(read_json(donor), MESH, mask=0)}
    for name, half in SMOKE.items():
        extras[name + ".effect"] = line_smoke(read_json(smoke), name, half)
    for name, doc in extras.items():
        src = edits / (name + ".json")
        write_json(src, doc)
        run(cli, "convert", "deserialize", src, "-o", out)
    # Group variants by the same component that carries the original shadow.
    # No stock model, texture, entity or script is included in the output.
    targets = {}
    for path in sorted(refs.rglob("w_katana*.ent")):
        if "_decal_" in path.name:
            continue
        stock = read_json(serialized / (path.name + ".json"))["Data"]["RootChunk"]
        assert stock["entity"]["Data"]["$type"] == "gameweaponObject"
        chunks = stock["compiledData"]["Data"]["Chunks"]
        if path.name == "w_katana__grip1.ent":
            assert any(c["$type"] == "entAnimatedComponent" and c["name"] == cname("Grip") for c in chunks)
            targets["Grip"] = [str(path.relative_to(refs))]
            continue
        parent, = [c["parentTransform"]["Data"]["bindName"]["$value"] for c in chunks
                   if c["$type"] == "entMeshComponent" and c.get("parentTransform")]
        assert any(c["$type"] == "entSkinnedMeshComponent" and c["name"]["$value"] == parent for c in chunks)
        target = path.relative_to(refs).as_posix().replace("/", "\\")
        targets.setdefault(parent, []).append(target)
    assert len(targets) == 6 and sum(map(len, targets.values())) == 9

    lines = ["resource:", "  patch:"]
    names = {}
    for index, (parent, paths) in enumerate(sorted(targets.items())):
        name = f"edge_{index}.ent"
        names[name] = parent
        doc = make_world_visual(read_json(donor), MESH, mask=0)
        root = doc["Data"]["RootChunk"]
        pkg = root["compiledData"]["Data"]
        c = pkg["Chunks"][1]
        c["name"] = cname("pco_katana_root" if parent == "Grip" else "pco_katana_finish")
        c["id"] = str(int.from_bytes(sha256(("bpvr_finish_" + parent).encode()).digest()[:8], "little"))
        c["renderingPlane"] = "RPl_Weapon"
        c["objectTypeID"] = "ROT_Weapon"
        c["parentTransform"] = {"HandleId": "10", "Data": {
            "$type": "entHardTransformBinding", "bindName": cname(parent), "slotName": cname("None"), "enabled": 1}}
        pkg["CruidDict"]["1"] = c["id"]
        root["components"] = [deepcopy(c)]
        root["components"][0]["parentTransform"] = {"HandleRefId": "10"}
        src = edits / (name + ".json")
        write_json(src, doc)
        run(cli, "convert", "deserialize", src, "-o", out)
        lines += [rf"    pco_vr\katana\{name}:", "      props: [components, resolvedDependencies]",
                  "      targets:"] + ["        - " + p for p in paths]
    run(cli, "pack", pack, "-o", work)
    archive = work / (NAME + ".archive")
    xl = work / (NAME + ".archive.xl")
    xl.write_text("\n".join(lines)+"\n", encoding="utf-8", newline="\n")
    run(cli, "extract", archive, "-o", check)
    assert (check / MESH).read_bytes() == mesh.read_bytes()
    assert {p.name for p in check.rglob("*.ent")} == names.keys() | {"surface.ent"}
    run(cli, "convert", "serialize", check / "pco_vr" / "katana", "-o", check)
    for name in TEXTURES:
        assert (check / "pco_vr" / "katana" / name).read_bytes() == (out / name).read_bytes()
    for name, half in SMOKE.items():
        for e, baked, box in smoke_rows(read_json(check / (name + ".effect.json"))):
            assert abs(box["Y"] - half) < .0001 and box["X"] < .01
            assert e["maxParticles"] == baked["maxParticles"] and baked["lods"][0]["birthRate"][0] >= 18
    root = read_json(check / "surface.ent.json")["Data"]["RootChunk"]
    for c in (root["components"][0], root["compiledData"]["Data"]["Chunks"][1]):
        assert c["name"] == cname("pco_mantis_visual") and c["chunkMask"] == "0"
        assert not c.get("parentTransform") and c["mesh"]["DepotPath"]["$value"] == MESH
    for name, parent in names.items():
        doc = read_json(check / (name + ".json"))["Data"]["RootChunk"]
        c, = doc["components"]
        baked, = doc["compiledData"]["Data"]["Chunks"][1:]
        assert c["name"] == baked["name"] == cname("pco_katana_root" if parent == "Grip" else "pco_katana_finish")
        assert c["id"] == baked["id"] and c["chunkMask"] == baked["chunkMask"] == "0"
        assert c["mesh"]["DepotPath"]["$value"] == MESH and c["renderingPlane"] == "RPl_Weapon"
        assert baked["parentTransform"]["Data"]["bindName"] == cname(parent)
        assert c["parentTransform"]["HandleRefId"] == baked["parentTransform"]["HandleId"]
    for p in archive, xl:
        print(p.name, sha256(p.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("cli", "donor", "mesh", "refs", "serialized", "work", "smoke"):
        parser.add_argument(key, type=Path)
    build(**{k: p.resolve() for k, p in vars(parser.parse_args()).items()})
