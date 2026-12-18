#pragma once

#include "Anim/PcoMantisTracks.generated.hpp"
#include "articulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <span>

namespace pco {
using cvr::pco_mantis::BoneCount;
using cvr::pco_mantis::Equip;
using cvr::pco_mantis::Parent;
using cvr::pco_mantis::Pose;
using cvr::pco_mantis::Unequip;
static_assert(BoneCount == 54);

struct Blade {
    float extension = 1.0f;
    bool closingClip = false;
    physx::Articulation motion{};
};

struct Bone {
    float position[4];
    float rotation[4];
    float scale[4];
};
static_assert(sizeof(Bone) == 48);

inline void normalize(float (&q)[4]) {
    const float inverse = 1.0f / std::sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3]);
    for (auto& value : q) value *= inverse;
}

inline Pose blend(const Pose& a, const Pose& b, float weight) {
    Pose out{};
    float dot = 0.0f;
    for (int i = 0; i < 4; ++i) dot += a.rotation[i] * b.rotation[i];
    const float sign = dot < 0.0f ? -1.0f : 1.0f;
    for (int i = 0; i < 3; ++i) out.position[i] = std::lerp(a.position[i], b.position[i], weight);
    for (int i = 0; i < 4; ++i) out.rotation[i] = std::lerp(a.rotation[i], sign * b.rotation[i], weight);
    normalize(out.rotation);
    return out;
}

inline float ease(float x) {
    x = std::clamp(x, 0.0f, 1.0f);
    return x*x*(3.0f-2.0f*x);
}

inline const Pose& openPose(size_t bone) {
    return Equip[std::size(Equip) - 1][bone];
}

inline std::array<float, 4> multiply(const float* a, const float* b) {
    return {a[3]*b[0]+a[0]*b[3]+a[1]*b[2]-a[2]*b[1],
            a[3]*b[1]-a[0]*b[2]+a[1]*b[3]+a[2]*b[0],
            a[3]*b[2]+a[0]*b[1]-a[1]*b[0]+a[2]*b[3],
            a[3]*b[3]-a[0]*b[0]-a[1]*b[1]-a[2]*b[2]};
}

template<size_t Count>
inline Pose sample(const Pose (&clip)[Count][BoneCount], size_t bone, float phase) {
    const float key = std::clamp(phase, 0.0f, 1.0f) * static_cast<float>(Count-1);
    const auto first = std::min(static_cast<size_t>(key), Count-2);
    return blend(clip[first][bone], clip[first+1][bone], key-static_cast<float>(first));
}

inline std::array<float, 4> inverse(const float* q) {
    return {-q[0], -q[1], -q[2], q[3]};
}

inline std::array<float, 3> rotate(const float* q, const float* point) {
    const float vector[] = {point[0], point[1], point[2], 0.0f};
    const auto result = multiply(multiply(q, vector).data(), inverse(q).data());
    return {result[0], result[1], result[2]};
}

inline Pose localPose(const Bone& bone) {
    Pose pose{};
    std::ranges::copy_n(bone.position, 3, pose.position);
    std::ranges::copy(bone.rotation, pose.rotation);
    normalize(pose.rotation);
    return pose;
}

inline void writePose(Bone& bone, const Pose& pose) {
    std::ranges::copy(pose.position, bone.position);
    std::ranges::copy(pose.rotation, bone.rotation);
}

inline Pose compose(const Pose& parent, const Pose& child) {
    Pose model = child;
    const auto offset = rotate(parent.rotation, child.position);
    for (int axis = 0; axis < 3; ++axis) model.position[axis] = parent.position[axis]+offset[axis];
    std::ranges::copy(multiply(parent.rotation, child.rotation), model.rotation);
    normalize(model.rotation);
    return model;
}

inline Pose relativeTo(const Pose& parent, const Pose& model) {
    Pose local = model;
    const auto orientation = inverse(parent.rotation);
    for (int axis = 0; axis < 3; ++axis) local.position[axis] -= parent.position[axis];
    const auto position = rotate(orientation.data(), local.position);
    std::ranges::copy(position, local.position);
    std::ranges::copy(multiply(orientation.data(), model.rotation), local.rotation);
    normalize(local.rotation);
    return local;
}

