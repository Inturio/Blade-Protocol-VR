#pragma once

#include "playback.hpp"
#include "traversal.hpp"

namespace pco::climb_ik {
using traversal::Vector;
using Quaternion = std::array<float, 4>;

inline Vector vector(const float* p) { return {p[0], p[1], p[2]}; }
inline Vector rotated(const float* q, Vector v) {
    const float p[] = {v.x,v.y,v.z};
    return vector(rotate(q, p).data());
}

inline std::optional<Quaternion> unitRotation(Quaternion q) {
    float norm = 0;
    for (const float k : q) norm += k*k;
    if (!std::isfinite(norm) || norm < .5f || norm > 1.5f) return {};
    for (float& k : q) k /= std::sqrt(norm);
    return q;
}

// Repère du poignet relatif au manche au moment de lâcher l'arme.
// Les deux poses doivent provenir du même repère (monde ou modèle).
struct HandleGrip {
    Vector origin{};
    Quaternion turn{};
    bool ready{};

    bool capture(Vector handle,Quaternion weapon,Vector wrist,Quaternion rotation) {
        ready=false;
        const auto w=unitRotation(weapon), h=unitRotation(rotation);
        const float gap=traversal::length(wrist-handle);
        if (!w || !h || !(gap>.015f && gap<.17f)) return false;
        const auto back=inverse(w->data());
        origin=rotated(back.data(),wrist-handle);
        turn=multiply(back.data(),h->data());
        ready=true;
        return true;
    }
    // Prise choisie par les scripts : le poignet vu de l'arme. Saisi par la lame, il est loin du manche.
    bool set(Vector wrist,Quaternion rotation) {
        ready=false;
        const auto h=unitRotation(rotation);
        if (!h || !traversal::finite(wrist) || traversal::length(wrist)>1.1f) return false;
        origin=wrist;
        turn=*h;
        ready=true;
        return true;
    }
    bool resolve(Vector handle,Quaternion weapon,Vector& wrist,Quaternion& rotation) const {
        const auto w=unitRotation(weapon);
        if (!ready || !w || !traversal::finite(handle)) return false;
        wrist=handle+rotated(w->data(),origin);
        rotation=multiply(w->data(),turn.data());
        return true;
    }
};

// La seconde main est déjà posée par le port. Mémoriser sa prise relative
// après la fermeture, avant que le poids déplacé ne dévie le bras porteur.
struct PairedWrist {
    Vector offset{};
    Quaternion relative{};
    int armed{-1};
    uint64_t stamp{}, since{};
    bool seated{};

    bool follow(int lead, uint64_t now, Vector hand, Quaternion weapon, Vector& p, Quaternion& q) {
        if (armed != lead || now<stamp || now-stamp>100) {
            seated=false;
            since=now;
        }
        stamp=now;
        armed=lead;
        const auto origin=unitRotation(weapon), grip=unitRotation(q);
        if (lead<0 || lead>1 || !origin || !grip || !traversal::finite(hand) || !traversal::finite(p)) return false;
        if (!seated) {
            const float gap=traversal::length(p-hand);
            if (now-since<180 || gap<.10f || gap>.24f) return false;
            const auto back=inverse(origin->data());
            offset=rotated(back.data(),p-hand);
            relative=multiply(back.data(),grip->data());
            seated=true;
        }
        const auto target=hand+rotated(origin->data(),offset);
        if (!traversal::finite(target) || traversal::length(target-p)>.48f) return false;
        p=target;
        q=multiply(origin->data(),relative.data());
        return true;
    }

