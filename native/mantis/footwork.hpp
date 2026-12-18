#pragma once

#include "traversal.hpp"

namespace pco::traversal {

struct FootPlacement {
    Vector hip;
    float reach{};
    std::optional<FootTarget> candidate;
};

inline Vector footLead(Vector movement, Vector normal) {
    return limit(onPlane(movement, normal)*.17f, .36f);
}

inline std::optional<FootTarget> wallFootPose(Vector hip, float reach, const Surface& wall, FootTarget target) {
    if (!finite(hip) || !(reach > .35f) || !valid(wall) || !::pco::traversal::wall(wall)) return {};
    const Vector delta = target.ankle-hip;
    const float distance = length(delta);
    if (!std::isfinite(distance)) return {};
    if (distance >= reach*.72f && distance <= reach-.011f && delta.z < -.13f) return target;
    // Release an unreachable support toward the hip before the next step; never move it up the wall plane.
    auto lifted = delta+wall.normal*.075f;
    lifted.z = std::min(lifted.z, -.16f);
    const auto horizontal = lifted.x*lifted.x+lifted.y*lifted.y;
    const float minimum = reach*.735f;
    if (length(lifted) < minimum) lifted.z = -std::sqrt(minimum*minimum-horizontal);
    target.ankle = hip+limit(lifted, reach-.012f);
    return target;
}

inline FootTarget looseWallFoot(Vector hip, float reach, const Surface& wall) {
    const auto normal = wall.normal;
    const auto toe = onPlane(Up, normal);
    const auto approach = std::clamp(dot(wall.point-hip, normal)+.105f, -reach*.59f, -.04f);
    const auto delta = normal*approach-toe*(reach*.68f);
    const auto lean = normal*.72f+Up*.69f;
    return {hip+delta, lean*(1.f/length(lean)), toe*(1.f/length(toe))};
}

// Distance-driven gait. Two steps per cycle, with a short flight phase in between.
// Stance is a world-space contact. During recovery the ankle follows the hip and
// lifts off the face, easing into the next landing with matching tangential velocity.
class WallStride {
public:
    using Targets = std::array<std::optional<FootTarget>,2>;

    Targets run(const std::array<FootPlacement,2>& feet, Surface face, float signedSpeed, Vector centre, Vector facing) {
        Targets output{};
        if (!valid(face) || !wall(face) || !finite(centre) || !std::isfinite(signedSpeed)
            || std::abs(signedSpeed)<.15f) { *this={}; return output; }
        const Vector forward = cross(Up,wallHeading(face.normal))*std::copysign(1.f,signedSpeed);
        const float pace = std::abs(signedSpeed);
        // Keep contact travel within reach as cadence increases with speed.
        const float cycle = std::clamp(.86f+.34f*pace,1.10f,3.10f);
        const float support = std::min(.455f,.68f/cycle);
        const float half = .5f*support*cycle;
        if (!last || dot(heading,forward)<.80f || length(centre-*last)>.50f) {
            planted={};
            phase=0;
        } else {
            const float distance=std::max(0.f,dot(centre-*last,forward));
            phase=std::fmod(phase+distance/cycle,1.f);
        }
        heading=forward;
        last=centre;
        for (size_t side=0; side<2; ++side) {
            const auto& foot=feet[side];
            const float reach=foot.reach;
            if (!(reach>.35f && reach<1.5f) || !finite(foot.hip)) { planted[side].reset(); continue; }
            const float t=std::fmod(phase+(side==0 ? 0.f : .5f),1.f);
            const bool contact=t<support;
            if (!contact || !foot.candidate) planted[side].reset();
            if (planted[side]) {
                const auto offset=planted[side]->ankle-foot.hip;
                if (length(offset)<=reach-.012f && length(offset)>=.565f*reach && offset.z<-.10f) {
                    output[side]=planted[side];
                    continue;
                }
                planted[side].reset();
            }
            const float u=std::clamp((t-support)/(1.f-support),0.f,1.f);
            const float arc=std::sin(u*3.14159265f);
            const float lift=arc*arc;
            const float progress=u*u*(3.f-2.f*u);
            const float stride=half-t*cycle+cycle*progress;
            const auto normal=face.normal;
            const auto vertical=onPlane(Up,normal);
            const auto up=vertical*(1.f/length(vertical));
            // Use the nearest actual wall probe for depth. Never plant on a missing face or a horizontal lip.
            const float clearance=dot(foot.hip-face.point,normal)-.105f;
            float depth=clearance;
            bool probed=false;
            if (foot.candidate) {
                const auto& ankle=foot.candidate->ankle;
                const float d=dot(foot.hip-ankle,normal);
                probed=finite(ankle) && std::abs(d-clearance)<.10f && d>0.f && d<.83f*reach
                    && std::abs(dot(ankle-foot.hip,forward)-stride)<.52f;
                if (probed) depth=d;
            }
            depth=std::clamp(depth,.04f,reach*.80f);
            // Looking into the face puts the knee and the front of the boot closer to it.
            // Straighten the support leg and offset the ankle to brace on the toe.
            const float frontal=std::clamp((-dot(facing,normal)-.08f)/.92f,0.f,1.f);
            depth=std::max(.025f,depth-.070f*frontal);
            const float radius=reach*(.781f+.091f*frontal);
            const float drop=std::sqrt(std::max(.10f*reach*reach,radius*radius-depth*depth));
            const float stretch=std::clamp(stride,-.51f*reach,.51f*reach);
            auto delta = forward*stretch-normal*(depth-lift*reach*.14f)-up*(drop-lift*reach*.108f);
            const float minLeg=reach*.57f;
            if (length(delta)<minLeg) delta=delta*(minLeg/length(delta));
            delta=limit(delta,reach-.014f);
            const auto lean=normal*.72f+Up*.69f;
            const auto sole=lean*(1.f/length(lean));
            const auto toe=onPlane(forward*(1.f-.50f*frontal)+up*(.18f*lift)-normal*frontal,sole);
            const FootTarget target{foot.hip+delta,sole,toe*(1.f/length(toe))};
            if (contact && probed && std::abs(dot(target.ankle-foot.hip,normal)+depth)<.01f)
                planted[side]=target;
            output[side]=target;
        }
        return output;
    }

