#pragma once

#include "climb_ik.hpp"

#include <array>
#include <cstdint>
#include <cstring>
#include <span>
#include <vector>

// Bassin, genoux et pas d'un ennemi vivant. Le port plie la tête et le buste (VRNpcGrip) sans toucher au bassin : ici le
// bassin se déplace avant lui, dans la même pose, et les jambes se replient pour garder les pieds où ils sont.
// Un ennemi soulevé part avec ses deux pieds ; ses jambes pendent alors sous le bassin.
// Aucun appel au jeu dans cet en-tête : tout est vérifiable hors ligne.
namespace pco::body {
using climb_ik::Quaternion;
using traversal::Vector;

inline constexpr float MaxHipShift = .30f;   // m, horizontal, depuis le milieu des pieds
inline constexpr float MaxHipDrop = .34f;    // m : genoux pliés, jamais à terre
inline constexpr float MaxFootShift = .60f;  // m : pied laissé en arrière par un pas
inline constexpr float MaxFootLift = .20f;   // m : pied levé pendant un pas
inline constexpr float MaxLift = .55f;       // m : ennemi soulevé, les deux pieds quittent le sol
inline constexpr float MaxSwing = .18f;      // m : jambes pendantes en retard sur le bassin
inline constexpr float ToeDrop = .62f;       // rad : pointe du pied d'une jambe pendante
inline constexpr float LegStretch = .985f;   // part de la jambe tendue utilisable
inline constexpr float LegFold = .42f;
inline constexpr size_t TouchedBones = 7;

struct Command {
    Vector hips{};
    std::array<Vector, 2> feet{};
    float hang{};  // 0 : pieds tenus ; 1 : jambes pendantes
};

inline float liftOf(const Command& c) { return std::clamp(std::min(c.feet[0].z, c.feet[1].z), 0.f, MaxLift); }

inline Command limited(Command c) {
    const auto level = [](Vector v, float most) {
        const auto flat = traversal::limit({v.x, v.y, 0}, most);
        return Vector{flat.x, flat.y, v.z};
    };
    const float lift = liftOf(c), lowest = std::max(0.f, std::min(c.feet[0].z, c.feet[1].z));
    for (auto& foot : c.feet) {
        foot = level(foot, MaxFootShift);
        foot.z = lift+std::clamp(foot.z-lowest, 0.f, MaxFootLift);
    }
    const Vector middle{(c.feet[0].x+c.feet[1].x)*.5f, (c.feet[0].y+c.feet[1].y)*.5f, 0};
    c.hips = middle+level(c.hips-middle, MaxHipShift);
    c.hips.z = std::clamp(c.hips.z, lift-MaxHipDrop, lift);
    c.hang = std::clamp(c.hang, 0.f, std::min(1.f, lift/.25f));
    return c;
}

inline bool finite(const Command& c) {
    return traversal::finite(c.hips) && traversal::finite(c.feet[0]) && traversal::finite(c.feet[1]) && std::isfinite(c.hang);
}

// Os utiles d'un squelette humain, par leurs parents. `touched` : bassin, puis cuisse, tibia et pied de chaque côté.
struct Skeleton {
    std::vector<int16_t> parents;
    std::array<int, TouchedBones> touched{};
    int hips() const { return touched[0]; }
    int upper(int side) const { return touched[1+side*3]; }
    int shin(int side) const { return touched[2+side*3]; }
    int foot(int side) const { return touched[3+side*3]; }