inline Pose clipPose(size_t index, Blade blade) {
    const auto& stowed = Unequip[std::size(Unequip)-1][index];
    if (blade.extension == 0.0f) return stowed;
    if (blade.closingClip) {
        const auto key = sample(Unequip, index, 1.0f-blade.extension);
        // Join the first authored retraction key to the port's steady open pose.
        return blend(openPose(index), key, ease((1.0f-blade.extension)/.15f));
    }
    const auto key = sample(Equip, index, blade.extension);
    // Both directions share the exact same closed pose. The clips begin in slightly different poses.
    return blend(stowed, key, ease(blade.extension/.20f));
}

inline constexpr size_t ArmJointCount = BoneCount/2;
inline constexpr std::array<size_t, 7> SuspensionPanels{2, 3, 4, 6, 7, 8, 9};
inline constexpr size_t WristSocket = 10;
inline constexpr size_t BladePivot = 11;
inline constexpr size_t EdgeBase = 15;
inline constexpr size_t EdgeCarrier = 18;
inline constexpr size_t EdgeRail = 19;
inline constexpr size_t EdgeTip = 20;
inline constexpr size_t BladePiston = 21;
inline constexpr size_t CasingHinge = 22;
inline constexpr float OpeningRailStroke = .455f;
inline constexpr float OpeningCarrierStroke = OpeningRailStroke*.35f;
inline constexpr float ClosingRailStroke = .483f;
inline constexpr float ClosingCarrierStroke = .098f;
// Orientation of each suspension root in the anatomical frame of the pinned 0.2.5.9 profile.
inline constexpr float StockMount[2][4] = {
    {-.241117011f, -.288679028f, .69135071f, .616896427f},
    {.616898474f, -.691354974f, -.288672374f, .241107514f},
};
using ArmPose = std::array<Pose, ArmJointCount>;

inline bool wristSupport(size_t joint) {
    return joint == 0 || joint == 1 || joint == 5 || joint == WristSocket;
}

inline Pose retarget(const Pose& stock, const Pose& opened, const Pose& key,
                     const std::array<float, 4>& parentFrame, const std::array<float, 4>& jointFrame,
                     float scale) {
    Pose target = stock;
    const float offset[] = {key.position[0]-opened.position[0], key.position[1]-opened.position[1],
                            key.position[2]-opened.position[2]};
    const auto displacement = rotate(parentFrame.data(), offset);
    for (int k = 0; k < 3; ++k) target.position[k] += displacement[k]*scale;
    const auto rotation = multiply(multiply(parentFrame.data(), key.rotation).data(), inverse(jointFrame.data()).data());
    std::ranges::copy(rotation, target.rotation);
    normalize(target.rotation);
    return target;
}

inline float magnitude(const float* vector) {
    return std::hypot(vector[0], vector[1], vector[2]);
}

inline void alignEdge(Pose& base, const float* fittedAxis, const float* foldedAxis, float weight) {
    const float a = magnitude(fittedAxis), b = magnitude(foldedAxis);
    if (a < 1.0e-5f || b < 1.0e-5f) return;
    Pose turn{{0,0,0}, {
        (fittedAxis[1]*foldedAxis[2]-fittedAxis[2]*foldedAxis[1])/(a*b),
        (fittedAxis[2]*foldedAxis[0]-fittedAxis[0]*foldedAxis[2])/(a*b),
        (fittedAxis[0]*foldedAxis[1]-fittedAxis[1]*foldedAxis[0])/(a*b),
        1.0f+(fittedAxis[0]*foldedAxis[0]+fittedAxis[1]*foldedAxis[1]+fittedAxis[2]*foldedAxis[2])/(a*b)
    }};
    if (turn.rotation[3] < 1.0e-5f) return;
    normalize(turn.rotation);
    const Pose identity{{0,0,0},{0,0,0,1}};
    const auto rotation = blend(identity, turn, weight);
    std::ranges::copy(multiply(base.rotation, rotation.rotation), base.rotation);
    normalize(base.rotation);
}