    bool supported(size_t side) const { return planted[side].has_value(); }
    bool active() const { return last.has_value(); }

private:
    Targets planted{};
    std::optional<Vector> last;
    Vector heading{};
    float phase{};
};

class Footwork {
public:
    std::array<std::optional<FootTarget>, 2> walk(float dt, const std::array<FootPlacement, 2>& feet,
                                                  Vector wallNormal, Vector movement = {}) {
        const float pace = length(onPlane(movement, wallNormal));
        const float duration = std::clamp(.26f-pace*.048f, .13f, .26f);
        for (size_t side = 0; side < feet.size(); ++side) {
            if (!stance[side] && feet[side].candidate) {
                stance[side] = feet[side].candidate;
                hipAtContact[side] = feet[side].hip;
            }
        }
        auto output = stance;
        if (!swing) {
            for (const auto side : {next, 1-next}) {
                const auto& foot = feet[side];
                if (!stance[side] || !foot.candidate) continue;
                const auto onWall = onPlane(foot.hip-hipAtContact[side], wallNormal);
                const auto change = onPlane(foot.candidate->ankle-stance[side]->ankle, wallNormal);
                const auto futureHip = foot.hip+movement*(duration*.75f);
                const bool stretching = length(futureHip-stance[side]->ankle) > foot.reach*.88f;
                const float advance = stretching ? .15f : .23f;
                if (length(change) >= advance && (length(onWall) >= .20f || stretching)
                    && dot(onWall+movement*.06f,change) > 0) {
                    swing = Swing{side, 0, *stance[side], *foot.candidate, wallNormal};
                    break;
                }
            }
        }
        if (swing) {
            auto& step = *swing;
            const size_t side = step.side;
            const auto& foot = feet[side];
            const auto futureHip = foot.hip+movement*(duration*(1.f-step.progress));
            if (foot.candidate && pace > .3f && length(futureHip-step.to.ankle) > foot.reach*.95f
                && length(futureHip-foot.candidate->ankle) < length(futureHip-step.to.ankle)) {
                step.to = *foot.candidate;
            }
            step.progress = std::clamp(step.progress+dt/duration, 0.0f, 1.0f);
            const float t = step.progress;
            const float blend = t*t*(3.0f-2.0f*t);
            const float arc = std::sin(t*3.14159265f);
            output[side] = step.to;
            auto& moving = *output[side];
            moving.ankle = step.from.ankle+(step.to.ankle-step.from.ankle)*blend+(step.normal*.15f+Up*.082f)*arc;
            const auto turn = [](Vector from, Vector to, float weight) {
                const auto direction = from+(to-from)*weight;
                const float magnitude = length(direction);
                return magnitude > .10f ? direction*(1.0f/magnitude) : to;
            };
            moving.soleNormal = turn(step.from.soleNormal, step.to.soleNormal, blend);
            moving.toe = turn(step.from.toe, step.to.toe, blend);
            if (t == 1) {
                stance[side] = step.to;
                hipAtContact[side] = feet[side].hip;
                swing.reset();
                next = 1-side;
            }
        }
        return output;
    }

    std::optional<size_t> movingFoot() const { return swing ? std::optional(swing->side) : std::nullopt; }

private:
    struct Swing {
        size_t side;
        float progress;
        FootTarget from, to;
        Vector normal;
    };
    std::array<std::optional<FootTarget>, 2> stance;
    std::array<Vector, 2> hipAtContact;
    std::optional<Swing> swing;
    size_t next{};
};
}