    // Place calculée par les scripts, vue du poignet porteur. Le port peut avoir posé la main à côté du manche :
    // elle y vient en douceur, sans jamais mémoriser où elle était.
    static constexpr uint64_t Arrival=120;
    bool sit(int lead, uint64_t now, Vector at, Quaternion turn, Vector hand, Quaternion weapon, Vector& p, Quaternion& q) {
        if (armed != lead || now<stamp || now-stamp>100) since=now;
        seated=false;
        stamp=now;
        armed=lead;
        const auto origin=unitRotation(weapon), local=unitRotation(turn), shown=unitRotation(q);
        if (lead<0 || lead>1 || !origin || !local || !shown || !traversal::finite(hand) || !traversal::finite(p)
            || !traversal::finite(at)) {
            armed=-1;
            return false;
        }
        const auto target=hand+rotated(origin->data(),at);
        if (!traversal::finite(target) || traversal::length(target-p)>.48f) {
            armed=-1;
            return false;
        }
        const float u=std::min(1.f,static_cast<float>(now-since)/static_cast<float>(Arrival));
        const float w=u*u*(3.f-2.f*u);
        Pose from{}, to{};
        std::ranges::copy(*shown,from.rotation);
        std::ranges::copy(multiply(origin->data(),local->data()),to.rotation);
        const auto mixed=blend(from,to,w);
        p=p+(target-p)*w;
        q={mixed.rotation[0],mixed.rotation[1],mixed.rotation[2],mixed.rotation[3]};
        return true;
    }
};

inline Quaternion smoothRotation(const Quaternion& previous, const Quaternion& desired, float dt, float timeConstant) {
    Pose from{}, to{};
    std::ranges::copy(previous, from.rotation);
    std::ranges::copy(desired, to.rotation);
    const auto smoothed = blend(from, to, 1.0f-std::exp(-dt/timeConstant));
    return {smoothed.rotation[0], smoothed.rotation[1], smoothed.rotation[2], smoothed.rotation[3]};
}

inline Quaternion turnBetween(Vector from, Vector to) {
    const float squared = traversal::dot(from, from)*traversal::dot(to, to);
    if (!(squared > 1e-10f)) return {0,0,0,1};
    const auto axis = traversal::cross(from, to);
    const float w = std::sqrt(squared) + traversal::dot(from, to);
    const float norm = std::hypot(traversal::length(axis), w);
    if (norm > 1e-6f) return {axis.x/norm, axis.y/norm, axis.z/norm, w/norm};
    const auto other = traversal::cross(from, std::abs(from.x) > std::abs(from.y) ? Vector{0,1,0} : Vector{1,0,0});
    const float otherLength = traversal::length(other);
    return {other.x/otherLength, other.y/otherLength, other.z/otherLength, 0};
}

// Résolution géométrique à deux segments. Conserver le plan du coude,
// les longueurs et les phalanges. En extension, s'arrêter à la portée réelle.
inline std::optional<std::array<Quaternion,2>> alignSupport(Vector shoulder, Vector elbow, Vector wrist, Vector goal, int side) {
    using traversal::length;
    using traversal::dot;
    const Vector upper=elbow-shoulder, fore=wrist-elbow, delta=goal-shoulder;
    const float a=length(upper), b=length(fore), span=length(delta);
    if (!(a>.15f && a<.44f && b>.15f && b<.42f && span>.06f && span<a+b+.32f)) return {};
    const auto axis=delta*(1.f/span);
    const float d=std::clamp(span,std::max(.10f,std::abs(a-b)+.02f),a+b-.001f);
    const float projection=(a*a-b*b+d*d)/(2*d);
    const float height=std::sqrt(std::max(0.f,a*a-projection*projection));
    auto normal=upper-axis*dot(upper,axis);
    if (length(normal)<.01f) {
        const Vector down{side ? .5f : -.5f,0,-1};
        normal=down-axis*dot(down,axis);
    }
    if (length(normal)<.001f) return {};
    const auto pivot=axis*projection+normal*(height/length(normal));
    return std::array<Quaternion,2>{turnBetween(upper,pivot),turnBetween(fore,axis*d-pivot)};
}

// Positions et rotations proviennent de la même passe FK. Ne publier les
// trois rotations locales qu'après vérification de toute la chaîne du bras.
template<class ReadPosition, class ReadRotation>
bool seatArm(Bone* pose, int count, const int16_t* parents, int side, Vector target, const Quaternion& q,
             ReadPosition position, ReadRotation rotation) {
    if (!pose || !parents || count<=24 || side<0 || side>1 || !unitRotation(q)) return false;
    const int wrist=23+side;
    const auto old=position(wrist);
    // Le squelette FPP peut contenir des intermédiaires de torsion.
    const auto joint=[&](int child) {
        int j=parents[child];
        for (int n=0;n<6 && j>=0 && j<count;++n,j=parents[j]) {
            if (traversal::length(position(child)-position(j))>.15f) return j;
        }
        return -1;
    };
    const int fore=joint(wrist);
    const int upper=fore>=0 ? joint(fore) : -1;
    if (upper<0) return false;
    const auto delta=alignSupport(position(upper),position(fore),old,target,side);
    if (!delta) return false;
    const std::array<int,3> joints{upper,fore,wrist};
    const std::array<Quaternion,3> turns{(*delta)[0],(*delta)[1],multiply(q.data(),inverse(rotation(wrist)).data())};
    Quaternion previous{0,0,0,1};
    std::array<Quaternion,3> changed{};
    for (size_t j=0;j<3;++j) {
        const int node=joints[j], parent=parents[node];
        if (parent<0 || parent>=count) return false;
        const auto changedParent=multiply(previous.data(),rotation(parent));
        const auto changedNode=multiply(turns[j].data(),rotation(node));
        const auto next=unitRotation(multiply(inverse(changedParent.data()).data(),changedNode.data()));
        if (!next) return false;
        changed[j]=*next;
        previous=turns[j];
    }
    for (size_t j=0;j<3;++j) std::ranges::copy(changed[j],pose[joints[j]].rotation);
    return true;
}

// Rotate the pinned wrist and the tip offset together. Always work from
// the original contact, so a change of heading cannot accumulate roll.
struct WallPin {
    Quaternion rotation;
    Vector offset;
    Vector correction{};
    Quaternion original;
    Vector reach, axis;
    Quaternion turn{0,0,0,1};