inline void slideEdge(ArmPose& motion, const ArmPose& stock, Blade blade) {
    // blade02 carries two nested rigid pieces, blade03 (carrier) and blade04 (outer rail).
    // blade05 is the end marker. The port's open 02-to-05 vector defines the slide axis.
    // The two strokes keep their meshes overlapping across the full range of travel.
    const auto& axis = stock[EdgeTip].position;
    const float start = blade.closingClip ? .18f : .24f;
    const float finish = blade.closingClip ? .84f : .90f;
    const float remaining = 1.0f-ease((blade.extension-start)/(finish-start));
    for (const auto joint : {EdgeCarrier, EdgeRail, EdgeTip}) {
        motion[joint] = stock[joint];
        const float stroke = blade.closingClip ? (joint == EdgeCarrier ? ClosingCarrierStroke : ClosingRailStroke)
                                              : (joint == EdgeCarrier ? OpeningCarrierStroke : OpeningRailStroke);
        const float travel = stroke*remaining;
        for (int k = 0; k < 3; ++k) motion[joint].position[k] -= axis[k]*travel;
    }
}

inline ArmPose modelPoses(const ArmPose& local, size_t first) {
    ArmPose model;
    model[0] = {{0,0,0}, {0,0,0,1}};
    for (size_t joint = 1; joint < ArmJointCount; ++joint) {
        const size_t parent = static_cast<size_t>(Parent[first+joint])-first;
        model[joint] = compose(model[parent], local[joint]);
    }
    return model;
}

inline ArmPose animateMechanism(const ArmPose& stock, const ArmPose& stockModel, Blade blade, float scale) {
    ArmPose motion{};
    std::array<std::array<float, 4>, ArmJointCount> bases;
    bases[0] = {0,0,0,1};
    for (size_t joint = 1; joint < ArmJointCount; ++joint) {
        const size_t parent = static_cast<size_t>(Parent[joint]);
        const Pose& opened = openPose(joint);
        bases[joint] = multiply(inverse(stock[joint].rotation).data(), multiply(bases[parent].data(), opened.rotation).data());
        motion[joint] = retarget(stock[joint], opened, clipPose(joint, blade), bases[parent], bases[joint], scale);
    }
    // The main pin follows its authored guide, returning to the calibrated VR pivot at full extension.
    const auto closedPin = rotate(bases[BladePivot].data(), clipPose(EdgeBase, blade).position);
    for (int k = 0; k < 3; ++k) {
        motion[EdgeBase].position[k] = std::lerp(closedPin[k]*scale, motion[EdgeBase].position[k], ease(blade.extension));
    }
    const auto nativeAxis = rotate(bases[EdgeBase].data(), clipPose(EdgeTip, blade).position);
    alignEdge(motion[EdgeBase], stock[EdgeTip].position, nativeAxis.data(), 1.0f-ease(blade.extension));
    slideEdge(motion, stock, blade);
    auto result = modelPoses(motion, 0);
    // Keep the real suspension and hand welded to the controller. Transfer the virtual
    // suspension motion to the mechanical assembly around its original hinge centre.
    float mountOffset[3];
    for (int k = 0; k < 3; ++k) mountOffset[k] = stockModel[BladePivot].position[k]-result[BladePivot].position[k];
    for (size_t joint = 1; joint < ArmJointCount; ++joint) {
        if (wristSupport(joint)) {
            result[joint] = stockModel[joint];
        } else if (joint >= BladePivot) {
            for (int k = 0; k < 3; ++k) result[joint].position[k] += mountOffset[k];
        }
    }
    return result;
}

