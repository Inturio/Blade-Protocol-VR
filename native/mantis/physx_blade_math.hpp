#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace pco::physx {

struct Vec3 {
    float x = 0.f, y = 0.f, z = 0.f;
};

struct Quat {
    float x = 0.f, y = 0.f, z = 0.f, w = 1.f;
};

struct PxTransform {
    Quat q{};
    Vec3 p{};
};
static_assert(sizeof(PxTransform) == 28);

struct PxBounds {
    float lo[3]{};
    float hi[3]{};
};

struct PxBoxGeometry {
    int32_t kind = 3; // GEOM_BOX
    float half[3]{};
};

struct PxCapsuleGeometry {
    int32_t kind = 2; // GEOM_CAPSULE
    float radius = 0.f;
    float halfHeight = 0.f;
};

inline bool finite3(const Vec3& v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

inline bool finiteQ(const Quat& q) {
    return std::isfinite(q.x) && std::isfinite(q.y) && std::isfinite(q.z) && std::isfinite(q.w);
}

inline Vec3 operator+(const Vec3& a, const Vec3& b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 operator-(const Vec3& a, const Vec3& b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 operator*(const Vec3& v, float s) { return {v.x * s, v.y * s, v.z * s}; }

inline float dot3(const Vec3& a, const Vec3& b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline float len3(const Vec3& v) { return std::sqrt(dot3(v, v)); }

inline Vec3 cross3(const Vec3& a, const Vec3& b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}

inline Vec3 norm3(const Vec3& v, Vec3 fallback = {1.f, 0.f, 0.f}) {
    const float n = len3(v);
    return n > 1e-6f ? Vec3{v.x / n, v.y / n, v.z / n} : fallback;
}

inline Vec3 clampLen3(const Vec3& v, float maxLen) {
    const float n = len3(v);
    return (n > maxLen && n > 1e-6f) ? v * (maxLen / n) : v;
}

inline bool qnorm(Quat& q) {
    if (!finiteQ(q)) return false;
    const float n = std::sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (n < 1e-6f) return false;
    q.x /= n; q.y /= n; q.z /= n; q.w /= n;
    return true;
}

inline Quat qconj(const Quat& q) { return {-q.x, -q.y, -q.z, q.w}; }

inline Quat qmul(const Quat& a, const Quat& b) {
    return {
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
    };
}

inline Vec3 qrot(const Quat& q, const Vec3& v) {
    const Vec3 u{q.x, q.y, q.z};
    const Vec3 t = cross3(u, v) * 2.f;
    return v + t * q.w + cross3(u, t);
}

inline Quat qfromAxisAngle(const Vec3& axis, float rad) {
    const float half = rad * .5f;
    const float s = std::sin(half);
    return {axis.x * s, axis.y * s, axis.z * s, std::cos(half)};
}

// Quaternion minimal alignant l'axe +X local vers le vecteur unitaire `dir`.
inline Quat qfromUnitXTo(const Vec3& dir) {
    const Vec3 d = norm3(dir, {1.f, 0.f, 0.f});
    const float c = d.x;
    if (c > .9999f) return {0.f, 0.f, 0.f, 1.f};
    if (c < -.9999f) return {0.f, 0.f, 1.f, 0.f};
    const Vec3 axis = cross3({1.f, 0.f, 0.f}, d);
    Quat q{axis.x, axis.y, axis.z, 1.f + c};
    qnorm(q);
    return q;
}

inline Quat qslerp(const Quat& a, Quat b, float t) {
    t = std::clamp(t, 0.f, 1.f);
    float d = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    if (d < 0.f) {
        b = {-b.x, -b.y, -b.z, -b.w};
        d = -d;
    }
    if (d > .9995f) {
        Quat out{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t, a.w + (b.w - a.w) * t};
        qnorm(out);
        return out;
    }
    const float theta = std::acos(std::clamp(d, -1.f, 1.f));
    const float s = std::sin(theta);
    const float w0 = std::sin((1.f - t) * theta) / s;
    const float w1 = std::sin(t * theta) / s;
    Quat out{a.x * w0 + b.x * w1, a.y * w0 + b.y * w1, a.z * w0 + b.z * w1, a.w * w0 + b.w * w1};
    qnorm(out);
    return out;
}

inline float qAngleRad(const Quat& q) {
    const float w = std::clamp(std::abs(q.w), 0.f, 1.f);
    const float v = std::sqrt(q.x * q.x + q.y * q.y + q.z * q.z);
    return 2.f * std::atan2(v, w);
}

// Borne un quaternion delta à un angle maximal `maxRad` (<= 28 deg pour ne pas tordre l'avant-bras VRIK).
inline Quat qClampAngle(Quat dq, float maxRad) {
    if (dq.w < 0.f) dq = {-dq.x, -dq.y, -dq.z, -dq.w};
    const float v = std::sqrt(dq.x * dq.x + dq.y * dq.y + dq.z * dq.z);
    const float angle = 2.f * std::atan2(v, dq.w);
    if (angle <= maxRad || v < 1e-6f) return dq;
    const float s = std::sin(maxRad * .5f) / v;
    return {dq.x * s, dq.y * s, dq.z * s, std::cos(maxRad * .5f)};
}

// Vitesse angulaire (rad/s) ramenant `from` vers `to` en `dt` secondes.
inline Vec3 qAngularVelocity(const Quat& from, const Quat& to, float dt) {
    if (dt < 1e-4f) return {};
    Quat dq = qmul(to, qconj(from));
    if (dq.w < 0.f) dq = {-dq.x, -dq.y, -dq.z, -dq.w};
    const float v = std::sqrt(dq.x * dq.x + dq.y * dq.y + dq.z * dq.z);
    if (v < 1e-6f) return {};
    const float angle = 2.f * std::atan2(v, dq.w);
    const float scale = angle / (v * dt);
    return {dq.x * scale, dq.y * scale, dq.z * scale};
}

// Capsule cinématique d'un membre/torse de PNJ vivant (Phase 2).
struct NpcCapsuleSpec {
    Vec3 a{};
    Vec3 b{};
    float radius = 0.f;
    uint8_t meetMask = 0; // bit 0 = lame gauche, bit 1 = lame droite
};

inline bool computeCapsulePose(const Vec3& a, const Vec3& b, float radius,
                               PxTransform& outPose, float& outHalfHeight) {
    if (!finite3(a) || !finite3(b) || !std::isfinite(radius) || radius < .015f || radius > .45f) return false;
    const Vec3 d = b - a;
    const float len = len3(d);
    if (!std::isfinite(len) || len > 1.8f) return false;
    outPose.p = (a + b) * .5f;
    outPose.q = len > 1e-4f ? qfromUnitXTo(d * (1.f / len)) : Quat{0.f, 0.f, 0.f, 1.f};
    outHalfHeight = std::max(.002f, len * .5f);
    return true;
}

// Géométrie composée 6 segments mesurée sur les maillages réels a0_003_{ma,wa}__mantisblade_{left,right}_blade.glb
// dans le repère local exact de blade03_JNT (+X vers la pointe à gauche, -X à droite, Y = épaisseur, Z = hauteur).
// Dans PhysX 3.4, la butée dure s'effectue à restOffset = 0 (contactOffset = 2 mm sert uniquement à la détection
// précoce) : les demi-dimensions correspondent donc EXACTEMENT à la surface d'acier visible (0,00 mm médiane,
// 0,00 mm p90, 0,48 mm p95 sur l'ensemble des 4 480 sommets de la lame, pointe acier exacte 3,6 × 15,0 mm).
inline constexpr size_t BladeSegmentCount = 6;

struct BladeSegmentBox {
    Vec3 center{};
    float half[3]{};
};

// Quaternions de blade03_JNT dans le repère avant-bras `mount_frame` (MantisDeployment.hpp:28, 55).
inline constexpr Quat Blade3MountRot[2] = {
    {0.0816022771f, 0.0867413841f, -0.68721317f, -0.71662756f},
    {-0.71662905f, 0.687214357f, 0.0867321154f, -0.0815890509f}
};

// Décalage nominal blade03_JNT - WRIST_ANCHOR dans le repère avant-bras `mount_frame` (échelle 1.0).
inline constexpr Vec3 Blade3MountOffsetNominal[2] = {
    {-0.05091551f, 0.00055564f, 0.19858003f},
    {0.05091230f, 0.00055784f, 0.19857744f}
};

struct BladeCompoundSpec {
    std::array<BladeSegmentBox, BladeSegmentCount> boxes{};
    Vec3 localCom{};
    bool katana = false;
    float scale = 1.f;
    bool valid = false;
};

// L'axe longitudinal commun aux rails et au moteur est +X à gauche, -X à droite.
// Le profil du katana va de la garde au slot Impact. Le manche reste dans la main
// du port. Les longueurs des six tronçons suivent w_katana__common, profil P1.
// Les couteaux (16 à 21 cm) prennent le même profil, à leur longueur.
inline BladeCompoundSpec buildKatanaCompoundSpec(int side, float length) {
    BladeCompoundSpec spec{};
    if ((side != 0 && side != 1) || !std::isfinite(length) || length < .08f || length > 1.20f) return spec;
    constexpr float stops[]{0.f, .066f, .236f, .403f, .604f, .837f, 1.f};
    constexpr float halfHeight[]{.017f, .016f, .016f, .015f, .013f, .010f};
    const float sign = side == 0 ? 1.f : -1.f;
    spec.scale = length / .643f;
    const float root = -.235f * spec.scale;
    for (size_t i = 0; i < BladeSegmentCount; ++i) {
        const float mid = (stops[i] + stops[i+1]) * .5f;
        // La courbure est exprimée par rapport à la corde garde-pointe.
        const float curve = .04f * mid * (1.f - mid) * length;
        spec.boxes[i] = {{sign * (root + length * mid), curve, 0.f},
                         {length * (stops[i+1] - stops[i]) * .5f, halfHeight[i], .005f}};
    }
    spec.localCom = {sign * (root + .39f * length), .006f, 0.f};
    spec.katana = spec.valid = true;
    return spec;
}

inline BladeCompoundSpec buildMantisCompoundSpec(int32_t side, float deployScale = 1.f) {
    BladeCompoundSpec out{};
    if (side != 0 && side != 1) return out;
    const float sc = std::clamp(std::isfinite(deployScale) ? deployScale : 1.f, .5f, 2.0f);
    const float sx = side == 0 ? 1.f : -1.f;
    const float sz = side == 0 ? 1.f : -1.f;

    // 6 segments jointifs couvrant 100 % de la lame visible [-235..+408 mm] à restOffset = 0 :
    // Note : le poignet se trouve à Z = -188,4 mm dans blade03_JNT, donc le segment 0 reste 14 cm au-dessus du poignet.
    // Épaisseur cœur minimale 8–9 mm sur l'avant et la pointe (seulement +2 mm par face) afin qu'à 60 Hz deux
    // pointes en mouvement ne puissent jamais traverser leur plan médian en une trame (anti-tunneling PhysX 3.4).
    //   0: garde arrière     [-235..-133 mm] 21,0 × 56,0 mm
    //   1: racine lame       [-133..-40 mm]  25,0 × 41,0 mm
    //   2: corps principal   [-40..+90 mm]   22,0 × 37,0 mm
    //   3: lame médiane      [+90..+245 mm]  10,6 × 29,0 mm
    //   4: lame avant        [+245..+355 mm]  9,0 × 22,0 mm (cœur anti-tunneling)
    //   5: pointe aiguille   [+355..+408 mm]  8,0 × 15,0 mm (cœur anti-tunneling)
    constexpr std::array<BladeSegmentBox, BladeSegmentCount> LeftNominal = {{
        {{-0.1840f, 0.f, -0.0180f}, {0.0510f, 0.0105f, 0.0280f}},
        {{-0.0865f, 0.f, -0.0055f}, {0.0465f, 0.0125f, 0.0205f}},
        {{+0.0250f, 0.f, +0.0010f}, {0.0650f, 0.0110f, 0.0185f}},
        {{+0.1675f, 0.f, -0.0010f}, {0.0775f, 0.0053f, 0.0145f}},
        {{+0.3000f, 0.f, -0.0020f}, {0.0550f, 0.0045f, 0.0110f}},
        {{+0.3815f, 0.f, -0.0045f}, {0.0265f, 0.0040f, 0.0075f}},
    }};

    for (size_t i = 0; i < BladeSegmentCount; ++i) {
        const auto& src = LeftNominal[i];
        out.boxes[i].center = {src.center.x * sx * sc, src.center.y * sc, src.center.z * sz * sc};
        out.boxes[i].half[0] = std::max(.004f, src.half[0] * sc);
        out.boxes[i].half[1] = std::max(.0015f, src.half[1] * sc);
        out.boxes[i].half[2] = std::max(.0050f, src.half[2] * sc);
    }
    out.localCom = {0.035f * sx * sc, 0.f, -0.004f * sz * sc};
    out.scale = sc;
    out.valid = true;
    return out;
}

// Reconstruit exactement `mount_frame` (cyberware.rs:205-238) : +Y = axe avant-bras (Coude -> Poignet),
// +Z = normale dorsale du poignet projetée perpendiculairement à +Y. Totalement insensible à la flexion du poignet.
inline bool computeMountFrame(const Vec3& forearmPos, const Vec3& wristPos,
                              const Quat& handRot, const Vec3& dorsalInHand, Quat& outMount) {
    if (!finite3(forearmPos) || !finite3(wristPos) || !finiteQ(handRot) || !finite3(dorsalInHand)) return false;
    Vec3 axis = wristPos - forearmPos;
    const float axisLen = len3(axis);
    if (axisLen < .05f || axisLen > .75f) return false;
    axis = axis * (1.f / axisLen);

    Vec3 dorsal = qrot(handRot, dorsalInHand);
    dorsal = dorsal - axis * dot3(dorsal, axis);
    const float dorsalLen = len3(dorsal);
    if (dorsalLen < 1e-3f) return false;
    dorsal = dorsal * (1.f / dorsalLen);

    // Swing minimal de +Y vers `axis`
    const float cy = axis.y;
    Quat swing{0.f, 0.f, 0.f, 1.f};
    if (cy < -.9999f) {
        swing = {1.f, 0.f, 0.f, 0.f};
    } else if (cy < .9999f) {
        const Vec3 cr = cross3({0.f, 1.f, 0.f}, axis);
        swing = {cr.x, cr.y, cr.z, 1.f + cy};
        if (!qnorm(swing)) return false;
    }
    const Vec3 normal = qrot(swing, {0.f, 0.f, 1.f});
    const Vec3 cr2 = cross3(normal, dorsal);
    const float half = .5f * std::atan2(dot3(cr2, axis), dot3(normal, dorsal));
    const float sh = std::sin(half);
    const Quat turn{axis.x * sh, axis.y * sh, axis.z * sh, std::cos(half)};
    outMount = qmul(turn, swing);
    return qnorm(outMount);
}

struct ForearmBladeRig {
    Vec3 shoulderModel{};
    Vec3 forearmModel{};
    Vec3 elbowPoleModel{0.f, -1.f, 0.f};
    float upperArmLen = .28f;
    float foreArmLen = .26f;
    bool hasShoulder = false;
    Vec3 dorsalInHand{0.f, 0.f, 1.f};
    Quat mountBias{0.f, 0.f, 0.f, 1.f};
    Vec3 wristOffsetInMount{};
    float deployScale = 1.f;
    bool calibrated = false;
};

// Reconstruit analytiquement la position du coude brut (sans boucle de rétroaction VRIK) à partir de l'épaule fixe
// et de la position brute du contrôleur (loi des cosinus sur la chaîne 2-os UpperArm -> ForeArm -> Hand).
inline Vec3 reconstructRawElbow(const ForearmBladeRig& rig, const Vec3& rawWristModel) {
    if (!rig.hasShoulder || !finite3(rig.shoulderModel) || !finite3(rawWristModel)) {
        return rig.forearmModel;
    }
    const Vec3 sw = rawWristModel - rig.shoulderModel;
    const float rawDist = len3(sw);
    if (rawDist < .04f) return rig.forearmModel;
    const float l1 = std::clamp(rig.upperArmLen, .14f, .50f);
    const float l2 = std::clamp(rig.foreArmLen, .14f, .50f);
    const float minD = std::abs(l1 - l2) + .005f;
    const float maxD = (l1 + l2) - 1e-5f;
    const Vec3 dir = sw * (1.f / rawDist);
    if (rawDist >= maxD) {
        return rig.shoulderModel + dir * l1;
    }
    const float dist = std::clamp(rawDist, minD, maxD);
    Vec3 pole = rig.elbowPoleModel - dir * dot3(rig.elbowPoleModel, dir);
    const float poleLen = len3(pole);
    if (poleLen < 1e-3f) return rig.forearmModel;
    pole = pole * (1.f / poleLen);
    const float a = (l1 * l1 + dist * dist - l2 * l2) / (2.f * dist);
    const float h = std::sqrt(std::max(0.f, l1 * l1 - a * a));
    const Vec3 elbow = rig.shoulderModel + dir * a + pole * h;
    return finite3(elbow) ? elbow : rig.forearmModel;
}

// Calibre le repère rigide avant-bras <-> blade03_JNT à partir d'une trame FK cohérente en air libre (zéro boucle).
inline bool calibrateForearmBladeRig(int32_t side, const Vec3& shoulderModel, const Vec3& forearmModel,
                                     const Vec3& rawWristModel, const Quat& rawHandRotModel,
                                     const Vec3& blade3PosModel, const Quat& blade3RotModel,
                                     float deployScale, ForearmBladeRig& outRig) {
    if ((side != 0 && side != 1) || !finite3(forearmModel) || !finite3(rawWristModel)
        || !finiteQ(rawHandRotModel) || !finite3(blade3PosModel) || !finiteQ(blade3RotModel)) return false;
    Quat b3Rot = blade3RotModel;
    Quat hRot = rawHandRotModel;
    if (!qnorm(b3Rot) || !qnorm(hRot)) return false;
    Quat mountActual = qmul(b3Rot, qconj(Blade3MountRot[side]));
    if (!qnorm(mountActual)) return false;
    const Vec3 dorsalModel = qrot(mountActual, {0.f, 0.f, 1.f});
    const Vec3 dorsalLocal = norm3(qrot(qconj(hRot), dorsalModel), {0.f, 0.f, 1.f});
    const Vec3 offInMount = qrot(qconj(mountActual), blade3PosModel - rawWristModel);
    if (!finite3(offInMount) || len3(offInMount) > .55f) return false;

    outRig.forearmModel = forearmModel;
    outRig.dorsalInHand = dorsalLocal;
    outRig.wristOffsetInMount = offInMount;
    outRig.mountBias = {0.f, 0.f, 0.f, 1.f};
    Quat computedMount{};
    if (computeMountFrame(forearmModel, rawWristModel, hRot, dorsalLocal, computedMount)) {
        Quat bias = qmul(qconj(computedMount), mountActual);
        if (qnorm(bias)) {
            outRig.mountBias = qClampAngle(bias, 12.f * 3.14159265f / 180.f);
        }
    }
    outRig.deployScale = std::clamp(std::isfinite(deployScale) ? deployScale : 1.f, .5f, 2.0f);
    outRig.hasShoulder = false;
    if (finite3(shoulderModel)) {
        const float l1 = len3(forearmModel - shoulderModel);
        const float l2 = len3(rawWristModel - forearmModel);
        const Vec3 sw = rawWristModel - shoulderModel;
        const float swLen = len3(sw);
        if (l1 >= .14f && l1 <= .50f && l2 >= .14f && l2 <= .50f && swLen >= .05f) {
            outRig.shoulderModel = shoulderModel;
            outRig.upperArmLen = l1;
            outRig.foreArmLen = l2;
            const Vec3 dir = sw * (1.f / swLen);
            const Vec3 se = forearmModel - shoulderModel;
            const Vec3 perp = se - dir * dot3(se, dir);
            const float perpLen = len3(perp);
            if (perpLen > 1e-4f) {
                outRig.elbowPoleModel = perp * (1.f / perpLen);
            } else if (len3(outRig.elbowPoleModel) < .5f) {
                outRig.elbowPoleModel = norm3({side == 0 ? -.35f : .35f, -.75f, -.55f}, {0.f, -1.f, 0.f});
            }
            outRig.hasShoulder = true;
        }
    }
    outRig.calibrated = true;
    return true;
}

// Calcule la pose cible brute de `blade03_JNT` en espace modèle à partir du poignet brut et du coude analytique brut.
inline bool computeRawBlade3Model(int32_t side, const ForearmBladeRig& rig,
                                  const Vec3& rawWristModel, const Quat& rawHandRotModel,
                                  Vec3& outBlade3PosModel, Quat& outBlade3RotModel, Quat& outMountModel) {
    if ((side != 0 && side != 1) || !rig.calibrated) return false;
    const Vec3 rawElbow = reconstructRawElbow(rig, rawWristModel);
    Quat baseMount{};
    if (!computeMountFrame(rawElbow, rawWristModel, rawHandRotModel, rig.dorsalInHand, baseMount)) return false;
    outMountModel = qmul(baseMount, rig.mountBias);
    if (!qnorm(outMountModel)) return false;
    outBlade3PosModel = rawWristModel + qrot(outMountModel, rig.wristOffsetInMount);
    outBlade3RotModel = qmul(outMountModel, Blade3MountRot[side]);
    return finite3(outBlade3PosModel) && qnorm(outBlade3RotModel);
}

// Convertit la pose résolue de `blade03_JNT` par PhysX en pose poignet/orientation VRIK exacte :
// - La position du poignet (`outWristModel`) porte le blocage 3D complet et fait pivoter l'avant-bras par VRIK.
// - En empalement (`fullRotation == true`), l'orientation complète `dqMount` est transmise afin que `VRIK_SolveArm`
//   (qui oriente le coude via `combat_elbow = 1.0` selon `handRot`) maintienne la lame visuellement verrouillée dans
//   l'axe exact de la plaie (style Blade & Sorcery).
// - Sur les murs (`fullRotation == false`), `swingWeight` (0 = roulis seul, 0.80 = déviation avant-bras anti-enfoncement)
//   permet à `VRIK_SolveArm` d'incliner l'avant-bras hors du mur pour que la lame visuelle reste exactement sur la face
//   du mur au lieu de piquer dedans.
inline bool computeWristFromBlade3Model(int32_t side, const ForearmBladeRig& rig,
                                        const Vec3& solvedBlade3PosModel, const Quat& solvedBlade3RotModel,
                                        const Quat& rawMountModel, const Quat& rawHandRotModel,
                                        Vec3& outWristModel, Quat& outHandRotModel,
                                        bool fullRotation = false, float swingWeight = 0.f) {
    if ((side != 0 && side != 1) || !rig.calibrated || !finite3(solvedBlade3PosModel) || !finiteQ(solvedBlade3RotModel)) {
        return false;
    }
    Quat solvedMount = qmul(solvedBlade3RotModel, qconj(Blade3MountRot[side]));
    if (!qnorm(solvedMount)) return false;
    outWristModel = solvedBlade3PosModel - qrot(solvedMount, rig.wristOffsetInMount);
    Quat dqMount = qmul(solvedMount, qconj(rawMountModel));
    if (!qnorm(dqMount)) return false;
    if (dqMount.w < 0.f) dqMount = {-dqMount.x, -dqMount.y, -dqMount.z, -dqMount.w};
    if (fullRotation) {
        outHandRotModel = qmul(dqMount, rawHandRotModel);
        return finite3(outWristModel) && qnorm(outHandRotModel);
    }
    // Décomposition swing-twist autour de l'axe avant-bras (+Y de rawMountModel) :
    // garde toujours 100 % du twist et applique `swingWeight` du swing (pour que VRIK incline l'avant-bras hors du mur).
    const Vec3 forearmAxis = norm3(qrot(rawMountModel, {0.f, 1.f, 0.f}), {0.f, 1.f, 0.f});
    const float proj = dot3({dqMount.x, dqMount.y, dqMount.z}, forearmAxis);
    Quat twist{forearmAxis.x * proj, forearmAxis.y * proj, forearmAxis.z * proj, dqMount.w};
    if (!qnorm(twist)) twist = {0.f, 0.f, 0.f, 1.f};
    const float sw = std::clamp(swingWeight, 0.f, 1.f);
    if (sw > 1e-3f) {
        Quat swing = qmul(dqMount, qconj(twist));
        if (qnorm(swing)) {
            const Quat scaledSwing = qslerp({0.f, 0.f, 0.f, 1.f}, swing, sw);
            outHandRotModel = qmul(qmul(scaledSwing, twist), rawHandRotModel);
            return finite3(outWristModel) && qnorm(outHandRotModel);
        }
    }
    outHandRotModel = qmul(twist, rawHandRotModel);
    return finite3(outWristModel) && qnorm(outHandRotModel);
}

// Conservation du type historique pour les tests de repli géométrique 2-points.
struct BladeShapeSpec {
    PxTransform localPose{};
    float halfExtents[3]{.18f, .010f, .010f};
    bool valid = false;
};

inline BladeShapeSpec computeBladeShapeSpec(const Vec3& wristWorld, const Quat& wristRotWorld,
                                            const Vec3& baseWorld, const Vec3& tipWorld) {
    BladeShapeSpec out{};
    if (!finite3(wristWorld) || !finiteQ(wristRotWorld) || !finite3(baseWorld) || !finite3(tipWorld)) return out;
    const Vec3 seg = tipWorld - baseWorld;
    const float fullLen = len3(seg);
    if (fullLen < .12f || fullLen > 1.2f) return out;
    const Vec3 dirW = seg * (1.f / fullLen);
    const float trim = std::min(.07f, fullLen * .20f);
    const Vec3 effBase = baseWorld + dirW * trim;
    const float effLen = std::clamp(fullLen - trim, .12f, .80f);
    const Vec3 midW = effBase + dirW * (effLen * .5f);
    const Quat invW = qconj(wristRotWorld);
    const Vec3 localMid = qrot(invW, midW - wristWorld);
    if (len3(localMid) > .85f) return out;
    const Vec3 localAxis = norm3(qrot(invW, dirW), {1.f, 0.f, 0.f});
    out.localPose.p = localMid;
    out.localPose.q = qfromUnitXTo(localAxis);
    out.halfExtents[0] = effLen * .5f;
    out.halfExtents[1] = .010f;
    out.halfExtents[2] = .010f;
    out.valid = true;
    return out;
}

// Recensement dynamique (avec enrichissement continu) des groupes PhysX autour du joueur.
// Alloue DEUX bits privés disjoints dans [32..61] (lame gauche / lame droite) pour permettre le
// découplage par lame contre les capsules PNJ vivants (Phase 2), tout en excluant strictement la capsule
// joueur, les contrôleurs PNJ, les véhicules lourds (> 50 kg), les bits callback (62-63) et PhysHands.
class BladeCensus {
public:
    static constexpr size_t MaxGroups = 64;
    static constexpr float HeavyMassKg = 50.f;

    struct GroupSeen {
        uint64_t group = 0;
        int32_t nStatic = 0;
        int32_t nLight = 0;
        int32_t nKinematic = 0;
        int32_t nHeavy = 0;
        int32_t nRagdoll = 0;
        int32_t nPlayer = 0;
        int32_t capsules = 0;
        int32_t limbs = 0;
    };

    struct FilterResult {
        std::array<uint32_t, 4> filterL{0, 0, 0, 0};
        std::array<uint32_t, 4> filterR{0, 0, 0, 0};
        uint32_t groupBitL = 0;
        uint32_t groupBitR = 0;
        uint64_t worldMask = 0;
        uint64_t staticWorldMask = 0;
        uint64_t ragdollWorldMask = 0;
        bool ok = false;
    };

    void reset() {
        count = 0;
        statics = 0;
        lights = 0;
        maskAll = 0;
        foreignGroups = 0;
    }

    void noteForeignShape(const std::array<uint32_t, 4>& w) {
        const uint64_t group = uint64_t(w[0]) | (uint64_t(w[1]) << 32);
        const uint64_t mask = uint64_t(w[2]) | (uint64_t(w[3]) << 32);
        if (group != ~0ULL) foreignGroups |= group;
        if (mask != ~0ULL) maskAll |= mask;
    }

    void recordShape(const std::array<uint32_t, 4>& w, bool isStatic, bool isKinematic, bool isHeavy,
                     bool byPlayer, bool isCapsule, float capRadius, float capHalf,
                     bool isRagdoll = false) {
        const uint64_t group = uint64_t(w[0]) | (uint64_t(w[1]) << 32);
        const uint64_t mask = uint64_t(w[2]) | (uint64_t(w[3]) << 32);
        if (group == 0 || group == ~0ULL || mask == ~0ULL) return;
        maskAll |= mask;

        size_t idx = count;
        for (size_t i = 0; i < count; ++i) {
            if (seen[i].group == group) { idx = i; break; }
        }
        if (idx == count) {
            if (count >= MaxGroups) return;
            seen[count] = GroupSeen{};
            seen[count].group = group;
            idx = count++;
        }
        auto& g = seen[idx];
        if (isStatic) { g.nStatic++; statics++; }
        else if (isRagdoll) { g.nRagdoll++; }
        else if (isKinematic) { g.nKinematic++; }
        else if (isHeavy) { g.nHeavy++; }
        else { g.nLight++; lights++; }

        if (byPlayer && isKinematic) g.nPlayer++;
        if (isKinematic && isCapsule) {
            g.capsules++;
            if (capRadius < .15f && capHalf < .40f) g.limbs++;
        }
    }

    static bool worthMeeting(const GroupSeen& g) {
        // Exclut strictement les groupes de ragdolls/cadavres (ex. 0x0400 | 0x0800) des collisions dures des lames :
        // empêche les bras de s'écarter tout seuls près d'un cadavre et laisse la lame pénétrer la chair avant PxD6Joint.
        if (g.nRagdoll > 0 && g.nStatic == 0) return false;
        const int32_t good = g.nStatic + g.nLight + g.nKinematic;
        const bool controllers = (g.capsules - g.limbs > g.limbs) && (g.nStatic + g.nLight == 0);
        return good > 0 && g.nPlayer == 0 && (g.nHeavy * 10 <= good) && !controllers;
    }

    FilterResult buildFilter(uint32_t keepBitL = 0, uint32_t keepBitR = 0) const {
        FilterResult res{};
        if (count == 0 || statics == 0) return res;

        uint64_t playerBits = 0;
        uint64_t allWorldGroups = 0;
        uint64_t staticAllBits = 0;
        uint64_t ragdollAllBits = 0;
        for (size_t i = 0; i < count; ++i) {
            allWorldGroups |= seen[i].group;
            if (seen[i].nPlayer > 0) playerBits |= seen[i].group;
            if (seen[i].nStatic > 0) staticAllBits |= seen[i].group;
            if (seen[i].nRagdoll > 0) ragdollAllBits |= seen[i].group;
        }
        const uint64_t ragdollOnlyBits = ragdollAllBits & ~staticAllBits;

        // Choisit 2 bits privés libres dans [32..61] (32 -> 61 alors que PhysHands part de 61 -> 32).
        // Lors d'un enrichissement continu, conserve les bits déjà attribués s'ils restent valides.
        const uint64_t forbiddenGroup = maskAll | foreignGroups | allWorldGroups | (3ULL << 62);
        int bitL = -1;
        int bitR = -1;
        if (keepBitL >= 32 && keepBitL <= 61 && ((forbiddenGroup >> keepBitL) & 1ULL) == 0) {
            bitL = static_cast<int>(keepBitL);
        }
        if (keepBitR >= 32 && keepBitR <= 61 && keepBitR != keepBitL && ((forbiddenGroup >> keepBitR) & 1ULL) == 0) {
            bitR = static_cast<int>(keepBitR);
        }
        for (int b = 32; b <= 61 && (bitL < 0 || bitR < 0); ++b) {
            if (((forbiddenGroup >> b) & 1ULL) != 0) continue;
            if (bitL < 0 && b != bitR) bitL = b;
            else if (bitR < 0 && b != bitL) bitR = b;
        }
        if (bitL < 0 || bitR < 0) return res;
        const uint64_t groupL = 1ULL << bitL;
        const uint64_t groupR = 1ULL << bitR;

        const uint64_t allowed = ~(3ULL << 62) & ~groupL & ~groupR & ~playerBits & ~foreignGroups & ~ragdollOnlyBits;
        uint64_t mask = 0;
        for (size_t i = 0; i < count; ++i) {
            const auto& g = seen[i];
            if (!worthMeeting(g) || (g.group & mask) != 0) continue;
            int bestBit = -1;
            int bestCost = 0;
            for (int b = 0; b < 62; ++b) {
                if (((g.group >> b) & 1ULL) == 0 || ((allowed >> b) & 1ULL) == 0) continue;
                int cost = 0;
                for (size_t j = 0; j < count; ++j) {
                    if (((seen[j].group >> b) & 1ULL) != 0 && !worthMeeting(seen[j])) {
                        cost += seen[j].nStatic + seen[j].nLight + seen[j].nKinematic + seen[j].nHeavy + seen[j].nRagdoll;
                    }
                }
                if (bestBit < 0 || cost < bestCost) {
                    bestBit = b;
                    bestCost = cost;
                }
            }
            if (bestBit >= 0) mask |= (1ULL << bestBit);
        }
        if (mask == 0) return res;

        uint64_t staticMask = 0;
        for (size_t i = 0; i < count; ++i) {
            const auto& g = seen[i];
            if (g.nStatic > 0 && worthMeeting(g)) {
                staticMask |= (g.group & mask);
            }
        }

        res.filterL = {
            static_cast<uint32_t>(groupL & 0xFFFFFFFFULL),
            static_cast<uint32_t>(groupL >> 32),
            static_cast<uint32_t>(mask & 0xFFFFFFFFULL),
            static_cast<uint32_t>(mask >> 32)
        };
        res.filterR = {
            static_cast<uint32_t>(groupR & 0xFFFFFFFFULL),
            static_cast<uint32_t>(groupR >> 32),
            static_cast<uint32_t>(mask & 0xFFFFFFFFULL),
            static_cast<uint32_t>(mask >> 32)
        };
        res.groupBitL = static_cast<uint32_t>(bitL);
        res.groupBitR = static_cast<uint32_t>(bitR);
        res.worldMask = mask;
        res.staticWorldMask = staticMask;
        res.ragdollWorldMask = ragdollOnlyBits;
        res.ok = true;
        return res;
    }

    int32_t staticCount() const { return statics; }
    int32_t lightCount() const { return lights; }
    size_t groupCount() const { return count; }
    uint64_t foreignGroupMask() const { return foreignGroups; }

private:
    std::array<GroupSeen, MaxGroups> seen{};
    size_t count = 0;
    int32_t statics = 0;
    int32_t lights = 0;
    uint64_t maskAll = 0;
    uint64_t foreignGroups = 0;
};

// Contrôleur moteur PD amorti anti-rebond (thread PhysX uniquement, inspiré de PhysHands::Steer + Bonelab settling) :
// - En air libre : suivi rapide sans latence (la vitesse du joueur est portée intégralement -> zéro faux contact).
// - En contact mural : appui doux constant (PressSpeed = 0.12 m/s -> ne perd jamais le contact ni ne rebondit),
//   persistance géométrique tant que le joueur pousse dans le mur (zéro cycle 130 ms !), séparation mouvement
//   contrôleur (`carry`) vs retard accumulé (`behind` plafonné à 0.45 m/s / 1.6 rad/s), Bonelab settling (15 %/10 %
//   au repos), normale `pushedOut` protégée contre la friction, et retrait libre instantané à 100 %.
// - En empalement (`impaleDrive`) : glisse axiale fluide dans la chair, résistance latérale/angulaire pesante sur
//   cadavre entier pour laisser le PxD6Joint verrouiller la lame dans la plaie (style Blade & Sorcery).
class BladeMotor {
public:
    static constexpr float MassKg = .65f;
    static constexpr float TeleportGapM = 1.15f;
    static constexpr float ImpaleTeleportGapM = 2.20f;
    static constexpr uint64_t TouchHoldMs = 70;
    static constexpr uint64_t ReleaseRampMs = 50;
    static constexpr float PressSpeedMps = .075f;
    static constexpr float PressCatchSpeedMps = .45f;
    static constexpr float WeaponWallSpinRad = 12.0f;
    static constexpr float WeaponWallSpinAccel = 1200.0f;
    static constexpr float WeaponWallPressSpinRad = 5.5f;
    static constexpr float WeaponWallPressSpinAccel = 320.0f;
    static constexpr float BodyPushMinHorizNormal = .35f;
    static constexpr float BodyPushDeadZoneM = .028f;
    static constexpr float BodyBlockDeadZoneM = .004f;
    static constexpr float BodyPushGain = 4.2f;
    static constexpr float BodyPushMaxSpeedMps = 1.50f;

    struct ImpaleDrive {
        bool active = false;
        bool heavy = false;
        Vec3 railAxis{1.f, 0.f, 0.f};
    };

    struct SteerCommand {
        bool teleport = false;
        bool touching = false;
        bool newContact = false;
        Vec3 linearVel{};
        Vec3 angularVel{};
    };

    void reset() {
        gaveValid = false;
        gaveComVel = {};
        gaveAngVel = {};
        pushedOut = {};
        touchUntilMs = 0;
        contactReleasedAtMs = 0;
        wasTouching = false;
        hasPrevTarget = false;
        prevTarget = {};
        settleLin = 1.f;
        lastAskLin = 0.f;
    }

    void clearGave() { gaveValid = false; }
    void syncGivenLinVel(const Vec3& comVel) {
        if (gaveValid && finite3(comVel)) gaveComVel = comVel;
    }
    bool isTouching(uint64_t nowMs) const { return nowMs < touchUntilMs; }
    Vec3 contactNormal() const { return pushedOut; }

    // Calcule la vitesse horizontale de repoussement du corps de V quand une lame appuie fort contre un mur vertical
    // (même principe que PhysHands::body_push / Bonelab : si tu pousses la lame dans un mur, V recule au lieu que
    // la lame traverse le mur). Retourne {0,0,0} sur sol/plafond, en air libre, en empalement ou sous la zone morte.
    static Vec3 computeWallBodyPush(bool touching, bool carrying,
                                    const Vec3& nowPos, const Vec3& targetPos,
                                    const Vec3& pushedOutNormal) {
        if (!touching || carrying || !finite3(nowPos) || !finite3(targetPos) || !finite3(pushedOutNormal)) {
            return {};
        }
        const float nh = std::sqrt(pushedOutNormal.x * pushedOutNormal.x + pushedOutNormal.y * pushedOutNormal.y);
        if (nh < BodyPushMinHorizNormal) return {};
        const float into = -((targetPos.x - nowPos.x) * pushedOutNormal.x
                             + (targetPos.y - nowPos.y) * pushedOutNormal.y) / nh;
        const float past = into - BodyPushDeadZoneM;
        if (!(past > 0.f && std::isfinite(past))) return {};
        const float speed = std::min(BodyPushMaxSpeedMps, BodyPushGain * past);
        return {pushedOutNormal.x * speed, pushedOutNormal.y * speed, 0.f};
    }

    // Retourne la normale horizontale sortante unitaire d'un mur vertical bloquant la lame (dès 4 mm de compression),
    // afin d'annuler la composante entrante du déplacement joystick dans `climb_bridge.cpp::move` (empêche V de
    // traverser le mur en avançant lame tendue au joystick tout en laissant glissement latéral et recul libres).
    static Vec3 computeWallBlockNormal(bool touching, bool carrying,
                                       const Vec3& nowPos, const Vec3& targetPos,
                                       const Vec3& pushedOutNormal) {
        if (!touching || carrying || !finite3(nowPos) || !finite3(targetPos) || !finite3(pushedOutNormal)) {
            return {};
        }
        const float nh = std::sqrt(pushedOutNormal.x * pushedOutNormal.x + pushedOutNormal.y * pushedOutNormal.y);
        if (nh < BodyPushMinHorizNormal) return {};
        const float into = -((targetPos.x - nowPos.x) * pushedOutNormal.x
                             + (targetPos.y - nowPos.y) * pushedOutNormal.y) / nh;
        if (!(into > BodyBlockDeadZoneM && std::isfinite(into))) return {};
        return {pushedOutNormal.x / nh, pushedOutNormal.y / nh, 0.f};
    }

    // Détection immédiate dans fetchResults uniquement sur vrai choc franc (0 step de latence sans faux positif air libre).
    bool detectStopImmediate(const Vec3& currentComVel, const Vec3& currentAngVel, bool carrying) const {
        if (!gaveValid || carrying) return false;
        const float dl = len3(currentComVel - gaveComVel);
        const float da = len3(currentAngVel - gaveAngVel);
        return dl > .12f || da > 1.40f;
    }

    SteerCommand computeSteer(const PxTransform& nowPose, const PxTransform& targetPose,
                              const Vec3& currentComVel, const Vec3& currentAngVel,
                              const Vec3& localCom, float dt, uint64_t nowMs, bool forceTeleport,
                              const Vec3& playerPace = {}, bool carrying = false,
                              const BladeCompoundSpec* contactHull = nullptr,
                              const ImpaleDrive* impaleDrive = nullptr) {
        SteerCommand cmd{};
        const float safeDt = std::clamp(dt, .004f, .05f);
        const Vec3 pace = finite3(playerPace) ? clampLen3(playerPace, 15.f) : Vec3{};
        const Vec3 gap = targetPose.p - nowPose.p;
        const float maxGap = carrying ? ImpaleTeleportGapM : TeleportGapM;
        if (forceTeleport || !finite3(nowPose.p) || !finite3(targetPose.p) || len3(gap) > maxGap) {
            cmd.teleport = true;
            reset();
            return cmd;
        }

        const Vec3 rawRate = gap * (1.f / safeDt);
        const bool impaleActive = impaleDrive && impaleDrive->active && len3(impaleDrive->railAxis) > .5f;

        // Détecte une résistance RÉELLE du solveur PhysX (corps sans gravité, sans damping et à inertie isotrope :
        // en air libre v_after == gaveComVel et w_after == gaveAngVel exactement -> 0 faux contact !).
        // Pendant un empalement actif (`carrying == true`), la réaction du solveur provient du PxD6Joint du cadavre
        // et ne doit JAMAIS basculer le moteur en mode mur !
        if (carrying) {
            touchUntilMs = 0;
            pushedOut = {};
        } else if (gaveValid) {
            const Vec3 dvSolver = currentComVel - gaveComVel;
            const float dl = len3(dvSolver);
            const float da = len3(currentAngVel - gaveAngVel);
            constexpr float linThresh = .042f;
            constexpr float angThresh = .60f;
            if (dl > linThresh || da > angThresh) {
                touchUntilMs = nowMs + TouchHoldMs;
            }
            if (dl > linThresh) {
                const Vec3 rawOut = dvSolver * (1.f / dl);
                const bool opposesPush = dot3(rawOut, gap) < -.0015f || dot3(rawOut, gaveComVel - pace) < -.02f;
                if (wasTouching && len3(pushedOut) > .5f) {
                    const float align = dot3(pushedOut, rawOut);
                    if (align > .45f && opposesPush) {
                        pushedOut = norm3(pushedOut * .82f + rawOut * .18f, pushedOut);
                    } else if (dot3(gap, pushedOut) >= -.003f && opposesPush) {
                        pushedOut = rawOut;
                    }
                } else if (opposesPush || !wasTouching) {
                    pushedOut = rawOut;
                }
            }
        }

        // Libération immédiate au retrait volontaire hors du mur (jamais de persistance artificielle en air libre).
        if (!carrying && wasTouching && len3(pushedOut) > .5f) {
            const float normalGap = dot3(gap, pushedOut);
            const float normalRelRate = dot3(rawRate - pace, pushedOut);
            if (normalGap > .005f && normalRelRate > .35f) {
                touchUntilMs = 0;
            }
        }

        cmd.touching = !carrying && (nowMs < touchUntilMs);
        cmd.newContact = cmd.touching && !wasTouching;
        if (wasTouching && !cmd.touching) {
            contactReleasedAtMs = nowMs;
        } else if (cmd.touching) {
            contactReleasedAtMs = 0;
        }
        wasTouching = cmd.touching;

        // Rampe douce au sortir d'un contact : évite de ré-accélérer à 650 m/s² sur une micro-perte de contact.
        float releaseBlend = 1.f;
        if (!cmd.touching && !impaleActive && contactReleasedAtMs != 0) {
            const uint64_t sinceRel = nowMs >= contactReleasedAtMs ? nowMs - contactReleasedAtMs : ReleaseRampMs;
            if (sinceRel < ReleaseRampMs) {
                releaseBlend = static_cast<float>(sinceRel) / static_cast<float>(ReleaseRampMs);
            } else {
                contactReleasedAtMs = 0;
            }
        }

        // Vitesse du pivot acteur (`blade03_JNT`) déduite de celle du centre de masse PhysX.
        const Vec3 comWorld = qrot(nowPose.q, localCom);
        Vec3 pivotVel = currentComVel - cross3(currentAngVel, comWorld);

        const bool havePrev = hasPrevTarget && finite3(prevTarget.p) && finiteQ(prevTarget.q)
            && len3(targetPose.p - prevTarget.p) < .35f;
        const Vec3 carryLin = havePrev ? (targetPose.p - prevTarget.p) * (1.f / safeDt) : pace;
        const Vec3 behindLin = rawRate - carryLin;

        Vec3 setPivotVel = pivotVel;
        Vec3 wantAng{};
        float maxAngAccel = 1800.f;

        if (impaleActive) {
            // Mode transpercement (vrai Blade & Sorcery, prioritaire sur tout faux contact) :
            // - Résistance visqueuse axiale dans la chair (1.00 m/s max, 36 m/s²) pour SENTIR physiquement
            //   la pénétration et l'extraction dans le corps !
            // - Couplage latéral/angulaire solide et pesant (3.8 m/s, 180 m/s²) : permet de soulever et traîner
            //   réellement un cadavre ou un membre sans clouer le bras au sol !
            settleLin = 1.f;
            lastAskLin = 0.f;
            const Vec3 railAxis = norm3(impaleDrive->railAxis, {1.f, 0.f, 0.f});
            const Vec3 relRate = rawRate - pace;
            const float axialRate = dot3(relRate, railAxis);
            const Vec3 latRate = relRate - railAxis * axialRate;
            const float maxAxSpeed = impaleDrive->heavy ? 1.15f : 1.95f;
            const float maxAxAccel = impaleDrive->heavy ? 45.f : 72.f;
            const float maxLatSpeed = impaleDrive->heavy ? 4.60f : 6.40f;
            const float maxLatAccel = impaleDrive->heavy ? 210.f : 250.f;
            const Vec3 wantLin = pace + railAxis * std::clamp(axialRate, -maxAxSpeed, maxAxSpeed)
                + clampLen3(latRate, maxLatSpeed);
            const Vec3 diff = wantLin - pivotVel;
            const float diffAx = dot3(diff, railAxis);
            const Vec3 diffLat = diff - railAxis * diffAx;
            const float dvAx = std::clamp(diffAx, -maxAxAccel * safeDt, maxAxAccel * safeDt);
            const Vec3 dvLat = clampLen3(diffLat, maxLatAccel * safeDt);
            setPivotVel = pivotVel + railAxis * dvAx + dvLat;
            const float angGain = impaleDrive->heavy ? .84f : .95f;
            const float maxAngSpeed = impaleDrive->heavy ? 6.5f : 11.5f;
            wantAng = clampLen3(qAngularVelocity(nowPose.q, targetPose.q, safeDt) * angGain, maxAngSpeed);
            maxAngAccel = impaleDrive->heavy ? 180.f : 280.f;
        } else if (cmd.touching && len3(pushedOut) > .5f) {
            // Décompose la demande en composante normale (appui doux constant 0.075 m/s / retrait libre) et tangentielle
            // (glissement réel du contrôleur à 100 %, retard accumulé plafonné à PressCatchSpeedMps = 0.45 m/s).
            // CRITIQUE : ne JAMAIS injecter la composante de marche joystick (`pace`) qui pousse DANS le mur !
            const float totalNormalRate = dot3(rawRate, pushedOut);
            const float paceOutScalar = std::max(0.f, dot3(pace, pushedOut));
            const Vec3 paceNorm = pushedOut * paceOutScalar;
            const Vec3 paceTang = pace - pushedOut * dot3(pace, pushedOut);
            const Vec3 carryTang = (carryLin - pushedOut * dot3(carryLin, pushedOut)) - paceTang;
            const Vec3 behindTang = behindLin - pushedOut * dot3(behindLin, pushedOut);

            Vec3 normalCmd{};
            float maxLinAccel = 180.f;
            if (totalNormalRate < 0.f) {
                // Annule toute vitesse de rebond sortante pendant un appui maintenu.
                pivotVel = pivotVel - pushedOut * std::max(0.f, dot3(pivotVel - paceNorm, pushedOut));
                // Appui doux constant (<= 0.075 m/s) : garde le contact PhysX vivant sans jamais laisser le joystick
                // enfoncer la lame dans le mur.
                const float into = std::min(-totalNormalRate * .25f, PressSpeedMps);
                normalCmd = paceNorm + pushedOut * (-into);
                const Vec3 tangCmd = paceTang + clampLen3(carryTang + clampLen3(behindTang, PressCatchSpeedMps), 6.5f);
                const Vec3 wantLin = normalCmd + tangCmd;
                const float dvn = len3(wantLin - pivotVel);
                // Bonelab settling linéaire uniquement : calme au repos en appui.
                if (cmd.newContact) {
                    settleLin = .65f;
                } else {
                    settleLin = dvn > lastAskLin + .015f
                        ? std::min(1.f, settleLin + 3.2f * safeDt)
                        : std::max(.18f, settleLin - 4.0f * safeDt);
                }
                lastAskLin = dvn;
                maxLinAccel = std::max(45.f, 260.f * settleLin);
                setPivotVel = pivotVel + clampLen3(wantLin - pivotVel, maxLinAccel * safeDt);
                // En appui soutenu dans le mur, limite le couple angulaire pour ne pas forcer la pointe dans le béton.
                wantAng = clampLen3(qAngularVelocity(nowPose.q, targetPose.q, safeDt), WeaponWallPressSpinRad);
                maxAngAccel = WeaponWallPressSpinAccel;
            } else {
                // Retrait volontaire hors du mur : libre immédiatement à 100 %.
                settleLin = 1.f;
                lastAskLin = 0.f;
                normalCmd = pushedOut * std::min(totalNormalRate, 18.f);
                const Vec3 tangCmd = paceTang + clampLen3(carryTang + clampLen3(behindTang, 2.5f), 8.0f);
                const Vec3 wantLin = normalCmd + tangCmd;
                maxLinAccel = 340.f;
                setPivotVel = pivotVel + clampLen3(wantLin - pivotVel, maxLinAccel * safeDt);
                wantAng = clampLen3(qAngularVelocity(nowPose.q, targetPose.q, safeDt), WeaponWallSpinRad);
                maxAngAccel = WeaponWallSpinAccel;
            }
        } else if (cmd.touching) {
            settleLin = std::max(.18f, settleLin - 4.0f * safeDt);
            const Vec3 wantLin = pace + clampLen3((rawRate - pace) * .30f, 1.2f);
            setPivotVel = pivotVel + clampLen3(wantLin - pivotVel, std::max(45.f, 140.f * settleLin) * safeDt);
            wantAng = clampLen3(qAngularVelocity(nowPose.q, targetPose.q, safeDt), WeaponWallPressSpinRad);
            maxAngAccel = WeaponWallPressSpinAccel;
        } else {
            // En air libre, la vitesse propre du joueur est portée intégralement : aucun retard en marchant/courant.
            settleLin = 1.f;
            lastAskLin = 0.f;
            const Vec3 wantLin = pace + clampLen3(rawRate - pace, 24.0f);
            const float maxLinAccel = 220.f + (650.f - 220.f) * releaseBlend;
            setPivotVel = pivotVel + clampLen3(wantLin - pivotVel, maxLinAccel * safeDt);
            const float angGain = .65f + (1.0f - .65f) * releaseBlend;
            const float maxAngSpeed = 8.f + (42.f - 8.f) * releaseBlend;
            wantAng = clampLen3(qAngularVelocity(nowPose.q, targetPose.q, safeDt) * angGain, maxAngSpeed);
            maxAngAccel = 180.f + (1800.f - 180.f) * releaseBlend;
        }

        Vec3 dw = clampLen3(wantAng - currentAngVel, maxAngAccel * safeDt);
        Vec3 setAng = currentAngVel + dw;

        if (cmd.touching && !cmd.newContact && contactHull && len3(pushedOut) > .5f) {
            // Garde-fou anti-balançoire sur LES DEUX extrémités (pointe ET talon) : interdit que la rotation
            // enfonce l'une ou l'autre extrémité dans le mur, tout en laissant le dégagement vers l'extérieur libre.
            const auto& heelBox = contactHull->boxes.front();
            const auto& tipBox = contactHull->boxes.back();
            const float sign = tipBox.center.x > heelBox.center.x ? 1.f : -1.f;
            const Vec3 heel = qrot(nowPose.q, heelBox.center - Vec3{sign * heelBox.half[0], 0.f, 0.f});
            const Vec3 tip = qrot(nowPose.q, tipBox.center + Vec3{sign * tipBox.half[0], 0.f, 0.f});
            const Vec3 levers[2] = {cross3(tip, pushedOut), cross3(heel, pushedOut)};
            const float depths[2] = {dot3(tip, pushedOut), dot3(heel, pushedOut)};
            const bool tipDeep = depths[0] <= depths[1] + .04f;
            const bool heelDeep = depths[1] <= depths[0] + .04f;
            const bool applyEnd[2] = {tipDeep || dot3(wantAng, levers[0]) < -.05f,
                                      heelDeep && dot3(wantAng, levers[1]) < -.05f};
            for (int e = 0; e < 2; ++e) {
                if (!applyEnd[e]) continue;
                const Vec3& lever = levers[e];
                if (dot3(rawRate - pace, pushedOut) <= 0.f && dot3(wantAng, lever) < -.05f) {
                    setPivotVel = setPivotVel - pushedOut * std::max(0.f, dot3(setPivotVel - pace, pushedOut));
                }
                const float radialRate = dot3(setAng, lever);
                const float allowed = std::min(0.f, -.015f - dot3(setPivotVel - pace, pushedOut));
                const float leverSq = dot3(lever, lever);
                if (leverSq > 1e-5f && radialRate < allowed) {
                    setAng = setAng + lever * ((allowed - radialRate) / leverSq);
                }
            }
        }

        Vec3 setComVel = setPivotVel + cross3(setAng, comWorld);

        cmd.linearVel = setComVel;
        cmd.angularVel = setAng;
        gaveComVel = setComVel;
        gaveAngVel = setAng;
        gaveValid = true;
        prevTarget = targetPose;
        hasPrevTarget = true;
        return cmd;
    }

private:
    bool gaveValid = false;
    bool wasTouching = false;
    bool hasPrevTarget = false;
    Vec3 gaveComVel{};
    Vec3 gaveAngVel{};
    Vec3 pushedOut{};
    PxTransform prevTarget{};
    float settleLin = 1.f;
    float lastAskLin = 0.f;
    uint64_t touchUntilMs = 0;
    uint64_t contactReleasedAtMs = 0;
};

// Rétroaction VRIK filtrée en espace MODÈLE (relatif au corps du joueur) :
// - Aucune dérive des bras en marchant, courant ou tournant (contrairement à un état monde sans transport).
// - Filtre One-Euro directement sur la pose résolue `solvedWristModel` (zéro dents de scie à l'appui fort).
// - Garde-fou anatomique anti-bras-plus-loin : hors empalement, un mur ne peut JAMAIS éloigner la main plus loin
//   de l'épaule que le bras réel du joueur.
// - Gel intra-frame (`dt < 4 ms`) : deux passes VRIK dans la même image reçoivent exactement la même pose.
class BladeVrikFilter {
public:
    static constexpr float MaxVrikOffsetM = .82f;
    static constexpr float MaxVrikLeverRad = 32.f * 3.14159265f / 180.f;
    static constexpr float MaxVrikImpaleLeverRad = 65.f * 3.14159265f / 180.f;
    static constexpr float FreeAirDeadzoneM = .0015f;
    static constexpr float FreeAirDeadzoneRad = .008f;
    static constexpr float OneEuroMinHz = 2.0f;
    static constexpr float OneEuroBeta = 42.0f;
    static constexpr float OneEuroSpeedHz = 2.5f;
    static constexpr float StickHoldM = .010f;
    static constexpr float StickTurnRad = .05f;
    static constexpr float RestDeadbandM = .0022f;
    static constexpr float RestDeadbandRad = .008f;
    static constexpr uint64_t ReleaseBlendMs = 45;

    void reset() {
        stuckPos = {};
        stuckPrevPos = {};
        stuckVel = {};
        stuckRot = {0.f, 0.f, 0.f, 1.f};
        stuckPrevRot = {0.f, 0.f, 0.f, 1.f};
        stuckSpin = 0.f;
        residualOffset = {};
        residualDeltaRot = {0.f, 0.f, 0.f, 1.f};
        lastOutPos = {};
        lastOutRot = {0.f, 0.f, 0.f, 1.f};
        lastOutValid = false;
        lastOutApplied = false;
        lastFeedbackMs = 0;
        wasEngaged = false;
    }

    bool computeVrikFeedback(bool active, bool touching, const Vec3& rawWristModel, const Quat& rawRotModel,
                             const Vec3& solvedWristModel, const Quat& solvedRotModel, uint64_t nowMs,
                             Vec3& outWristModel, Quat& outRotModel, bool impaling = false,
                             float dtOverrideSec = -1.f, const Vec3* shoulderModel = nullptr) {
        const float rawDt = dtOverrideSec >= 0.f
            ? dtOverrideSec
            : (lastFeedbackMs == 0 ? .011f
               : static_cast<float>(nowMs >= lastFeedbackMs ? nowMs - lastFeedbackMs : 11) * .001f);

        // Deuxième passe VRIK dans la même image (ombre + caméra principale, dt < 4 ms) : renvoie la même pose exacte.
        if (lastOutValid && dtOverrideSec >= 0.f && rawDt < .004f && wasEngaged == (active && touching)) {
            if (!lastOutApplied) return false;
            outWristModel = lastOutPos;
            outRotModel = lastOutRot;
            return true;
        }

        const float dt = std::clamp(rawDt, .004f, .05f);
        lastFeedbackMs = nowMs;

        Vec3 targetPos = rawWristModel;
        Quat targetRot = rawRotModel;
        bool engaged = false;

        if (active && touching && finite3(solvedWristModel) && finiteQ(solvedRotModel)) {
            const Vec3 rawOff = solvedWristModel - rawWristModel;
            const float offLen = len3(rawOff);
            Quat rawDelta = qmul(solvedRotModel, qconj(rawRotModel));
            qnorm(rawDelta);
            const float ang = qAngleRad(rawDelta);

            const float posThresh = wasEngaged ? .0010f : FreeAirDeadzoneM;
            const float angThresh = wasEngaged ? .005f : FreeAirDeadzoneRad;
            if (impaling || offLen > posThresh || ang > angThresh) {
                const float maxLever = impaling ? MaxVrikImpaleLeverRad : MaxVrikLeverRad;
                const Vec3 clampedOff = clampLen3(rawOff, MaxVrikOffsetM);
                const Quat clampedDelta = qClampAngle(rawDelta, maxLever);
                targetPos = rawWristModel + clampedOff;
                targetRot = qmul(clampedDelta, rawRotModel);
                qnorm(targetRot);
                engaged = true;
            }
        }

        if (engaged) {
            if (!wasEngaged) {
                // Premier contact : engagement franc immédiat sans pénétration d'image dans le mur.
                stuckPos = targetPos;
                stuckPrevPos = targetPos;
                stuckVel = {};
                stuckRot = targetRot;
                stuckPrevRot = targetRot;
                stuckSpin = 0.f;
            } else {
                // Filtre One-Euro directement sur la pose MODÈLE résolue `targetPos` / `targetRot`.
                constexpr float TwoPi = 6.2831853f;
                const float speedAlpha = 1.f - std::exp(-TwoPi * OneEuroSpeedHz * dt);
                const Vec3 instVel = (targetPos - stuckPrevPos) * (1.f / dt);
                stuckVel = stuckVel + (instVel - stuckVel) * speedAlpha;
                const float sp = len3(stuckVel);

                Quat stepQ = qmul(targetRot, qconj(stuckPrevRot));
                qnorm(stepQ);
                const float instSpin = qAngleRad(stepQ) / dt;
                stuckSpin += (instSpin - stuckSpin) * speedAlpha;

                stuckPrevPos = targetPos;
                stuckPrevRot = targetRot;

                const float cutoff = OneEuroMinHz + OneEuroBeta * (sp + .10f * stuckSpin);
                const float alpha = 1.f - std::exp(-TwoPi * cutoff * dt);

                const Vec3 posDiff = targetPos - stuckPos;
                const float posDist = len3(posDiff);
                if (posDist >= RestDeadbandM || sp >= .035f) {
                    stuckPos = stuckPos + posDiff * alpha;
                    const Vec3 lag = targetPos - stuckPos;
                    const float lagLen = len3(lag);
                    if (lagLen > StickHoldM) {
                        stuckPos = stuckPos + lag * (1.f - StickHoldM / lagLen);
                    }
                }

                Quat rotDiff = qmul(targetRot, qconj(stuckRot));
                qnorm(rotDiff);
                const float rotDist = qAngleRad(rotDiff);
                if (rotDist >= RestDeadbandRad || stuckSpin >= .15f) {
                    stuckRot = qslerp(stuckRot, targetRot, alpha);
                    Quat remQ = qmul(targetRot, qconj(stuckRot));
                    qnorm(remQ);
                    const float remAng = qAngleRad(remQ);
                    if (remAng > StickTurnRad) {
                        const float catchFrac = 1.f - StickTurnRad / remAng;
                        stuckRot = qslerp(stuckRot, targetRot, catchFrac);
                    }
                }
            }

            // Garde-fou anatomique hors empalement : un obstacle ne peut JAMAIS envoyer la main virtuelle plus loin
            // de l'épaule que le bras réel du joueur.
            Vec3 guardedPos = stuckPos;
            if (!impaling && shoulderModel && finite3(*shoulderModel)) {
                const float maxReach = len3(rawWristModel - *shoulderModel) + .015f;
                const Vec3 fromSh = guardedPos - *shoulderModel;
                const float outReach = len3(fromSh);
                if (outReach > maxReach && outReach > 1e-4f) {
                    guardedPos = *shoulderModel + fromSh * (maxReach / outReach);
                    stuckPos = guardedPos;
                }
            }

            residualOffset = clampLen3(guardedPos - rawWristModel, MaxVrikOffsetM);
            residualDeltaRot = qmul(stuckRot, qconj(rawRotModel));
            qnorm(residualDeltaRot);
            outWristModel = rawWristModel + residualOffset;
            outRotModel = qmul(residualDeltaRot, rawRotModel);
            qnorm(outRotModel);
            wasEngaged = true;
            lastOutPos = outWristModel;
            lastOutRot = outRotModel;
            lastOutApplied = true;
            lastOutValid = true;
            return true;
        }

        wasEngaged = false;
        const float tau = static_cast<float>(ReleaseBlendMs) * .001f;
        const float alpha = 1.f - std::exp(-dt / std::max(.004f, tau));
        residualOffset = residualOffset * (1.f - alpha);
        residualDeltaRot = qslerp(residualDeltaRot, {0.f, 0.f, 0.f, 1.f}, alpha);
        if (len3(residualOffset) < .001f && qAngleRad(residualDeltaRot) < .005f) {
            residualOffset = {};
            residualDeltaRot = {0.f, 0.f, 0.f, 1.f};
            lastOutApplied = false;
            lastOutValid = true;
            return false;
        }

        outWristModel = rawWristModel + residualOffset;
        outRotModel = qmul(residualDeltaRot, rawRotModel);
        qnorm(outRotModel);
        lastOutPos = outWristModel;
        lastOutRot = outRotModel;
        lastOutApplied = true;
        lastOutValid = true;
        return true;
    }

private:
    Vec3 stuckPos{};
    Vec3 stuckPrevPos{};
    Vec3 stuckVel{};
    Quat stuckRot{0.f, 0.f, 0.f, 1.f};
    Quat stuckPrevRot{0.f, 0.f, 0.f, 1.f};
    float stuckSpin = 0.f;
    Vec3 residualOffset{};
    Quat residualDeltaRot{0.f, 0.f, 0.f, 1.f};
    Vec3 lastOutPos{};
    Quat lastOutRot{0.f, 0.f, 0.f, 1.f};
    uint64_t lastFeedbackMs = 0;
    bool wasEngaged = false;
    bool lastOutValid = false;
    bool lastOutApplied = false;
};

// Lot 2 — Rail d'empalement et brochette PhysX 3.4.2 (`PxD6Joint`) pour cadavres, membres et têtes démembrés.
inline constexpr size_t MaxImpaleSlots = 3;

struct ImpaleHandRetreat {
    Vec3 prevWrist{};
    float advance = 0.f;
    float furthestAdvance = 0.f;
    bool tracked = false;

    // Intègre l'avance/recul de la main le long de l'axe COURANT de la lame (fonctionne même après rotation 90°/180°).
    float update(const Vec3& wrist, const Vec3& currentAxis) {
        if (!finite3(wrist) || !finite3(currentAxis)) return furthestAdvance - advance;
        if (!tracked) {
            prevWrist = wrist;
            advance = 0.f;
            furthestAdvance = 0.f;
            tracked = true;
            return 0.f;
        }
        const Vec3 dir = norm3(currentAxis, {1.f, 0.f, 0.f});
        const float step = dot3(wrist - prevWrist, dir);
        prevWrist = wrist;
        if (std::isfinite(step) && std::abs(step) < .40f) {
            advance += step;
            furthestAdvance = std::max(furthestAdvance, advance);
        }
        return furthestAdvance - advance;
    }
};

// Calcule la position de l'ancre du corps projetée sur la lame BRUTE du contrôleur (positif vers la pointe).
inline bool computeRawImpaleSlide(const PxTransform& handBladePose, const PxTransform& bladeFrame,
                                  const PxTransform& bodyPose, const PxTransform& bodyFrame,
                                  float& outRawSlide) {
    if (!finite3(handBladePose.p) || !finiteQ(handBladePose.q)
        || !finite3(bodyPose.p) || !finiteQ(bodyPose.q)) return false;
    const Vec3 handMid = handBladePose.p + qrot(handBladePose.q, bladeFrame.p);
    const Vec3 bodyAnchor = bodyPose.p + qrot(bodyPose.q, bodyFrame.p);
    const Quat handRailQ = qmul(handBladePose.q, bladeFrame.q);
    const Vec3 handAxis = norm3(qrot(handRailQ, {1.f, 0.f, 0.f}), {1.f, 0.f, 0.f});
    outRawSlide = dot3(bodyAnchor - handMid, handAxis);
    return std::isfinite(outRawSlide);
}

inline bool impaleWithdrawn(float solvedSlide, float handSlide, float handRetreat, float halfSpan) {
    // Sortie franche par la pointe : soit la main réelle a tiré la pointe nettement (> 14 cm) hors de la plaie,
    // soit le corps atteint l'extrémité de la pointe pendant un retrait volontaire de la main.
    if (handSlide >= halfSpan + .14f && handRetreat >= .08f) return true;
    return solvedSlide >= halfSpan - .025f && handSlide >= halfSpan + .04f && handRetreat >= .07f;
}

inline bool shouldDetachSlidOffTip(uint64_t heldMs, float slideFromMid, float halfSpan,
                                   float bodyAlongBladeSpeed, float axisWorldZ, float handRetreat) {
    if (heldMs < 1400 || slideFromMid < halfSpan - .012f) return false;
    // Glissement gravitationnel uniquement si la lame pointe franchement vers le bas (> 51°),
    // ou projection/secouement axial très net, ou retrait manuel amorcé.
    if (axisWorldZ <= -.78f && bodyAlongBladeSpeed > 1.10f) return true;
    if (bodyAlongBladeSpeed > 2.60f) return true;
    return handRetreat >= .08f && bodyAlongBladeSpeed > .65f;
}

inline float impaleEntryDamping(float solvedSlide, float halfSpan, float catchUpSpeed, float bodyMass) {
    // Vraie résistance visqueuse de chair Blade & Sorcery dès le 1er millimètre d'entrée (jamais 0.0 !).
    if (solvedSlide > halfSpan - .05f && catchUpSpeed > 0.f) {
        return bodyMass < 3.f ? 16.0f : 28.0f;
    }
    return bodyMass < 3.f ? 22.0f : 48.0f;
}

struct PxJointLinearLimit {
    float restitution = 0.f;
    float bounceThreshold = 0.f;
    float stiffness = 0.f;
    float damping = 0.f;
    float contactDistance = .01f;
    float value = 3.402823466e+38f;
};
static_assert(sizeof(PxJointLinearLimit) == 24);

// Construit les repères locaux `bladeFrame` (milieu de la course utile de la lame, +X vers la pointe) et
// `bodyFrame` (ancre exacte sur la lame dans le corps cible, orientation verrouillée à l'entrée) pour un PxD6Joint 1-DOF.
inline bool buildBladeRailFrames(int32_t side, float deployScale,
                                 const PxTransform& bladePose, const PxTransform& bodyPose,
                                 const Vec3& hitPx,
                                 PxTransform& outBladeFrame, PxTransform& outBodyFrame,
                                 float& outHalfSpan, float& outInitialSlideFromMid) {
    if ((side != 0 && side != 1) || !finite3(bladePose.p) || !finiteQ(bladePose.q)
        || !finite3(bodyPose.p) || !finiteQ(bodyPose.q) || !finite3(hitPx)) return false;
    Quat bq = bladePose.q;
    Quat tq = bodyPose.q;
    if (!qnorm(bq) || !qnorm(tq)) return false;

    const float sc = std::clamp(std::isfinite(deployScale) ? deployScale : 1.f, .5f, 2.0f);
    const float sx = side == 0 ? 1.f : -1.f;
    const float minX = -.105f * sc; // garde arrière : empêche le corps de remonter dans l'avant-bras
    const float maxX = +.408f * sc; // pointe acier exacte : au-delà, le corps/membre glisse proprement hors de la lame
    const float midX = .5f * (minX + maxX);
    const float halfSpan = .5f * (maxX - minX);

    outBladeFrame.p = {midX * sx, 0.f, 0.f};
    // Aligne toujours l'axe +X local du joint du talon vers la pointe (à droite blade03 +X est inversé).
    outBladeFrame.q = side == 0 ? Quat{0.f, 0.f, 0.f, 1.f} : Quat{0.f, 1.f, 0.f, 0.f};

    const Quat bladeFrameWorldQ = qmul(bq, outBladeFrame.q);
    const Vec3 bladeMidWorld = bladePose.p + qrot(bq, outBladeFrame.p);
    const Vec3 railAxisWorld = norm3(qrot(bladeFrameWorldQ, {1.f, 0.f, 0.f}), {1.f, 0.f, 0.f});

    // Projette le point d'impact strictement sur l'acier de la lame (au moins 13 cm en dedans de la pointe
    // afin que le corps morde solidement la lame dès l'attachement sans glisser hors pointe).
    // Si `hitPx` est proche du corps, garde l'ancre strictement DANS l'os (<= 18 cm du centre) -> zéro attachement magique !
    const float rawSlide = dot3(hitPx - bladeMidWorld, railAxisWorld);
    if (!std::isfinite(rawSlide) || rawSlide < -halfSpan - .04f || rawSlide > halfSpan + .065f) return false;
    const float clampedSlide = std::clamp(rawSlide, -halfSpan + .025f, halfSpan - .130f);
    Vec3 anchorWorld = bladeMidWorld + railAxisWorld * clampedSlide;
    if (len3(hitPx - anchorWorld) > .14f) return false;

    // L'ancre locale dans le corps cible correspond EXACTEMENT à `anchorWorld` (perpDist initial = 0,000 m).
    // Si le point d'entrée sur la lame est un peu loin du centre de l'os, projette le centre de l'os sur la lame
    // afin de percer réellement la matière osseuse au lieu de s'accrocher dans le vide à côté.
    Vec3 relBody = qrot(qconj(tq), anchorWorld - bodyPose.p);
    if (!finite3(relBody)) return false;
    if (len3(relBody) > .18f) {
        const float bodySlide = std::clamp(dot3(bodyPose.p - bladeMidWorld, railAxisWorld),
                                           -halfSpan + .025f, halfSpan - .130f);
        const Vec3 bodyOnBlade = bladeMidWorld + railAxisWorld * bodySlide;
        const Vec3 bodyRel = qrot(qconj(tq), bodyOnBlade - bodyPose.p);
        if (finite3(bodyRel) && len3(bodyRel) <= .18f) {
            anchorWorld = bodyOnBlade;
            relBody = bodyRel;
            outInitialSlideFromMid = bodySlide;
        } else {
            return false;
        }
    } else {
        outInitialSlideFromMid = clampedSlide;
    }
    outBodyFrame.p = relBody;
    outBodyFrame.q = qmul(qconj(tq), bladeFrameWorldQ);
    if (!qnorm(outBodyFrame.q)) return false;

    outHalfSpan = halfSpan;
    return std::isfinite(outInitialSlideFromMid) && halfSpan > .08f;
}

// Évalue le glissement courant (`outSlideFromMid` dans [-halfSpan..+halfSpan], positif vers la pointe),
// l'écart transverse au rail (`outPerpDist`) et optionnellement l'alignement angulaire (`outAlignCos`).
inline bool evaluateImpaleSlide(const PxTransform& bladePose, const PxTransform& bladeFrame,
                                const PxTransform& bodyPose, const PxTransform& bodyFrame,
                                float& outSlideFromMid, float& outPerpDist, Vec3& outAxisWorld,
                                float* outAlignCos = nullptr) {
    if (!finite3(bladePose.p) || !finiteQ(bladePose.q) || !finite3(bodyPose.p) || !finiteQ(bodyPose.q)) return false;
    const Vec3 bladeMid = bladePose.p + qrot(bladePose.q, bladeFrame.p);
    const Vec3 bodyAnchor = bodyPose.p + qrot(bodyPose.q, bodyFrame.p);
    const Quat railQ = qmul(bladePose.q, bladeFrame.q);
    outAxisWorld = norm3(qrot(railQ, {1.f, 0.f, 0.f}), {1.f, 0.f, 0.f});
    const Vec3 delta = bodyAnchor - bladeMid;
    outSlideFromMid = dot3(delta, outAxisWorld);
    const Vec3 perp = delta - outAxisWorld * outSlideFromMid;
    outPerpDist = len3(perp);
    if (outAlignCos) {
        const Quat bodyRailQ = qmul(bodyPose.q, bodyFrame.q);
        const Vec3 bodyAxis = norm3(qrot(bodyRailQ, {1.f, 0.f, 0.f}), outAxisWorld);
        *outAlignCos = dot3(outAxisWorld, bodyAxis);
    }
    return std::isfinite(outSlideFromMid) && std::isfinite(outPerpDist);
}

// Amortissement exponentiel indépendant du framerate (friction chair/acier sur l'axe +X du rail d'empalement).
inline bool dampImpaleSlide(Vec3& bladeVel, Vec3& bodyVel, const Vec3& axisWorld,
                            float bladeMass, float bodyMass, float dampingRate, float dt,
                            bool kinematicBody, bool applyToBlade = false) {
    if (!finite3(bladeVel) || !finite3(bodyVel) || !finite3(axisWorld)
        || !(bladeMass > 0.f && std::isfinite(bladeMass))
        || (!kinematicBody && !(bodyMass > 0.f && std::isfinite(bodyMass)))
        || !(dampingRate > 0.f && std::isfinite(dampingRate))
        || !(dt > 0.f && dt <= .1f)) return false;
    const Vec3 dir = norm3(axisWorld, {1.f, 0.f, 0.f});
    const float rel = dot3(bladeVel - bodyVel, dir);
    if (!std::isfinite(rel) || std::abs(rel) < 1e-4f) return false;
    const float decay = 1.f - std::exp(-std::min(dampingRate, 60.f) * dt);
    const float reduction = rel * decay;
    if (kinematicBody) {
        if (applyToBlade) bladeVel = bladeVel - dir * reduction;
        return applyToBlade;
    }
    if (applyToBlade) {
        const float bladeShare = bodyMass / (bladeMass + bodyMass);
        bladeVel = bladeVel - dir * (reduction * bladeShare);
        bodyVel = bodyVel + dir * (reduction * (1.f - bladeShare));
    } else {
        bodyVel = bodyVel + dir * reduction;
    }
    return true;
}

// Évalue si un acteur dynamique PhysX (os de cadavre ragdoll, tête décapitée, membre sectionné) peut être empalé
// près du point/segment `probePx`. Exclut les corps trop lourds (> 14 kg, ex. contrôleurs/objets non-ragdoll).
inline bool scoreImpaleCandidate(float massKg, const PxBounds& bounds, bool isKinematic,
                                 const Vec3& segA, const Vec3& segB, const Vec3& preferPx,
                                 float maxDistM, float& outScore) {
    if (isKinematic || !std::isfinite(massKg) || massKg < .15f || massKg > 14.f) return false;
    const float ex = bounds.hi[0] - bounds.lo[0];
    const float ey = bounds.hi[1] - bounds.lo[1];
    const float ez = bounds.hi[2] - bounds.lo[2];
    if (!std::isfinite(ex) || !std::isfinite(ey) || !std::isfinite(ez) || ex < 0.f || ey < 0.f || ez < 0.f) return false;
    const float maxSide = std::max({ex, ey, ez});
    if (maxSide < .065f || maxSide > 1.75f) return false;

    // Distance du centre AABB au segment lame [segA..segB] et distance du point préféré à l'AABB.
    const Vec3 c{.5f * (bounds.lo[0] + bounds.hi[0]), .5f * (bounds.lo[1] + bounds.hi[1]), .5f * (bounds.lo[2] + bounds.hi[2])};
    const Vec3 ab = segB - segA;
    const float ab2 = dot3(ab, ab);
    const float t = ab2 > 1e-6f ? std::clamp(dot3(c - segA, ab) / ab2, 0.f, 1.f) : 0.f;
    const Vec3 onSeg = segA + ab * t;
    const auto outAxis = [](float v, float lo, float hi) { return v < lo ? lo - v : (v > hi ? v - hi : 0.f); };
    const float dx = outAxis(onSeg.x, bounds.lo[0], bounds.hi[0]);
    const float dy = outAxis(onSeg.y, bounds.lo[1], bounds.hi[1]);
    const float dz = outAxis(onSeg.z, bounds.lo[2], bounds.hi[2]);
    const float segGap = std::sqrt(dx * dx + dy * dy + dz * dz);
    if (segGap > maxDistM) return false;

    const float px = outAxis(preferPx.x, bounds.lo[0], bounds.hi[0]);
    const float py = outAxis(preferPx.y, bounds.lo[1], bounds.hi[1]);
    const float pz = outAxis(preferPx.z, bounds.lo[2], bounds.hi[2]);
    const float prefGap = std::sqrt(px * px + py * py + pz * pz);
    if (prefGap > maxDistM) return false;
    const float vol = std::clamp(ex * ey * ez, 0.f, 2.f);
    outScore = segGap * 2.0f + prefGap + vol * .15f;
    return std::isfinite(outScore);
}

// Clou : un cadavre tenu en un point du monde par la lame qui le traverse. L'axe X du joint suit la lame ; la pose
// d'ancrage et le repère du corps coïncident au départ, donc rien ne saute à la création.
// Glissière : course du corps le long de la lame depuis la plaie, vers la garde et vers le mur.
// La limite d'un joint est symétrique : l'ancre se place au milieu de la course.
struct CorpseRail {
    static constexpr float Most = .80f;   // m
    static constexpr float Least = .02f;  // m : en dessous, le corps est simplement tenu
    float guard = 0.f;
    float wall = 0.f;

    CorpseRail() = default;
    CorpseRail(float toGuard, float toWall) : guard(clean(toGuard)), wall(clean(toWall)) {}
    static float clean(float v) { return std::isfinite(v) ? std::clamp(v, 0.f, Most) : 0.f; }
    bool slides() const { return guard + wall >= Least; }
    float half() const { return slides() ? .5f * (guard + wall) : 0.f; }
    float mid() const { return slides() ? .5f * (wall - guard) : 0.f; }
};

// `slid` : place actuelle du corps sur la lame, depuis la plaie.
inline bool corpsePinFrames(const PxTransform& bodyPose, const Vec3& pointPx, const Vec3& axis,
                            PxTransform& outAnchor, PxTransform& outBodyFrame, const CorpseRail& rail = {}, float slid = 0.f) {
    Quat bq = bodyPose.q;
    if (!finite3(bodyPose.p) || !finite3(pointPx) || !finite3(axis) || !(len3(axis) > .5f) || !qnorm(bq)) return false;
    outAnchor = {qfromUnitXTo(axis), pointPx + axis * rail.mid()};
    outBodyFrame = {qmul(qconj(bq), outAnchor.q), qrot(qconj(bq), pointPx + axis * slid - bodyPose.p)};
    return finite3(outBodyFrame.p) && qnorm(outBodyFrame.q);
}

// Écart entre le clou et l'endroit du corps qu'il tient. Glisser dans la course n'est pas un écart.
inline float corpsePinGap(const PxTransform& anchor, const PxTransform& bodyPose, const PxTransform& bodyFrame, const CorpseRail& rail = {}) {
    const Vec3 off = bodyPose.p + qrot(bodyPose.q, bodyFrame.p) - anchor.p;
    const Vec3 axis = qrot(anchor.q, {1.f, 0.f, 0.f});
    const float along = dot3(off, axis), past = std::max(0.f, std::abs(along) - rail.half());
    const Vec3 side = off - axis * along;
    return std::sqrt(past * past + dot3(side, side));
}

// Place du corps sur la lame, depuis la plaie : négative vers la garde.
inline float corpsePinSlide(const PxTransform& anchor, const PxTransform& bodyPose, const PxTransform& bodyFrame, const CorpseRail& rail) {
    const Vec3 off = bodyPose.p + qrot(bodyPose.q, bodyFrame.p) - anchor.p;
    return dot3(off, qrot(anchor.q, {1.f, 0.f, 0.f})) + rail.mid();
}

// La chair serre la lame : sous une petite poussée elle ne bouge pas, au-delà elle glisse en étant freinée.
inline float corpseRailSpeed(float along, float dt) {
    constexpr float Grip = 2.2f;   // m/s² retenus
    constexpr float Drag = 25.f;   // 1/s
    if (!std::isfinite(along) || std::abs(along) < Grip * dt) return 0.f;
    return along * std::exp(-Drag * dt);
}

// Même frein sur un autre morceau du corps : jamais au-delà de l'arrêt, donc jamais d'élan ajouté.
inline float corpseRailBrake(float along, float change) {
    if (along * change >= 0.f) return along;
    return std::abs(change) >= std::abs(along) ? 0.f : along + change;
}

// Rappel d'un corps : à la mort, le jeu peut reposer d'un coup le cadavre dans la pose finale de son animation, au sol.
// Déplacement rigide qui ramène l'os de la plaie où il était juste avant. Tout le corps mou suit, sans étirer un joint.
struct CorpseRecall {
    Vec3 from{};   // os maintenant
    Vec3 to{};     // os juste avant la mort
    Quat turn{};
    static constexpr float MaxShift = 2.6f;

    bool valid() const {
        Quat q = turn;
        return finite3(from) && finite3(to) && qnorm(q) && len3(to - from) <= MaxShift;
    }
    PxTransform apply(const PxTransform& t) const { return {qmul(turn, t.q), to + qrot(turn, t.p - from)}; }
};

// Rotation la plus courte de la direction unitaire a vers b.
inline Quat qarc(const Vec3& a, const Vec3& b) {
    const float c = dot3(a, b);
    if (c < -.9999f) {
        const Vec3 side = std::abs(a.x) < .9f ? Vec3{1.f, 0.f, 0.f} : Vec3{0.f, 1.f, 0.f};
        return qfromAxisAngle(norm3(side - a * dot3(side, a)), 3.14159265f);
    }
    Quat q{a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x, 1.f + c};
    qnorm(q);
    return q;
}

// Relève un corps couché : `legs` = du torse vers les pieds, `blade` = axe de la lame, `chest` = rotation du buste entre
// maintenant et la pose vivante. Les pieds reviennent sous la plaie, un peu en avant du mur ; le buste ne donne que le cap.
inline Quat corpseUpright(const Vec3& legs, const Vec3& blade, const Quat& chest) {
    const Quat stand = qarc(norm3(legs), norm3({-.12f * blade.x, -.12f * blade.y, -1.f}));
    const Quat rest = qmul(chest, qconj(stand));
    Quat heading{0.f, 0.f, rest.z, rest.w};
    if (rest.z * rest.z + rest.w * rest.w < 1e-4f || !qnorm(heading)) return stand;
    return qmul(heading, stand);
}

// Le torse d'un corps mou : le morceau volumineux le plus près de l'os de la plaie. Les mains tiennent souvent la lame.
inline float bulk(const PxBounds& b) {
    return std::clamp((b.hi[0] - b.lo[0]) * (b.hi[1] - b.lo[1]) * (b.hi[2] - b.lo[2]) / .012f, 0.f, 1.f);
}
inline float trunkScore(const PxBounds& b, const Vec3& middle, const Vec3& bone) {
    return len3(middle - bone) + .45f * (1.f - bulk(b));
}

// Silhouette d'un corps mou d'après le milieu de ses morceaux : centre, direction des pieds vers la tête, taille.
struct CorpseShape {
    Vec3 centre{}, up{0.f, 0.f, 1.f};
    float scale = 1.f;

    static CorpseShape of(const Vec3* middle, uint32_t count) {
        CorpseShape s;
        if (!count) return s;
        for (uint32_t i = 0; i < count; ++i) s.centre = s.centre + middle[i] * (1.f / static_cast<float>(count));
        Vec3 tip = s.centre;
        for (uint32_t i = 0; i < count; ++i) if (len3(middle[i] - s.centre) > len3(tip - s.centre)) tip = middle[i];
        Vec3 feet{};
        float n = 0.f;
        for (uint32_t i = 0; i < count; ++i) if (len3(middle[i] - tip) < .45f) feet = feet + middle[i], n += 1.f;
        const Vec3 rise = s.centre - feet * (1.f / n);
        const float tall = len3(rise);
        if (tall < .2f) return s;
        s.up = rise * (1.f / tall);
        s.scale = std::clamp(tall / .80f, .85f, 1.3f);
        return s;
    }
    // `lift` : hauteur de la partie visée au-dessus du centre, pour un adulte (torse 0,38 m, tête 0,75 m).
    Vec3 part(float lift) const { return centre + up * (lift * scale); }
    bool lying() const { return up.z < .6f; }
};

// Corps mou humain : 22 morceaux, toujours numérotés pareil (relevé en jeu sur une femme et sur un grand gabarit).
// Bassin 0 à 2, ventre 3, cuisses 4-5, dos 6 et 9, haut du torse 10 à 12, bras 13-14 et 16-17, tête 15, mains 20-21.
constexpr uint32_t HumanCorpseParts = 22;
inline uint32_t humanCorpsePart(float lift) { return lift < .20f ? 3u : lift < .50f ? 9u : lift < .68f ? 12u : 15u; }
inline bool humanLimb(uint32_t part) {
    return part == 4 || part == 5 || part == 7 || part == 8 || part == 13 || part == 14 || (part >= 16 && part <= 21);
}

// Autre squelette. Le morceau à clouer : le plus près de la hauteur visée sur l'axe du corps. La boîte d'un bras tendu en biais est aussi
// volumineuse que celle du torse, et plus près de la lame : seule la silhouette les distingue.
inline uint32_t corpsePart(const PxBounds* box, const Vec3* middle, uint32_t count, const CorpseShape& shape, float lift) {
    const Vec3 wanted = shape.part(lift);
    uint32_t best = count;
    float least = 1e9f;
    for (uint32_t i = 0; i < count; ++i) {
        const float score = len3(middle[i] - wanted) + .20f * (1.f - bulk(box[i]));
        if (score < least) least = score, best = i;
    }
    return best;
}

// Déplacement qui amène le milieu du torse sur la lame, à quelques centimètres près.
inline Vec3 corpseSlide(const Vec3& middle, const Vec3& nail, const Vec3& axis) {
    constexpr float Off = .04f;
    const Vec3 away = nail - middle;
    const Vec3 along = axis * dot3(away, axis), across = away - along;
    const float a = len3(along), c = len3(across);
    return along * (a > Off ? (a - Off) / a : 0.f) + across * (c > Off ? (c - Off) / c : 0.f);
}

// Le morceau du corps traversé : le plus près de la plaie, puis celui de l'os visé (cadavres entassés).
// Une main refermée sur la lame est aussi près de la plaie que le torse : à place égale, le morceau volumineux gagne.
inline bool scoreCorpseBody(float massKg, const PxBounds& b, const Vec3& bodyPos, const Vec3& point, const Vec3& bone,
                            float maxGapM, float& outScore) {
    if (!std::isfinite(massKg) || massKg < .15f || !finite3(bodyPos)) return false;
    const auto out = [](float v, float lo, float hi) { return v < lo ? lo - v : (v > hi ? v - hi : 0.f); };
    const float gap = len3({out(point.x, b.lo[0], b.hi[0]), out(point.y, b.lo[1], b.hi[1]), out(point.z, b.lo[2], b.hi[2])});
    const float span = std::max({b.hi[0] - b.lo[0], b.hi[1] - b.lo[1], b.hi[2] - b.lo[2]});
    if (!std::isfinite(gap) || gap > maxGapM || !(span >= .04f && span <= 1.75f)) return false;
    outScore = gap * 2.f + trunkScore(b, {(b.lo[0] + b.hi[0]) * .5f, (b.lo[1] + b.hi[1]) * .5f, (b.lo[2] + b.hi[2]) * .5f}, bone);
    return std::isfinite(outScore);
}

}