    WallPin(Quaternion q, Vector delta, Vector blade) :
        rotation(q), offset(delta), original(q), reach(delta), axis(blade) {}

    // Visual steering must not create artificial pull in the climbing solver.
    Vector freeTip(Vector rawWrist) const { return rawWrist + reach; }

    void steer(Vector normal, float speed, float weight, float dt, Vector toGrip={}) {
        Quaternion goal{0,0,0,1};
        const auto span=traversal::length(toGrip);
        const bool fixed=span>.08f && span<1.6f;
        if ((fixed || weight>0.f) && traversal::length(axis)>.05f) {
            // On a ceiling the normal points down and there is no preferred
            // azimuth. Follow the projected hand direction rather than world up.
            const auto across=fixed ? traversal::limit(traversal::onPlane(toGrip,normal)*(.82f/span),.62f)
                                    : Vector{};
            const auto tangent=traversal::cross(traversal::Up,traversal::wallHeading(normal));
            const auto target=normal*-1.f+across*(1.f-weight)-tangent*(std::clamp(speed*.035f,-.21f,.21f)*weight);
            const auto q=turnBetween(axis,target);
            const float half=std::acos(std::clamp(q[3],0.f,1.f));
            if (half>.0001f) {
                const float limited=std::min(.15f,half)*(fixed ? 1.f : weight);
                const float scale=std::sin(limited)/std::sin(half);
                goal={q[0]*scale,q[1]*scale,q[2]*scale,std::cos(limited)};
            }
            // Discard the tangential lag of the previous station progressively.
            const auto drift=traversal::onPlane(correction,normal);
            correction=correction-drift*std::min(1.f,dt*18.f*weight);
        }
        turn=smoothRotation(turn,goal,dt,.16f);
        rotation=multiply(turn.data(),original.data());
        offset=rotated(turn.data(),reach);
    }
};

struct Leg {
    Vector hip, knee, ankle, heel, toe;
    float reach() const { return traversal::length(hip-knee)+traversal::length(knee-ankle); }
};

// Three local rotations in order from the hip. The stock translations and scale remain intact.
inline std::optional<std::array<Quaternion, 3>> solve(const Leg& leg, const traversal::FootTarget& target,
        const float* parent, const float* thigh, const float* foot, int side, bool running = false) {
    using traversal::length;
    using traversal::dot;
    using traversal::cross;
    const float thighLength = length(leg.knee-leg.hip), shinLength = length(leg.ankle-leg.knee);
    // In the pinned rig the pelvis has its lateral axis along +Z and its forward axis in XY.
    // Both shin bones are straight at bind and flex only about thigh-local -Z, with mirrored offsets along X.
    const auto right = rotated(parent, {0,0,1});
    const auto forward = rotated(parent, {-.245f,-.970f,0});
    const auto pole = forward + right*(side == 0 ? -.18f : .18f) + (running ? target.toe*.32f : Vector{});
    const auto fitted = traversal::fitLeg(leg.hip, leg.hip+pole, target, thighLength, shinLength,running);
    if (!fitted) return {};

    const auto upper = (fitted->knee-leg.hip)*(1.0f/thighLength);
    const auto lower = (fitted->ankle-fitted->knee)*(1.0f/shinLength);
    const auto plane = cross(upper, lower);
    const float bend = length(plane);
    if (bend < .015f) return {};
    const auto hinge = plane*(1.0f/bend);
    if (dot(hinge, right) > -.35f) return {};
    const float flexion = std::atan2(bend, dot(upper, lower));
    if (flexion > (running ? 2.00f : 1.56f)) return {};
    const float sign = side == 0 ? 1.f : -1.f;
    const auto aimUpper = turnBetween(rotated(thigh, {sign,0,0}), upper);
    const auto aimed = multiply(aimUpper.data(), thigh);
    const auto twist = turnBetween(rotated(aimed.data(), {0,0,-1}), hinge);
    const auto hipRot = multiply(twist.data(), aimed.data());
    const Quaternion kneeLocal{0,0,-std::sin(flexion*.5f),std::cos(flexion*.5f)};
    const auto kneeRot = multiply(hipRot.data(), kneeLocal.data());

    const auto stockToe = leg.toe-leg.heel;
    const auto stockNormal = traversal::onPlane(leg.ankle-(leg.toe+leg.heel)*.5f,
        stockToe*(1.0f/std::max(length(stockToe), .001f)));
    const auto soleTurn = turnBetween(stockNormal, fitted->soleNormal);
    const auto toeTurn = turnBetween(rotated(soleTurn.data(), stockToe), fitted->toe);
    const auto aimFoot = multiply(toeTurn.data(), multiply(soleTurn.data(), foot).data());
    // The stock boot reference has a fixed pitch in the shin frame. Limit pitch, side roll and twist independently.
    constexpr Quaternion ankleNeutral{0,0,-.2881f,.9576f};
    const auto aimLocal = multiply(inverse(kneeRot.data()).data(), aimFoot.data());
    auto delta = multiply(aimLocal.data(), inverse(ankleNeutral.data()).data());
    if (delta[3] < 0) for (float& k : delta) k = -k;
    const float sine = std::hypot(delta[0], delta[1], delta[2]);
    Quaternion ankle = ankleNeutral;
    if (sine > 1e-5f) {
        const float scale = 2.0f*std::atan2(sine, delta[3])/sine;
        const Vector angles{std::clamp(delta[0]*scale,-.25f,.25f), std::clamp(delta[1]*scale,-.22f,.22f),
                            std::clamp(delta[2]*scale,-.63f,.63f)};
        const float angle = length(angles);
        if (angle > 1e-5f) {
            const auto axis = angles*(std::sin(angle*.5f)/angle);
            const Quaternion bounded{axis.x,axis.y,axis.z,std::cos(angle*.5f)};
            ankle = multiply(bounded.data(), ankleNeutral.data());
        }
    }
    return std::array{multiply(inverse(parent).data(), hipRot.data()), kneeLocal, ankle};
}

// Swing the leading knee through, extend the trailing leg, then lift its heel
// as the lead foot lands. No change to pelvis translation or headset orientation.
inline auto dashStep(const Leg& leg, const float* parent, const float* thigh, const float* foot,
                     int side, int lead, float phase) {
    const auto forward = rotated(parent, {-.245f,-.970f,0});
    const auto up = traversal::cross(rotated(parent, {0,0,1}), forward);
    const auto wave = [](float t) { return std::sin(3.14159265f*std::clamp(t,0.f,1.f)); };
    const float lift = side==lead ? wave(phase/.82f) : wave((phase-.34f)/.66f);
    const float stride = side==lead ? .40f*wave(phase*.84f) : -.33f*wave(phase*1.1f+.10f);
    const float drop = std::sqrt(.96f*.96f-stride*stride)-.25f*lift;
    const auto ankle = leg.hip + (forward*stride-up*drop)*leg.reach();
    return solve(leg, {ankle,up,forward},parent,thigh,foot,side,true);
}

// Tuck in pelvis space. Keep the headset, root motion and tracked hands under port control.
inline float tuckWeight(float vertical, float elapsed) {
    if (!(vertical > 0.f) || !std::isfinite(vertical) || !std::isfinite(elapsed)) return 0.f;
    const auto u = elapsed / (vertical / traversal::BackflipGravity + traversal::BackflipCarry);
    const auto ease = [](float x) {
        x = std::clamp(x, 0.f, 1.f);
        return x*x*(3.f-2.f*x);
    };
    return ease(u/.34f)*ease((1.f-u)/.32f);
}

inline auto tuck(const Leg& leg, const float* parent, const float* thigh, const float* foot, int side) {
    const auto forward = rotated(parent, {-.245f,-.970f,0});
    const auto up = traversal::cross(rotated(parent, {0,0,1}), forward);
    const traversal::FootTarget target{leg.hip+(forward*.63f-up*.395f)*leg.reach(), up, forward};
    return solve(leg, target, parent, thigh, foot, side);
}
}