    bool below(int bone, int ancestor) const {
        for (int steps = 0; bone >= 0 && steps < 64; ++steps) {
            bone = parents[static_cast<size_t>(bone)];
            if (bone == ancestor) return true;
        }
        return false;
    }
    bool valid() const {
        for (const int parent : parents)
            if (parent < -1 || parent >= static_cast<int>(parents.size())) return false;
        for (const int bone : touched)
            if (bone < 0 || static_cast<size_t>(bone) >= parents.size()) return false;
        for (int side = 0; side < 2; ++side)
            if (!below(upper(side), hips()) || !below(shin(side), upper(side)) || !below(foot(side), shin(side))) return false;
        return true;
    }
};

struct Place { Vector p{}; Quaternion q{0,0,0,1}; float scale{1.f}; };

// Le jeu multiplie les positions par l'échelle des os parents. Une échelle déformée n'est pas un corps à plier.
inline std::optional<float> uniformScale(const Bone& bone) {
    const float mean = (bone.scale[0]+bone.scale[1]+bone.scale[2])/3.f;
    if (!std::isfinite(mean) || mean < .5f || mean > 2.f) return {};
    for (int k = 0; k < 3; ++k) if (std::abs(bone.scale[k]-mean) > .02f*mean) return {};
    return mean;
}

inline std::optional<Place> placeOf(const Skeleton& rig, const Bone* bones, int bone) {
    std::array<int, 64> chain{};
    size_t n = 0;
    for (int b = bone; b >= 0; b = rig.parents[static_cast<size_t>(b)]) {
        if (n == chain.size()) return {};
        chain[n++] = b;
    }
    Place at{};
    while (n) {
        const auto& joint = bones[chain[--n]];
        const auto local = climb_ik::unitRotation({joint.rotation[0], joint.rotation[1], joint.rotation[2], joint.rotation[3]});
        const auto scale = uniformScale(joint);
        if (!local || !scale) return {};
        at.p = at.p + climb_ik::rotated(at.q.data(), climb_ik::vector(joint.position)*at.scale);
        at.q = multiply(at.q.data(), local->data());
        at.scale *= *scale;
    }
    if (!traversal::finite(at.p)) return {};
    return at;
}

inline void setRotation(Bone& bone, const Quaternion& q) {
    float unit[4]{q[0], q[1], q[2], q[3]};
    normalize(unit);
    std::memcpy(bone.rotation, unit, sizeof(unit));
}

// Déplace le bassin et replie les jambes sur `bones`. Rend la descente du bassin (m) par rapport à un corps droit, soulevé
// ou non, ou rien si la pose est refusée : `bones` est alors inchangé.
inline std::optional<float> solve(const Skeleton& rig, Bone* bones, const Command& asked) {
    using traversal::length;
    const auto command = limited(asked);
    const auto hips = placeOf(rig, bones, rig.hips());
    const auto base = rig.parents[static_cast<size_t>(rig.hips())] >= 0
        ? placeOf(rig, bones, rig.parents[static_cast<size_t>(rig.hips())]) : std::optional<Place>{Place{}};
    if (!hips || !base) return {};

    struct Limb { Place upper, shin, foot; float thigh, calf, reach; Vector target; };
    std::array<Limb, 2> legs{};
    Vector moved = hips->p + command.hips;
    float drop = 0;
    for (int side = 0; side < 2; ++side) {
        const auto a = placeOf(rig, bones, rig.upper(side)), b = placeOf(rig, bones, rig.shin(side)),
                   c = placeOf(rig, bones, rig.foot(side));
        if (!a || !b || !c) return {};
        auto& leg = legs[static_cast<size_t>(side)];
        leg = {*a, *b, *c, length(b->p-a->p), length(c->p-b->p), 0, c->p+command.feet[static_cast<size_t>(side)]};
        if (leg.thigh < .10f || leg.calf < .10f || leg.thigh > 1.5f || leg.calf > 1.5f) return {};
        // Une animation peut déjà tendre la jambe un peu plus : ne pas la plier pour autant.
        leg.reach = std::max((leg.thigh+leg.calf)*LegStretch, std::min(length(c->p-a->p), leg.thigh+leg.calf-.0005f));
        const Vector joint = moved+(a->p-hips->p);
        if (command.hang > 0) {
            // Jambe pendante : presque droite sous la hanche, l'une un peu plus pliée que l'autre, en retard sur le bassin.
            const auto& foot = command.feet[static_cast<size_t>(side)];
            const Vector swing = traversal::limit({foot.x-command.hips.x, foot.y-command.hips.y, 0}, MaxSwing);
            const Vector rest{(c->p.x-a->p.x)*.35f+swing.x, (c->p.y-a->p.y)*.35f+swing.y+(side ? .05f : 0.f), 0};
            const float most = (leg.thigh+leg.calf)*(side ? .94f : .975f);
            const float down = std::sqrt(std::max(most*most-rest.x*rest.x-rest.y*rest.y, .25f*most*most));
            // Les pointes quittent toujours le sol : une jambe qui se déplie ne le traverse pas.
            const Vector loose{joint.x+rest.x, joint.y+rest.y, std::max(joint.z-down, c->p.z+.06f)};
            leg.target = leg.target+(loose-leg.target)*command.hang;
        }
        const float across = std::hypot(joint.x-leg.target.x, joint.y-leg.target.y);
        const float tall = std::sqrt(std::max(leg.reach*leg.reach-across*across, .09f*leg.reach*leg.reach));
        drop = std::max(drop, joint.z-leg.target.z-tall);
    }
    const float sunk = liftOf(command)-command.hips.z;
    drop = std::min(drop, std::max(0.f, MaxHipDrop-sunk));
    moved.z -= drop;

    std::array<Bone, TouchedBones> was{};
    for (size_t i = 0; i < TouchedBones; ++i) was[i] = bones[rig.touched[i]];
    const auto refuse = [&]() -> std::optional<float> {
        for (size_t i = 0; i < TouchedBones; ++i) bones[rig.touched[i]] = was[i];
        return {};
    };
    const auto local = climb_ik::rotated(inverse(base->q.data()).data(), moved-base->p)*(1.f/base->scale);
    auto& pelvis = bones[rig.hips()];
    pelvis.position[0] = local.x; pelvis.position[1] = local.y; pelvis.position[2] = local.z;

    const auto turn = [&](int bone, const Quaternion& model) {
        const int parent = rig.parents[static_cast<size_t>(bone)];
        const auto above = placeOf(rig, bones, parent);
        if (!above) return false;
        setRotation(bones[bone], multiply(inverse(above->q.data()).data(), model.data()));
        return true;
    };
    const float dip = -.5f*ToeDrop*command.hang;
    const Quaternion toes{std::sin(dip), 0, 0, std::cos(dip)};
    for (int side = 0; side < 2; ++side) {
        const auto& leg = legs[static_cast<size_t>(side)];
        const auto now = placeOf(rig, bones, rig.upper(side));
        if (!now) return refuse();
        Vector reach = leg.target-now->p;
        const float apart = length(reach);
        if (apart < .05f) return refuse();
        const Vector toward = reach*(1.f/apart);
        const float span = std::clamp(apart, (leg.thigh+leg.calf)*LegFold, leg.reach);
        const Vector ankle = now->p+toward*span;
        // Le genou reste dans le plan où l'animation le plie ; une jambe droite plie vers l'avant (l'ennemi regarde +Y).
        const Vector natural = leg.foot.p-leg.upper.p;
        const float stance = length(natural);
        if (stance < .05f) return refuse();
        Vector pole = traversal::onPlane(leg.shin.p-leg.upper.p, natural*(1.f/stance))+Vector{0,.02f,0};
        pole = traversal::onPlane(pole, toward);
        if (length(pole) < .004f) pole = traversal::onPlane({0,1,0}, toward);
        if (length(pole) < .004f) return refuse();
        const float mid = (leg.thigh*leg.thigh-leg.calf*leg.calf+span*span)/(2.f*span);
        const float bend = std::sqrt(std::max(0.f, leg.thigh*leg.thigh-mid*mid));
        const Vector knee = now->p+toward*mid+pole*(bend/length(pole));

        const auto thighTurn = climb_ik::turnBetween(leg.shin.p-leg.upper.p, knee-now->p);
        if (!turn(rig.upper(side), multiply(thighTurn.data(), leg.upper.q.data()))) return refuse();
        const auto carried = climb_ik::rotated(thighTurn.data(), leg.foot.p-leg.shin.p);
        const auto shinTurn = multiply(climb_ik::turnBetween(carried, ankle-knee).data(), thighTurn.data());
        if (!turn(rig.shin(side), multiply(shinTurn.data(), leg.shin.q.data()))
            || !turn(rig.foot(side), multiply(toes.data(), leg.foot.q.data()))) return refuse();
    }
    for (const int bone : rig.touched)
        for (int k = 0; k < 4; ++k)
            if (!std::isfinite(bones[bone].position[k]) || !std::isfinite(bones[bone].rotation[k])) return refuse();
    return drop+sunk;
}

// Le jeu peut resservir une pose déjà modifiée, ou la copier dans un autre tampon. Retrouver alors la pose d'origine,
// pour ne jamais ajouter un déplacement au précédent.
class Retained {
    struct Record {
        uintptr_t buffer{};
        bool used{};
        std::array<Bone, TouchedBones> before{}, after{};
    };
    std::array<Record, 4> records{};
    size_t next{};

