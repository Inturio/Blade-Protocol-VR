"""Complète l'archive de build_katana_bindings.py avec les deux plats des couteaux."""
from argparse import ArgumentParser
from copy import deepcopy
from hashlib import sha256
from pathlib import Path
from struct import pack_into, unpack_from

from build_mantis_hybrid_assets import GlbWriter, cname, read_json, respath, run, write_json

NAME = "PhysicalCombatOverhaulVRMantisKatana"
DEPOT = Path("pco_vr/katana")
CLI_HASH = "d7ba3ce3fcd479dcc3e608627e549007879fae307587b973d7a0a2acd2c5267b"
BASE_HASH = "63332cea927473fcec3af99603316ba88e7679baabba60cfe4dd2ef0e18d05d0"
RESULT_HASH = "6aa8ad0ed63aaebd8b702122b1b8214c78c3e990441961c59db42b7317b65581"
# Dimensions en mm relevées sur les couteaux du jeu 2.51 (build/claude-24/mesh).
# Distance à la poignée, dos et fil vus dans le repère du modèle, demi-épaisseur.
PROFILES = {
    "combat": [(48,-16,19,4),(86,-16,19,4),(120,-16,20,4),(145,-16,17,4),
               (161,-16,12,3.8),(177,-16,6,2.4),(188,-16,-2,1.3),(200,-17,-15,.4)],
    "short": [(47,-12,14,3.5),(104,-12,14,3.5),(146,-11,11,3.3),
              (163,-9,7,2.6),(176,-7,1,1.5),(181,-5,-3,.5)],
    "toxin": [(49,-18,18,4.6),(82,-19,20,5),(132,-19,18,4.4),
              (156,-16,15,4.4),(179,-11,10,4),(196,-6,5,2.6),(207,-1,1,.6)],
    "tanto": [(48,-15,8,3.1),(109,-15,7,3.1),(146,-16,5,3.1),
              (168,-16,2,2.9),(187,-18,-6,2.2),(202,-20,-18,.4)],
    "chef": [(54,-14,19,3.1),(119,-15,17,3.1),(167,-17,13,3),
             (201,-18,6,2.6),(224,-19,-6,1.6),(237,-20,-17,.5)],
}


def facet(writer, rows, side, index):
    # Le repère glTF emploie +Y pour la longueur et -Z pour le fil.
    pos, normals, tangents, uv, indices = [], [], [], [], []
    for j, (length, back, edge, depth) in enumerate(rows):
        t = (length - rows[0][0]) / (rows[-1][0] - rows[0][0])
        for v, thickness in ((.015,.80), (.28,1.), (.50,1.), (.80,.89), (.99,.38)):
            pos.append([side * (depth * thickness + .65) * .001, length * .001,
                        -(back + (edge - back) * v) * .001])
            normals.append([side, 0., 0.])
            tangents.append([0., 1., 0., side])
            uv.append([.02 + .96*t, v])
        if j:
            for a in range(len(pos)-10, len(pos)-6):
                for tri in ((a,a+5,a+1), (a+1,a+5,a+6)):
                    indices.extend(tri if side<0 else reversed(tri))
    name = f"submesh_{index:02d}_LOD_1"
    attrs = {k: writer.accessor(x, kind, 5126, 34962, bounds=k=="POSITION")
             for k, x, kind in (("POSITION",pos,"VEC3"), ("NORMAL",normals,"VEC3"),
                               ("TANGENT",tangents,"VEC4"), ("TEXCOORD_0",uv,"VEC2"))}
    primitive = {"attributes":attrs, "indices":writer.accessor(indices,"SCALAR",5123,34963), "material":0}
    writer.spec["meshes"].append({"name":name, "primitives":[primitive]})
    writer.node({"name":name, "mesh":index})


def surface(doc, path):
    root = doc["Data"]["RootChunk"]
    for c in (root["components"][0], root["compiledData"]["Data"]["Chunks"][1]):
        c["renderingPlane"], c["objectTypeID"] = "RPl_Weapon", "ROT_Weapon"
        c["mesh"]["DepotPath"] = respath(path)
    for dep in root["resolvedDependencies"]:
        if dep.get("DepotPath") == respath(r"pco_vr\katana\finish.mesh"):
            dep["DepotPath"] = respath(path)
    return doc


def crc64(data):
    """CRC-64/XZ de la table des entrées RED4."""
    mask = 0xffffffffffffffff
    crc = mask
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xc96c5795d7870f42 if crc & 1 else 0)
    return crc ^ mask


def normalize(data):
    # WolvenKit inscrit l'heure courante pour chaque entrée, indépendamment de
    # la date des fichiers. Figer ces dates uniquement après contrôle du CRC.
    raw = bytearray(data)
    if raw[:8] != b"RDAR\x0c\x00\x00\x00":
        raise ValueError("Format RDAR inconnu")
    offset, size = unpack_from("<QI", raw, 8)
    start, end = offset + 16, offset + size
    count, spans, deps = unpack_from("<III", raw, start)
    if size != 28 + count*56 + spans*16 + deps*8 or end > len(raw):
        raise ValueError("Taille de la table inattendue")
    if unpack_from("<Q", raw, offset + 8)[0] != crc64(raw[start:end]):
        raise ValueError("CRC64 invalide")
    for i in range(count):
        pack_into("<Q", raw, start + 12 + i*56 + 8, 132223104000000000)
    pack_into("<Q", raw, offset + 8, crc64(raw[start:end]))
    return raw


