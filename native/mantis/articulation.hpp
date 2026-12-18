#pragma once

#include "physx_blade_math.hpp"

namespace pco::physx {

// blade03 local frame. Both hands use the same signed angles, but opposite rail axes.
// The measured blade02 pivot is fixed. The nested rails only slide IN from the stock stop.
struct Articulation {
    float pitch{}, yaw{}, travel{};
    bool active() const { return pitch != 0.f || yaw != 0.f || travel != 0.f; }
    Quat turn() const {
        const float y = .5f*pitch, z = .5f*yaw;
        return qmul({0.f, std::sin(y), 0.f, std::cos(y)}, {0.f, 0.f, std::sin(z), std::cos(z)});
    }
    // Same rigid transform as playback.hpp. Undo it before fitting a mount or solving a wrist.
    void transform(int side, float scale, Vec3& p, Quat& q, bool undo = false) const {
        if (!active()) return;
        const float sign = side == 0 ? 1.f : -1.f;
        const Vec3 pivot = Vec3{-.179931f, 0.f, -.041395f} * (scale*sign);
        const Vec3 retracted = pivot + Vec3{travel*scale*sign, 0.f, 0.f};
        const auto d = turn();
        const auto next = qmul(q, undo ? qconj(d) : d);
        p = p + qrot(q, undo ? retracted : pivot) - qrot(next, undo ? pivot : retracted);
        q = next;
    }
};

enum class MotionMode : int32_t { Off, Free, Hold, Contact };
struct ArmSample {
    Vec3 displacement{}; // shoulder to raw wrist, body space
    Quat mount{};
    float reach{}, bend{}, scale{1.f};
    uint64_t stamp{};
};

inline bool sampleArm(int side, const ForearmBladeRig& rig, Vec3 wrist, Quat hand,
                      uint64_t stamp, ArmSample& sample) {
    Vec3 p{};
    Quat q{}, mount{};
    const float span = rig.upperArmLen + rig.foreArmLen;
    if (!rig.hasShoulder || !finite3(rig.shoulderModel) || !(span > .25f && span <= 1.f)
        || !finite3(wrist) || !qnorm(hand)
        || !computeRawBlade3Model(side, rig, wrist, hand, p, q, mount)) return false;
    const Vec3 axis = qrot(hand, {side == 0 ? 1.f : -1.f, 0.f, 0.f});
    const Vec3 delta = wrist - rig.shoulderModel;
    sample = {delta, mount, len3(delta)/span, dot3(axis, qrot(mount, {0,0,1})), rig.deployScale, stamp};
    return sample.reach >= .08f && sample.reach < 1.8f && sample.scale >= .5f && sample.scale <= 2.f;
}

struct BladeSpring {
    ArmSample prior{};
    Articulation pose{}, lag{};
    static constexpr float ExtensionLimit = -.105f;
    uint64_t last{}, contactUntil{};
    bool armed{};
    static float ramp(float x) {
        x = std::clamp(x, 0.f, 1.f);
        return x*x*(3.f-2.f*x);
    }
    static Articulation mix(Articulation from, Articulation to, float t) {
        return {std::lerp(from.pitch,to.pitch,t), std::lerp(from.yaw,to.yaw,t), std::lerp(from.travel,to.travel,t)};
    }

    // One update per pose command. No render / simulation callback may advance this filter.
    bool step(int /*side*/, MotionMode mode, const ArmSample& s, float amount, float response, uint64_t now) {
        if (mode == MotionMode::Off || amount <= 0.f) { *this = {}; return false; }
        if (now < last || now-last > 120) *this = {};
        const float dt = last ? std::min(.05f, float(now-last)*.001f) : 0.f;
        last = now;
        if (mode == MotionMode::Hold) {
            prior = {}; lag = pose; armed = false;
            return false; // keep the exact tip while climbing, parrying or attached
        }
        if (!s.stamp || (now >= s.stamp && now-s.stamp > 120)) { *this = {}; return false; }
        if (mode == MotionMode::Contact) contactUntil = now+100;
        const bool pressed = now < contactUntil;
        Vec3 v{};
        if (prior.stamp && s.stamp > prior.stamp && s.stamp-prior.stamp <= 60) {
            const Vec3 d = s.displacement - prior.displacement;
            if (len3(d) < .20f) v = qrot(qconj(s.mount), d*(1000.f/float(s.stamp-prior.stamp)));
        }
        prior = s;
        // Keep the edge in the plane of the mechanical hinge. Sideways
        // motion opens the rail, it cannot twist the blade out of the arm.
        const float reach = ramp((s.reach-.60f)/.30f);
        const float push = ramp((v.y-.42f)/1.60f);
        const float cut = ramp((std::hypot(v.x,v.z)-.65f)/2.30f);
        const float open = std::max({reach, push, cut*.65f});
        const float bend = std::clamp(s.bend, -.55f, .55f);
        const float fold = 1.f-open;
        // Measure the raised shoulder-to-wrist vector in the forearm frame.
        // Mirrored rails share the same hinge sign. Do not pitch a straight
        // arm down just because the user extends their wrist.
        const auto arm=qrot(qconj(s.mount),s.displacement);
        const float align=arm.y>.08f ? std::clamp(std::atan2(arm.z,arm.y)-.055f,0.f,-ExtensionLimit) : 0.f;
        const float extended=ramp((s.reach-.72f)/.18f);
        const float angle=std::lerp(.142f*fold-.055f*bend,-align,extended)-.018f*push;
        Articulation target{
            std::clamp(angle,ExtensionLimit,.155f)*amount,
            0.f,
            .054f*fold*amount
        };
        if (pressed) {
            // Compress only the rail on first contact. No accumulated back-off on sustained contact.
            target = {pose.pitch, pose.yaw, std::max(pose.travel, .034f*amount)};
            lag.pitch = pose.pitch; lag.yaw = pose.yaw;
            armed = false;
        }
        const float rate = (13.f+27.f*response)*(open>.85f || pressed ? 1.20f : .78f);
        const float alpha = 1.f-std::exp(-dt*rate);
        lag = mix(lag,target,alpha);
        const auto next = mix(pose,lag,alpha);
        // Keep the synthetic tip velocity below the ordinary hit threshold, also on scaled rigs.
        const float distance = s.scale*(.59f*(std::abs(next.pitch-pose.pitch)+std::abs(next.yaw-pose.yaw))
                                       +std::abs(next.travel-pose.travel));
        pose = mix(pose,next,distance > 0.f ? std::min(1.f,.88f*dt/distance) : 1.f);
        if (!pressed && pose.travel > .022f*amount && s.reach < .77f) armed = true;
        if (armed && !pressed && pose.travel < .009f*amount && s.reach > .89f) {
            armed = false;
            return true;
        }
        return false;
    }
};
} // namespace pco::physx