inline void guideClosingEdge(Pose& hinge, const Pose& tip, const float* mount, float targetWidth) {
    // Remove the sideways sweep from the two-handed animation in the forearm's
    // anatomical frame. Keep the swing and slide coupled at the edge's hinge.
    const auto edge = relativeTo(hinge, tip);
    const auto current = rotate(mount, rotate(hinge.rotation, edge.position).data());
    const float length = magnitude(current.data());
    const float sagittalLength = std::hypot(current[1], current[2]);
    if (length < 1.0e-5f || sagittalLength < 1.0e-5f) return;
    const float pivot = rotate(mount, hinge.position)[0];
    const float across = std::clamp(targetWidth-pivot, -length, length);
    const float projected = std::sqrt(std::max(0.0f, length*length-across*across))/sagittalLength;
    const float target[] = {across, current[1]*projected, current[2]*projected};
    const auto parentRotation = inverse(hinge.rotation);
    const auto corrected = rotate(parentRotation.data(), rotate(inverse(mount).data(), target).data());
    alignEdge(hinge, edge.position, corrected.data(), 1.0f);
}

inline std::array<float, 3> mirrorVector(const float* offset) {
    auto anatomical = rotate(StockMount[0], offset);
    anatomical[0] = -anatomical[0];
    return rotate(inverse(StockMount[1]).data(), anatomical.data());
}

inline ArmPose mirrorMotion(const ArmPose& left, const ArmPose& right, const ArmPose& animated, float scaleRatio) {
    auto result = right;
    // The original clip choreographs both arms asymmetrically. Mirror only the motion
    // of the mechanism in anatomy, then apply it to this arm's own stock mount.
    for (size_t joint = 1; joint < ArmJointCount; ++joint) {
        if (wristSupport(joint)) continue;
        const auto& key = animated[joint];
        const auto& base = left[joint];
        const float offset[] = {key.position[0]-base.position[0], key.position[1]-base.position[1],
                                key.position[2]-base.position[2]};
        const auto displacement = mirrorVector(offset);
        auto& target = result[joint];
        for (int k = 0; k < 3; ++k) target.position[k] += displacement[k]*scaleRatio;
        const auto delta = multiply(key.rotation, inverse(base.rotation).data());
        const auto axis = mirrorVector(delta.data());
        const float rotation[] = {-axis[0], -axis[1], -axis[2], delta[3]};
        std::ranges::copy(multiply(rotation, target.rotation), target.rotation);
        normalize(target.rotation);
    }
    return result;
}

inline float seatClosingEdge(ArmPose& model, const ArmPose& stock, size_t side, float extension, float scale) {
    // The stock clip leaves the cutter outside the casing. Keep the three pieces on
    // their own rails and guide the folded assembly along the anatomical forearm axis.
    const float seating = ease((.62f-extension)/.50f);
    const Pose hinge = model[EdgeBase];
    const auto& mount = StockMount[side];
    const auto mountInverse = inverse(mount);
    Pose socket = stock[EdgeBase];
    constexpr float forearmAxis[] = {0,1,0};
    const auto forward = rotate(mountInverse.data(), forearmAxis);
    const auto axis = relativeTo(stock[EdgeBase], stock[EdgeTip]);
    const auto slideDirection = rotate(inverse(socket.rotation).data(), forward.data());
    alignEdge(socket, axis.position, slideDirection.data(), 1.0f);
    // Keep the edge above the wrist while the rail passes it, then lower the stack.
    const float clearance = .040f*ease(extension/.25f);
    const float intoForearm[] = {side == 0 ? .0084f : -.0084f, -.2184f, -.0078f+clearance};
    const auto offset = rotate(mountInverse.data(), intoForearm);
    for (size_t k = 0; k < 3; ++k) socket.position[k] = stock[WristSocket].position[k]+scale*offset[k];
    const float openedWidth = rotate(mount, stock[EdgeTip].position)[0];
    const float dockedWidth = rotate(mount, socket.position)[0];
    Pose guided = hinge;
    guideClosingEdge(guided, model[EdgeTip], mount, std::lerp(dockedWidth, openedWidth, ease(extension)));
    model[EdgeBase] = blend(guided, socket, seating);
    for (const size_t joint : {EdgeCarrier, EdgeRail, EdgeTip, BladePiston}) {
        model[joint] = compose(model[EdgeBase], relativeTo(hinge, model[joint]));
    }
    // Nest the side panels with the housing after the rails have started to overlap.
    const float closingCasing = ease((.32f-extension)/.32f)*scale;
    const float inset[] = {side == 0 ? .028f : -.028f, 0, -.038f};
    const auto panelTravel = rotate(mountInverse.data(), inset);
    for (size_t joint = CasingHinge; joint < ArmJointCount; ++joint) {
        for (size_t k = 0; k < 3; ++k) model[joint].position[k] += panelTravel[k]*closingCasing;
    }
    const float pistonInset[] = {0, .019f, .041f};
    const auto pistonTravel = rotate(mountInverse.data(), pistonInset);
    for (size_t k = 0; k < 3; ++k) model[BladePiston].position[k] += pistonTravel[k]*closingCasing;
    // The original carrier is longer than the skin opening even at the slide stop.
    // Compress the nested cutter during the final insertion.
    return std::lerp(1.0f, .38f, ease((.38f-extension)/.315f));
}