    static bool same(const void* a, const void* b, size_t size) { return std::memcmp(a, b, size) == 0; }

public:
    void restore(const Skeleton& rig, Bone* bones) const {
        const Record* own = nullptr;
        for (const auto& record : records) {
            if (!record.used) continue;
            if (record.buffer == reinterpret_cast<uintptr_t>(bones)) own = &record;
            bool all = true;
            for (size_t i = 0; all && i < TouchedBones; ++i)
                all = same(&bones[rig.touched[i]], &record.after[i], sizeof(Bone));
            if (!all) continue;
            for (size_t i = 0; i < TouchedBones; ++i) bones[rig.touched[i]] = record.before[i];
            return;
        }
        if (!own) return;
        // Pose rafraîchie en partie : ne rendre que les canaux qui portent encore notre valeur exacte.
        for (size_t i = 0; i < TouchedBones; ++i) {
            auto& bone = bones[rig.touched[i]];
            if (same(bone.position, own->after[i].position, sizeof(bone.position)))
                std::memcpy(bone.position, own->before[i].position, sizeof(bone.position));
            if (same(bone.rotation, own->after[i].rotation, sizeof(bone.rotation)))
                std::memcpy(bone.rotation, own->before[i].rotation, sizeof(bone.rotation));
        }
    }