def build(cli, archive, work):
    if not __debug__ or sha256(cli.read_bytes()).hexdigest() != CLI_HASH:
        raise ValueError("Utiliser WolvenKit 10.0.0-beta.1 et les contrôles Python actifs")
    source = archive.read_bytes()
    if sha256(source).hexdigest() != BASE_HASH:
        # Relance sur l'archive déjà complétée, y compris si seules ses dates diffèrent.
        finished = normalize(source)
        if sha256(finished).hexdigest() != RESULT_HASH:
            raise ValueError("Archive source inattendue")
        check = work / "check"
        check.mkdir(exist_ok=False, parents=True)
        target = work / (NAME + ".archive")
        if archive != target:
            target.write_bytes(finished)
        return verify(cli, target, check)
    pack, raw, edit, check = (work / s for s in (NAME, "raw", "edit", "check"))
    for d in (pack, raw, edit, check):
        d.mkdir(exist_ok=False, parents=True)
    run(cli, "extract", archive, "-o", pack)
    dest = pack / DEPOT
    run(cli, "convert", "serialize", dest / "finish.mesh", "-o", raw)
    run(cli, "convert", "serialize", dest / "surface.ent", "-o", raw)
    template = read_json(raw / "surface.ent.json")
    write_json(edit / "surface.ent.json", surface(deepcopy(template), r"pco_vr\katana\finish.mesh"))
    doc = read_json(raw / "finish.mesh.json")
    root = doc["Data"]["RootChunk"]
    mat = root["localMaterialBuffer"]
    for key in ("materials", "rawDataHeaders"):
        mat[key] = mat[key][:3]
    root["materialEntries"] = root["materialEntries"][:3]
    names = [entry["name"] for entry in root["materialEntries"]]
    assert names == [cname("pco_blood_" + n) for n in ("light","medium","on")]
    root["appearances"][0]["Data"]["chunkMaterials"] = names * 2
    for model, rows in PROFILES.items():
        name = "knife_" + model
        writer = GlbWriter()
        del writer.spec["skins"]
        for i in range(6):
            facet(writer, rows, -1 if i<3 else 1, i)
        writer.write(raw / (name + ".glb"))
        write_json(raw / (name + ".mesh.json"), doc)
        write_json(edit / (name + ".ent.json"), surface(deepcopy(template), rf"pco_vr\katana\{name}.mesh"))
    (raw / "surface.ent.json").rename(work / "donor.ent.json")
    (raw / "finish.mesh.json").rename(work / "donor.mesh.json")
    run(cli, "convert", "deserialize", raw, "-o", raw)
    for mesh in raw.glob("*.glb"):
        run(cli, "import", mesh, "-o", raw, "-k", import_one=True)
    baked = work / "baked"
    baked.mkdir()
    for path in raw.glob("*.mesh"):
        path.rename(baked / path.name)
    run(cli, "convert", "serialize", baked, "-o", edit)
    for path in edit.glob("*.mesh.json"):
        cooked = read_json(path)
        cooked["Data"]["RootChunk"]["appearances"][0]["Data"]["chunkMaterials"] = names*2
        write_json(path, cooked)
    run(cli, "convert", "deserialize", edit, "-o", dest)
    run(cli, "pack", pack, "-o", work)
    target = work / (NAME + ".archive")
    target.write_bytes(normalize(target.read_bytes()))
    verify(cli, target, check, dest)


def verify(cli, target, check, dest=None):
    assert sha256(target.read_bytes()).hexdigest() == RESULT_HASH
    names = [cname("pco_blood_" + n) for n in ("light","medium","on")]
    run(cli, "extract", target, "-o", check)
    run(cli, "convert", "serialize", check / DEPOT, "-o", check)
    for old in (dest.iterdir() if dest else ()):
        assert old.read_bytes() == (check / DEPOT / old.name).read_bytes()
    for model in PROFILES:
        name = "knife_" + model
        cooked = read_json(check / (name + ".mesh.json"))["Data"]["RootChunk"]
        assert not cooked["boneNames"] and len(cooked["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]) == 6
        assert cooked["appearances"][0]["Data"]["chunkMaterials"] == names*2
        assert len(cooked["localMaterialBuffer"]["materials"]) == 3
        ent = read_json(check / (name + ".ent.json"))["Data"]["RootChunk"]
        for c in (ent["components"][0], ent["compiledData"]["Data"]["Chunks"][1]):
            assert c["mesh"]["DepotPath"] == respath(rf"pco_vr\katana\{name}.mesh")
            assert c["chunkMask"] == "0" and c["renderingPlane"] == "RPl_Weapon"
    print("Round-trip OK", target.name, sha256(target.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    for key in ("cli", "archive", "work"):
        parser.add_argument(key, type=Path)
    build(**{k: p.resolve() for k, p in vars(parser.parse_args()).items()})