inline float foldCasing(ArmPose& model, size_t side, float extension, float scale) {
    // The deployed shell remains wider than the factory sleeve after the cutter is
    // packed. Seat the shell and outer panels inside the sleeve before it takes over.
    const float closure = ease((.27f-extension)/.27f);
    const float inset[] = {side == 0 ? .008f : -.008f, -.032f, -.004f};
    const auto travel = rotate(inverse(StockMount[side]).data(), inset);
    for (size_t joint = CasingHinge; joint < ArmJointCount; ++joint) {
        for (size_t k = 0; k < 3; ++k) model[joint].position[k] += travel[k]*closure*scale;
    }
    const float suspensionInset[] = {side == 0 ? .019f : -.019f, 0, -.005f};
    const auto suspensionTravel = rotate(inverse(StockMount[side]).data(), suspensionInset);
    for (const size_t joint : SuspensionPanels) {
        for (size_t k = 0; k < 3; ++k) model[joint].position[k] += suspensionTravel[k]*closure*scale;
    }
    return std::lerp(1.0f, .62f, closure);
}

// Apply in blade03 space, around the actual blade02 hinge. Only move the nested rails
// and tip along their common axis. The socket, wrist, covers and piston stay in place.
inline void articulate(std::span<Bone> bones, std::span<const int32_t, BoneCount> indices,
                       size_t side, const physx::Articulation& motion, float scale) {
    if (!motion.active()) return;
    const auto at = [&](size_t i) -> Bone& { return bones[indices[side*ArmJointCount+i]]; };
    const auto carrier = localPose(at(EdgeCarrier));
    const auto base = localPose(at(EdgeBase));
    const auto piston = compose(base,localPose(at(BladePiston)));
    const auto d = motion.turn();
    const float turn[] = {d.x,d.y,d.z,d.w};
    const auto delta = multiply(multiply(carrier.rotation,turn).data(),inverse(carrier.rotation).data());
    auto moved = base;
    std::ranges::copy(multiply(base.rotation,delta.data()), moved.rotation);
    normalize(moved.rotation);
    writePose(at(EdgeBase),moved);
    writePose(at(BladePiston),relativeTo(moved,piston));
    const float slide[] = {(side == 0 ? -1.f : 1.f)*scale*motion.travel,0,0};
    const auto shift = rotate(carrier.rotation,slide);
    for (const auto joint : {EdgeCarrier, EdgeRail, EdgeTip})
        for (size_t j=0; j<3; ++j) at(joint).position[j] += shift[j];
}