    std::optional<float> apply(const Skeleton& rig, Bone* bones, const Command& command) {
        restore(rig, bones);
        Record* slot = nullptr;
        for (auto& record : records)
            if (record.used && record.buffer == reinterpret_cast<uintptr_t>(bones)) slot = &record;
        if (!slot) {
            slot = &records[next];
            next = (next+1)%records.size();
        }
        slot->used = false;
        slot->buffer = reinterpret_cast<uintptr_t>(bones);
        for (size_t i = 0; i < TouchedBones; ++i) slot->before[i] = bones[rig.touched[i]];
        const auto drop = solve(rig, bones, command);
        if (!drop) return {};
        for (size_t i = 0; i < TouchedBones; ++i) slot->after[i] = bones[rig.touched[i]];
        slot->used = true;
        return drop;
    }
};

// Part du déplacement encore appliquée : entière tant que le script la demande, puis fondue.
inline float fade(uint64_t now, uint64_t asked, uint64_t released) {
    constexpr uint64_t Silence = 300;
    constexpr float FadeMs = 200.f;
    uint64_t from = released;
    if (!from && now > asked && now-asked > Silence) from = asked+Silence;
    if (!from || now <= from) return 1.f;
    const float left = 1.f-static_cast<float>(now-from)/FadeMs;
    return left <= 0.f ? 0.f : left*left*(3.f-2.f*left);
}

inline Command scaled(const Command& c, float weight) {
    return {c.hips*weight, {c.feet[0]*weight, c.feet[1]*weight}, c.hang*weight};
}
}