// All indices must be resolved and unique before editing the live pose.
inline bool applyPose(std::span<Bone> bones, std::span<const int32_t, BoneCount> indices,
                      std::span<const int16_t> parents,
                      const std::array<Blade, 2>& blades, const std::array<float, 2>& scale = {1, 1}) {
    std::array<bool, 2048> seen{};
    if (bones.empty() || bones.size() > seen.size()) return false;
    for (const float value : scale) if (!(value >= .5f && value <= 2.0f)) return false;
    for (const int32_t index : indices) {
        if (index < 0 || static_cast<size_t>(index) >= bones.size() || seen[index]) return false;
        const auto& bone = bones[index];
        float norm = 0.0f;
        for (const auto value : bone.rotation) norm += value * value;
        if (!(norm > .5f && norm < 1.5f)) return false;
        if (!std::isfinite(bone.position[0]) || !std::isfinite(bone.position[1])
            || !std::isfinite(bone.position[2])) return false;
        seen[index] = true;
    }
    for (size_t i = 0; i < BoneCount; ++i) {
        if (Parent[i] >= 0 && (static_cast<size_t>(indices[i]) >= parents.size()
            || parents[indices[i]] != indices[Parent[i]])) return false;
    }
    const auto animateEdges = [&] {
        for (size_t side = 0; side < blades.size(); ++side)
            if (blades[side].extension == 1.f || (blades[side].closingClip && blades[side].extension > .72f))
                articulate(bones,indices,side,blades[side].motion,scale[side]);
    };
    if (blades[0].extension == 1.0f && blades[1].extension == 1.0f) {
        animateEdges();
        return true;
    }
    ArmPose left{};
    for (size_t i = 1; i < left.size(); ++i) left[i] = localPose(bones[indices[i]]);
    const auto leftModel = modelPoses(left, 0);
    for (size_t side = 0; side < blades.size(); ++side) {
        if (blades[side].extension == 1.0f) continue;
        const size_t first = side*ArmJointCount;
        auto model = animateMechanism(left, leftModel, blades[side], scale[0]);
        auto stock = leftModel;
        if (side == 1) {
            ArmPose right{};
            for (size_t i = 1; i < right.size(); ++i) right[i] = localPose(bones[indices[first+i]]);
            stock = modelPoses(right, first);
            model = mirrorMotion(leftModel, stock, model, scale[1]/scale[0]);
            // Rebuild the actual right rails from that arm's own rig. Mirroring deltas
            // independently can change the geometry between the rail and its carrier.
            ArmPose rails{};
            slideEdge(rails, right, blades[side]);
            for (const auto joint : {EdgeCarrier, EdgeRail, EdgeTip}) {
                model[joint] = compose(model[EdgeBase], rails[joint]);
            }
        }
        const float edgeScale = blades[side].closingClip
            ? seatClosingEdge(model, stock, side, blades[side].extension, scale[side]) : 1.0f;
        const float casingScale = blades[side].closingClip
            ? foldCasing(model, side, blades[side].extension, scale[side]) : 1.0f;
        for (size_t joint = 1; joint < ArmJointCount; ++joint) {
            if (wristSupport(joint)) continue;
            const size_t parent = static_cast<size_t>(Parent[first+joint])-first;
            auto& bone = bones[indices[first+joint]];
            writePose(bone, relativeTo(model[parent], model[joint]));
            if (blades[side].closingClip && (joint == EdgeBase || joint == BladePiston || joint == CasingHinge)) {
                const float localScale = joint == EdgeBase ? edgeScale
                    : joint == BladePiston ? casingScale/edgeScale : casingScale;
                for (size_t k = 0; k < 3; ++k) bone.scale[k] *= localScale;
                // The piston is attached to the edge joint, but closes with the shell.
                if (joint == BladePiston) {
                    for (size_t k = 0; k < 3; ++k) bone.position[k] /= edgeScale;
                }
            }
        }
    }
    animateEdges(); // only after the opposite opening clip has sampled its reference pose
    return true;
}

struct FrameHeader {
    int32_t family;
    int32_t count[2];
};

inline void filterContacts(FrameHeader& header, const std::array<Blade, 2>& blades) {
    if (header.family != 2) return;
    for (size_t side = 0; side < blades.size(); ++side) {
        if (blades[side].extension < 1.0f) header.count[side] = 0;
    }
}
}
