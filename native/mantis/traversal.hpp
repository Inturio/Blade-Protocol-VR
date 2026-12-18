#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <span>

namespace pco::traversal {

struct Vector {
    float x{}, y{}, z{};
};

inline constexpr Vector Up{0, 0, 1};
inline constexpr float SlideCruise = 5.5f;
inline constexpr float DefaultSlideCruise = 5.5f;
inline Vector operator+(Vector a, Vector b) { return {a.x+b.x, a.y+b.y, a.z+b.z}; }
inline Vector operator-(Vector a, Vector b) { return {a.x-b.x, a.y-b.y, a.z-b.z}; }
inline Vector operator*(Vector a, float scale) { return {a.x*scale, a.y*scale, a.z*scale}; }
inline float dot(Vector a, Vector b) { return a.x*b.x+a.y*b.y+a.z*b.z; }
inline Vector cross(Vector a, Vector b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
inline bool finite(Vector v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }
inline float length(Vector v) { return std::sqrt(dot(v, v)); }
inline Vector onPlane(Vector v, Vector normal) { return v - normal*dot(v, normal); }
inline Vector limit(Vector v, float maximum) {
    const float speed = length(v);
    return speed > maximum ? v*(maximum/speed) : v;
}

// A passive release hands horizontal control back quickly. A deliberate jump uses the usual arc.
inline std::optional<Vector> runReleaseVelocity(Vector initial, float elapsed) {
    if (!finite(initial) || !(elapsed >= 0.f && elapsed < .20f)) return {};
    return initial*std::clamp((.20f-elapsed)/.14f,0.f,1.f)-Up*(9.81f*elapsed);
}

inline std::optional<Vector> launchVelocity(Vector initial, float elapsed) {
    // Continue the launch through the collision controller across upward, lateral or wall-push arcs.
    const float horiz = std::hypot(initial.x, initial.y);
    const float vertDuration = initial.z > 1.f ? initial.z/9.81f : 0.f;
    const float horizDuration = horiz > 1.f ? std::clamp(.44f + horiz*.042f, .44f, .76f) : .34f;
    const float duration = std::max(vertDuration, horizDuration);
    if (!(elapsed >= 0 && elapsed < duration)) return {};
    const float gravity = initial.z > 1.f ? 9.81f : 4.2f;
    const float fade = std::clamp((duration-elapsed)/.09f, 0.0f, 1.0f);
    return Vector{initial.x*fade, initial.y*fade, (initial.z-elapsed*gravity)*fade};
}

struct Surface {
    Vector point;
    Vector normal;
};

inline Vector wallHeading(Vector normal) {
    const auto magnitude = std::hypot(normal.x, normal.y);
    return magnitude > .1f ? Vector{normal.x/magnitude, normal.y/magnitude, 0} : Vector{};
}

// Salto arrière : les deux lames quittent une façade (accroche ou glisse) sur une poussée franche hors du mur.
// La vue n'est jamais tournée : seul l'arc du corps (haut et vers l'arrière) est imposé à la capsule.
inline constexpr float BackflipGravity = 9.81f;
inline constexpr float BackflipCarry = .30f; // poursuite après l'apex, pendant la moitié descendante de la rotation

inline std::optional<Vector> backflipLaunch(Vector push, Vector wallNormal) {
    const auto away = wallHeading(wallNormal);
    if (!finite(push) || length(away) < .5f) return {};
    const float speed = length(push);
    const float outward = dot(push, away);
    if (speed < 1.02f || outward < .45f*speed || push.z < -.50f*speed) return {};
    const Vector lateral = onPlane(Vector{push.x, push.y, 0.f}, away);
    const float back = std::clamp(outward*2.2f, 3.4f, 5.0f);
    const float up = std::clamp(5.3f + std::max(0.f, push.z)*.9f, 5.3f, 6.6f);
    return away*back + limit(lateral*1.1f, 1.6f) + Up*up;
}

inline std::optional<Vector> backflipVelocity(Vector initial, float elapsed) {
    const float rise = std::max(0.f, initial.z)/BackflipGravity;
    const float duration = rise + BackflipCarry;
    if (!finite(initial) || !(elapsed >= 0 && elapsed < duration)) return {};
    const float fade = std::clamp((duration-elapsed)/.10f, 0.f, 1.f);
    return Vector{initial.x*fade, initial.y*fade, (initial.z-elapsed*BackflipGravity)*fade};
}

// Saut volontaire depuis un mur ou un wall run (bouton Saut) : projection diagonale vers
// l'extérieur et le haut en conservant l'élan tangentiel de la course murale.
inline Vector wallJumpLaunch(Vector wallNormal, Vector runDir, float runSpeed) {
    const auto away = wallHeading(wallNormal);
    Vector impulse = away * 4.4f + Up * 5.8f;
    if (std::abs(runSpeed) > .5f && finite(runDir)) {
        impulse = impulse + runDir * std::clamp(runSpeed * 1.05f, -7.2f, 7.2f);
    }
    return limit(impulse, 10.5f);
}

inline bool valid(Surface surface) {
    if (!finite(surface.point) || !finite(surface.normal)) return false;
    const float squared = dot(surface.normal, surface.normal);
    return squared >= .96f && squared <= 1.04f;
}

inline bool wall(Surface surface) { return std::abs(surface.normal.z) <= .36f; }
inline bool overhead(Surface surface) { return surface.normal.z < -.36f; }

struct Hand {
    bool tracked = false;
    bool deployed = false;
    bool grip = false;
    Vector base, tip;
    Vector freeTip; // where the controller would place the tip without the wall constraint
    Vector velocity; // controller velocity in world axes, excluding the player's locomotion
    std::optional<Surface> impact;
    std::optional<Surface> slideSurface;
    bool slideRequested = false;
    std::optional<Vector> controllerVelocity;
};

struct Frame {
    float dt{};
    bool allowed = false;
    bool grounded = false;
    Vector bodyVelocity;
    std::array<Hand, 2> hands;
    float slideCruise = DefaultSlideCruise;
    bool backflip = false; // option du menu : salto arrière en quittant une façade avec les deux lames
    float strafe{}, forward{}; // axes de déplacement après les réglages du port
    std::optional<Vector> capsule;
    bool jumpRequested = false; // pression du bouton Saut : saut mural ou préemption double saut
};

enum class Action { None, Plant, StartSlide, PullOut, LostContact };
enum class Loss { None, Tracking, Ground, Surface, Reach };

struct Motion {
    std::array<Action, 2> actions{};
    std::array<std::optional<Surface>, 2> anchors;
    std::optional<Vector> bodyVelocity; // target of the player capsule while supported
    std::optional<Vector> launch; // one-shot velocity when the final hand lets go
    std::optional<Vector> launchWall; // contact normal for upward launches only
    float slideSpeed{}; // drives the scrape effects while sliding
    std::array<bool, 2> sliding{};
    std::array<Loss, 2> losses{};
    bool backflip{}; // launch follows the backflip profile
    float wallSpeed{}, runWeight{}; // signed along Up x wall normal, independent of descent
    Vector scrape{}; // projected motion for the next pair of surface probes
    bool runningCatch{}, runRelease{}, wallJump{};
};

// History in metres relative to the player, independent of the pinned wrist and capsule corrections.
class GripMomentum {
public:
    void record(Vector velocity, float dt) {
        samples[next] = {limit(velocity, 5.5f), dt};
        next = (next+1)%samples.size();
        used = std::min(used+1, samples.size());
    }

    // Recent deliberate push, as the body velocity opposite to the controller stroke.
    std::optional<Vector> drive() const {
        constexpr float Window = .235f;
        float age = 0;
        Vector displacement{};
        for (size_t i = 0; i < used && age < Window; ++i) {
            const auto& sample = previous(i);
            const float dt = std::min(sample.dt, Window-age);
            const float weight = 1.0f-.55f*age/Window;
            displacement = displacement-sample.velocity*(weight*dt);
            age += dt;
        }
        const float travel = length(displacement);
        if (travel < .060f) return {};
        const auto direction = displacement*(1.f/travel);
        age = 0;
        float time = 0, recent = Window, distance = 0;
        unsigned aligned = 0;
        Vector effort{};
        for (size_t i = 0; i < used && age < Window; ++i) {
            const auto& sample = previous(i);
            const float dt = std::min(sample.dt, Window-age);
            const float forward = -dot(sample.velocity, direction);
            if (forward >= .68f && forward >= .72f*length(sample.velocity)) {
                recent = std::min(recent, age);
                distance += forward*dt;
                effort = effort-sample.velocity*dt;
                time += dt;
                ++aligned;
            }
            age += dt;
        }
        if (aligned < 2 || time < .044f || distance < .072f || recent > .165f) return {};
        const Vector push = effort*(1.f/time);
        if (length(push) < 1.02f) return {};
        return push;
    }

    std::optional<Vector> release(Surface surface) const {
        const auto pushed = drive();
        if (!pushed) return {};
        const Vector push = *pushed;
        const float speed = length(push);

        const auto normal = surface.normal;
        const auto tangent = onPlane(push, normal);
        const float outward = dot(push, normal);
        if (wall(surface)) {
            const auto wallN = wallHeading(normal);
            // Montée pure le long de la façade : conserve l'élan vertical collé au mur.
            if (push.z >= .70f*speed && outward < .32f*speed) {
                return limit(onPlane(push, wallN)*2.8f, 7.5f);
            }
            // Élan 3D unifié (répulsion murale, saut latéral ou diagonal vers une autre façade / un toit) :
            // aucune zone morte entre poussée perpendiculaire, latérale et verticale.
            const float tanLen = length(tangent);
            if (outward >= .24f*speed || tanLen >= .52f*speed) {
                const Vector horizTan{tangent.x, tangent.y, 0.f};
                const float outSpeed = std::clamp(std::max(0.f, outward)*2.45f, 0.f, 6.2f);
                const Vector latVel = limit(horizTan*2.35f, 6.6f);
                float upSpeed = 0.f;
                if (push.z < -.25f*speed) {
                    upSpeed = std::clamp(push.z*1.35f, -4.5f, 0.f);
                } else {
                    const float liftBoost = outward >= .30f*speed ? 2.15f : (length(horizTan) >= .45f*speed ? 1.35f : 0.f);
                    upSpeed = std::clamp(std::max(0.f, push.z)*2.55f + liftBoost, 0.f, 7.3f);
                }
                const Vector combined = wallN*outSpeed + latVel + Up*upSpeed;
                if (length(combined) >= 1.5f) return limit(combined, 8.6f);
            }
            return {};
        }
        if (length(tangent) >= .68f*speed && overhead(surface)) {
            return limit(tangent*2.1f, 5.5f);
        }
        return {};
    }

private:
    struct Sample { Vector velocity; float dt{}; };
    std::array<Sample, 40> samples{};
    size_t next{}, used{};

    const Sample& previous(size_t offset) const { return samples[(next+samples.size()-1-offset)%samples.size()]; }
};

// One shared speed for both blades, including a handover to the free arm.
// Never integrate the player's position here. The capsule still resolves each displacement.
class WallRun {
public:
    static constexpr float CatchWindow = .150f;
    static constexpr float MaxSpeed = 8.f;
    static constexpr float RunTime = 2.10f, RestTime = .55f;
    float speed{}, weight{};
    Vector direction{};

    void plant(const Frame& frame, Vector normal) {
        *this = {};
        direction = cross(Up,wallHeading(normal));
        if (frame.grounded) return;
        const float lateral = dot(frame.bodyVelocity,direction);
        if (std::abs(lateral) >= 1.35f) {
            incoming = std::clamp(lateral,-MaxSpeed,MaxSpeed);
            window = CatchWindow;
        }
    }

    void update(const Frame& frame, Motion& out, Vector normal, bool newPlant, bool onFace) {
        const float dt = frame.dt;
        if (newPlant) plant(frame,normal);
        else window = std::max(0.f,window-dt);
        if (frame.grounded) { *this = {}; return; }
        if (out.slideSpeed<=0.f) {
            // A static grip is immediate. Remember only the incoming speed for a slightly late trigger.
            rest += dt;
            if (rest>=RestTime) elapsed=0.f;
            speed = weight = coast = stalled = 0.f;
            steering = blocked = wasSliding = false;
            lastPosition.reset();
            return;
        }
        const Vector tangent = cross(Up,wallHeading(normal));
        rest=0.f;
        if (dot(tangent,direction)<.8f) {
            // A corner can invalidate momentum, never grant another ascent.
            speed=weight=window=coast=stalled=0.f;
            lastPosition.reset();
        }
        const bool exhausted=elapsed>=RunTime;
        direction = tangent;
        const float raw = std::isfinite(frame.strafe) ? std::clamp(frame.strafe,-1.f,1.f) : 0.f;
        steering = std::abs(raw) > (steering ? .16f : .28f);
        const bool forward = std::isfinite(frame.forward) && frame.forward>.36f;
        const bool caught = !exhausted && window>0 && onFace && incoming!=0;
        const bool fromGrip = !wasSliding && !newPlant;
        wasSliding = true;
        // Enter directly at the height of a fixed grip when the stick is already deflected.
        if (!exhausted && fromGrip && steering && onFace) weight=1.f;
        if (caught) {
            // No frame of vertical braking between the incoming jump and the first slide sample.
            // A late trigger restores the cached tangent over a short ramp from the locked pose.
            speed = newPlant ? incoming : std::clamp(incoming,-dt*36.f,dt*36.f);
            weight = 1.f;
            coast = .32f;
            out.runningCatch = true;
        }
        window = 0;
        if (!steering && !forward) blocked = false;
        if (frame.capsule && finite(*frame.capsule)) {
            if (lastPosition && std::abs(speed)>1.5f && onFace) {
                const float along = dot(*frame.capsule-*lastPosition,direction)*std::copysign(1.f,speed);
                stalled = along < std::abs(speed)*dt*.12f ? stalled+dt : 0.f;
                if (stalled>.125f) blocked = true;
            } else stalled=0.f;
            lastPosition=frame.capsule;
        }
        const float cruise = std::clamp(std::isfinite(frame.slideCruise) ? frame.slideCruise : SlideCruise,3.f,MaxSpeed);
        float target=0.f;
        if (steering) {
            target = std::copysign(cruise*std::clamp((std::abs(raw)-.12f)/.88f,.30f,1.f),raw);
            coast=0;
        } else if (forward && std::abs(speed)>.75f) {
            // The forward stick can sustain a running catch, but cannot start a side run at rest.
            target = std::copysign(cruise,speed);
            coast=0;
        } else if (coast>0) {
            target = incoming;
            coast = std::max(0.f,coast-dt);
        }
        if (exhausted || blocked || !onFace) {
            target=0.f;
            coast=0;
        }
        if (!caught) {
            const float rate = target==0.f ? 21.f : (coast>0 ? 32.f : 17.f);
            speed += std::clamp(target-speed,-rate*dt,rate*dt);
            if (std::abs(speed)<.001f) speed=0;
            const float desired = target!=0.f ? 1.f : 0.f;
            weight += std::clamp(desired-weight,-dt/.30f,dt/.29f);
            if (weight<.0001f) weight=0;
        }
        out.runWeight=weight*weight*(3.f-2.f*weight);
        out.wallSpeed=speed;
        const auto down = onPlane(Up,normal)*-1.f;
        const auto vertical = down*(out.slideSpeed/length(down));
        // Time belongs to this wall contact, shared across hands and direction
        // changes. Ease onto a parabola, then blend back into the regular slide.
        const float u=std::min(1.f,elapsed/.17f);
        const float lift=(1.34f-1.48f*elapsed)*u*u*(3.f-2.f*u);
        out.scrape = vertical*(1.f-out.runWeight)+direction*speed-down*(lift*out.runWeight/length(down));
        if (weight>0.f || speed!=0.f) elapsed=std::min(RunTime,elapsed+dt);
        if (weight>0.f || speed!=0.f) {
            // Preserve only wall clearance correction during a run. Reapplying the lateral error
            // would brake the capsule every time the surface query trails a frame.
            const auto prior = *out.bodyVelocity;
            const auto residual = prior-vertical;
            const auto clearance = normal*dot(residual,normal);
            *out.bodyVelocity = out.scrape + residual*(1.f-out.runWeight)+clearance*out.runWeight;
            out.slideSpeed = std::max(.01f,length(out.scrape));
        }
    }

private:
    float incoming{}, window{}, coast{}, stalled{}, elapsed{}, rest{};
    bool steering{}, blocked{}, wasSliding{};
    std::optional<Vector> lastPosition;
};

class Climber {
public:
    static constexpr float GripWindow = .56f;
    Motion update(const Frame& frame) {
        if (!frame.allowed || !finite(frame.bodyVelocity) || !(frame.dt > 0 && frame.dt <= .10f)) {
            *this = {};
            return {};
        }

        Motion output;
        const bool hadWall = (hands[0].anchor && wall(*hands[0].anchor))
                          || (hands[1].anchor && wall(*hands[1].anchor));
        const Surface* runFace = nullptr;
        bool onFace=true;
        recentReleaseLife = std::max(0.f, recentReleaseLife-frame.dt);
        recentFlipLife = std::max(0.f, recentFlipLife-frame.dt);
        std::optional<Vector> releasedMomentum;
        std::optional<Vector> releasedWall;
        unsigned releasedGrips = 0;
        unsigned supportCount = 0;
        Vector flipPush{}, flipWall{};
        unsigned flipHands = 0, wallHolds = 0;
        Vector pull{};
        const float cruise = std::clamp(std::isfinite(frame.slideCruise) ? frame.slideCruise : DefaultSlideCruise, 2.0f, 12.0f);
        const float maxSlideSpeed = std::max(cruise * 1.35f, 8.5f);
        const bool anyAnchoredWallSlide = !frame.grounded && (
            (hands[0].anchor && wall(*hands[0].anchor) && frame.hands[0].grip && frame.hands[0].slideRequested)
            || (hands[1].anchor && wall(*hands[1].anchor) && frame.hands[1].grip && frame.hands[1].slideRequested));
        for (size_t side = 0; side < hands.size(); ++side) {
            const auto& input = frame.hands[side];
            auto& hand = hands[side];
            if (!input.tracked || !finite(input.freeTip) || !finite(input.velocity) || (hand.anchor && !input.deployed)) {
                if (hand.anchor) {
                    output.actions[side] = Action::LostContact;
                    output.losses[side] = Loss::Tracking;
                }
                hand = {};
                continue;
            }
            if (!input.grip) {
                if (hand.anchor) {
                    output.actions[side] = Action::PullOut;
                    ++releasedGrips;
                    // The flip history also covers slides: both blades may leave a scraping wall.
                    if (frame.backflip && wall(*hand.anchor)) {
                        hand.flip.record(releaseVelocity(input), frame.dt);
                        if (const auto push = hand.flip.drive()) {
                            flipPush = flipPush + *push;
                            flipWall = hand.anchor->normal;
                            ++flipHands;
                        }
                    }
                    if ((!hand.sliding && !input.slideRequested) || std::abs(run.speed)>.75f) {
                        hand.momentum.record(releaseVelocity(input), frame.dt);
                        const auto impulse = hand.momentum.release(*hand.anchor);
                        if (keepFaster(releasedMomentum, impulse)) {
                            const auto normal = wallHeading(hand.anchor->normal);
                            releasedWall = wall(*hand.anchor) && impulse->z > 1.f && std::abs(dot(*impulse, normal)) < .05f
                                ? std::optional(normal) : std::nullopt;
                        }
                    }
                }
                hand = {.released = true};
                continue;
            }
            if (hand.jumpLockout > 0.f) {
                hand.jumpLockout = std::max(0.f, hand.jumpLockout - frame.dt);
                if (hand.jumpLockout == 0.f) hand.lost = false;
            }
            if (hand.released) {
                hand.lost = false;
                hand.jumpLockout = 0.f;
                hand.armTime = input.slideRequested ? .73f : GripWindow;
                hand.released = false;
            }
            if (input.slideRequested && !hand.slideButton && hand.jumpLockout == 0.f) hand.lost=false;
            if (input.slideRequested && input.deployed && !hand.anchor && !hand.lost) hand.armTime = .73f;
            hand.slideButton = input.slideRequested;
            hand.armTime = std::max(0.0f, hand.armTime-frame.dt);
            if (hand.armTime > 0) {
                if (length(input.velocity) > .30f) {
                    hand.approach = input.velocity;
                    hand.approachTime = .10f;
                } else {
                    hand.approachTime -= frame.dt;
                }
            }
            const bool plant = !hand.anchor && input.deployed && hand.armTime > 0
                && canPlant(input, frame.bodyVelocity, !frame.grounded, hand.approachTime > 0 ? hand.approach : Vector{});
            if (plant) {
                hand.anchor = input.impact;
                hand.armTime = 0;
                hand.flip = {};
                recentReleaseLife = 0;
                recentFlipLife = 0;
                output.actions[side] = Action::Plant;
            }
            // Autorise la glisse avec 1 lame OU 2 lames plantées : dès qu'au moins une main plantée demande la glisse,
            // les deux lames plantées glissent de concert le long de la façade.
            hand.slideRearmCooldown = std::max(0.0f, hand.slideRearmCooldown - frame.dt);
            const bool wantSlide = input.slideRequested || anyAnchoredWallSlide;
            if (hand.anchor && wall(*hand.anchor) && !hand.sliding && wantSlide && !frame.grounded
                && hand.slideRearmCooldown <= 0.0f) {
                hand.sliding = true;
                hand.slideSpeed = std::clamp(-frame.bodyVelocity.z, cruise, maxSlideSpeed);
                hand.surfaceGap = 0;
                hand.momentum = {};
                recentReleaseLife = 0;
                output.actions[side] = Action::StartSlide;
            } else if (hand.sliding && (!wantSlide || frame.grounded)) {
                hand.sliding = false;
                hand.surfaceGap = 0;
                if (frame.grounded) hand.slideRearmCooldown = .30f;
            } else if (hand.sliding) {
                const bool nextSurface = input.slideSurface && valid(*input.slideSurface)
                    && wall(*input.slideSurface)
                    && dot(hand.anchor->normal, input.slideSurface->normal) >= .63f
                    && std::abs(dot(input.slideSurface->point-hand.anchor->point, hand.anchor->normal)) <= .12f
                    && length(input.slideSurface->point-hand.anchor->point) <= std::max(hand.slideSpeed,std::abs(run.speed))*frame.dt+.24f;
                hand.surfaceGap = nextSurface ? 0.0f : hand.surfaceGap+frame.dt;
                const float gapLimit = std::abs(run.speed)>.5f ? std::min(.16f,.32f/std::abs(run.speed)) : .16f;
                if (frame.grounded || hand.surfaceGap >= gapLimit) {
                    hand.lost=true;
                    hand.anchor.reset();
                    hand.sliding = false;
                    output.actions[side] = Action::LostContact;
                    output.losses[side] = frame.grounded ? Loss::Ground : Loss::Surface;
                } else if (nextSurface) {
                    hand.anchor = input.slideSurface;
                }
            }
            if (!hand.anchor) continue;
            const Vector error = hand.anchor->point-input.freeTip;
            const float stretch = hand.sliding ? std::hypot(error.x, error.y) : length(error);
            // During a fast upward pull the raw tip can move down before the
            // capsule catches up. Grant a short grace only on this vertical axis.
            const bool pulling = !hand.sliding && !input.slideRequested && wall(*hand.anchor)
                && error.z > .60f && std::hypot(error.x,error.y)<.48f && stretch<=1.12f;
            hand.pullLag = pulling && stretch>.88f ? hand.pullLag+frame.dt : 0.f;
            if ((stretch > .88f && (!pulling || hand.pullLag > .14f))
                || (hand.sliding && std::abs(error.z) > 1.35f)) {
                hand.anchor.reset();
                hand.sliding = false;
                output.actions[side] = Action::LostContact;
                hand.lost=true;
                output.losses[side] = Loss::Reach;
                continue;
            }
            output.anchors[side] = hand.anchor;
            if ((!hand.sliding && !input.slideRequested) || std::abs(run.speed)>.75f)
                hand.momentum.record(releaseVelocity(input), frame.dt);
            if (wall(*hand.anchor)) {
                ++wallHolds;
                if (runFace && dot(runFace->normal,hand.anchor->normal)<.86f) onFace=false;
                if (!runFace || hand.sliding) runFace=&*hand.anchor;
                if (hand.surfaceGap>0) onFace=false;
                if (frame.backflip) hand.flip.record(releaseVelocity(input), frame.dt);
            }
            const Vector normal = hand.anchor->normal;
            Vector correction = onPlane(error, normal)*9.0f
                + normal*std::clamp(dot(error, normal)*6.0f, -.7f, .7f);
            if (hand.sliding) {
                // Accélère ou freine doucement vers la vitesse de croisière calibrée dans les menus.
                if (hand.slideSpeed > cruise) hand.slideSpeed = std::max(cruise, hand.slideSpeed-4.5f*frame.dt);
                else hand.slideSpeed = std::min(cruise, hand.slideSpeed+9.5f*frame.dt);
                correction.z = 0;
                const Vector down = onPlane(Up, normal)*-1.0f;
                const float speed = std::clamp(hand.slideSpeed-error.z*1.6f, std::max(1.8f, cruise*.65f), maxSlideSpeed)
                    * (hand.surfaceGap > 0 ? .72f : 1.0f);
                correction = limit(correction, .85f) + down*(speed/length(down));
                output.slideSpeed = std::max(output.slideSpeed, speed);
                output.sliding[side] = true;
            } else {
                correction = limit(correction, pulling ? 3.35f : 2.8f);
            }
            pull = pull + correction;
            ++supportCount;
        }
        // Both blades must have held the same kind of support (a wall, static or sliding) just before the jump.
        dualWallLife = wallHolds == 2 ? DualWallWindow : std::max(0.f, dualWallLife-frame.dt);
        if (supportCount) {
            output.bodyVelocity = pull*(1.0f/static_cast<float>(supportCount));
            if (runFace && wallHolds==supportCount) run.update(frame,output,runFace->normal,!hadWall,onFace);
            else run={};
            if (frame.jumpRequested && !frame.grounded && wallHolds > 0 && runFace) {
                const auto jumpImpulse = wallJumpLaunch(runFace->normal, run.direction, run.speed);
                for (size_t side = 0; side < hands.size(); ++side) {
                    auto& hand = hands[side];
                    if (hand.anchor) {
                        hand.anchor.reset();
                        hand.sliding = false;
                        hand.lost = true;
                        hand.jumpLockout = .26f;
                        hand.momentum = {};
                        hand.flip = {};
                        output.actions[side] = Action::PullOut;
                        output.anchors[side].reset();
                        output.sliding[side] = false;
                    }
                }
                output.bodyVelocity.reset();
                output.slideSpeed = 0.f;
                output.wallSpeed = 0.f;
                output.runWeight = 0.f;
                output.runningCatch = false;
                output.scrape = {};
                output.launch = jumpImpulse;
                output.launchWall.reset();
                output.wallJump = true;
                output.runRelease = false;
                output.backflip = false;
                run = {};
                recentReleaseLife = 0.f;
                recentFlipLife = 0.f;
                return output;
            }
            if (releasedMomentum) {
                recentRelease = *releasedMomentum;
                recentReleaseWall = releasedWall;
                recentReleaseLife = .095f;
            }
            if (flipHands) {
                recentFlip = flipPush*(1.f/static_cast<float>(flipHands));
                recentFlipWall = flipWall;
                recentFlipLife = DualWallWindow;
            }
        } else if (releasedGrips) {
            if (recentReleaseLife > 0 && keepFaster(releasedMomentum, recentRelease)) releasedWall = recentReleaseWall;
            if (frame.backflip && !frame.grounded && dualWallLife > 0) {
                if (recentFlipLife > 0) {
                    flipPush = flipPush + recentFlip;
                    if (!flipHands) flipWall = recentFlipWall;
                    ++flipHands;
                }
                const auto flip = flipHands
                    ? backflipLaunch(flipPush*(1.f/static_cast<float>(flipHands)), flipWall) : std::nullopt;
                if (flip) {
                    releasedMomentum = flip;
                    releasedWall.reset();
                    output.backflip = true;
                }
            }
            if (!output.backflip && !frame.grounded && std::abs(run.speed)>.75f) {
                output.runRelease=!releasedMomentum;
                auto impulse = releasedMomentum.value_or(Vector{});
                const float lateral = dot(impulse,run.direction);
                if (std::abs(lateral)<std::abs(run.speed)) impulse=impulse+run.direction*(run.speed-lateral);
                releasedMomentum=limit(impulse,10.f);
                releasedWall.reset();
            }
            output.launch = releasedMomentum;
            output.launchWall = releasedWall;
            recentReleaseLife = 0;
            recentFlipLife = 0;
        } else {
            recentReleaseLife = 0;
            recentFlipLife = 0;
        }
        if (!supportCount) run={};
        return output;
    }

private:
    WallRun run;
    struct Hold {
        std::optional<Surface> anchor;
        bool released = false;
        bool sliding = false;
        bool slideButton = false, lost = false;
        Vector approach;
        GripMomentum momentum;
        GripMomentum flip; // recorded while held on a wall, including slides
        float armTime{}, approachTime{}, slideSpeed{}, surfaceGap{}, slideRearmCooldown{}, pullLag{}, jumpLockout{};
    };
    static constexpr float DualWallWindow = .30f;
    std::array<Hold, 2> hands{};
    Vector recentRelease;
    std::optional<Vector> recentReleaseWall;
    float recentReleaseLife{};
    Vector recentFlip, recentFlipWall;
    float recentFlipLife{}, dualWallLife{};

    static bool keepFaster(std::optional<Vector>& current, std::optional<Vector> candidate) {
        if (!candidate || (current && dot(*candidate, *candidate) <= dot(*current, *current))) return false;
        current = candidate;
        return true;
    }

    static Vector releaseVelocity(const Hand& input) {
        const auto& measured = input.controllerVelocity;
        if (!measured || !finite(*measured) || length(*measured) > 8.f) return input.velocity;
        if (dot(*measured, input.velocity) > 0) return *measured*.72f+input.velocity*.28f;
        return *measured;
    }

    static bool canPlant(const Hand& hand, Vector bodyVelocity, bool airborne, Vector recent) {
        if (!hand.impact || !valid(*hand.impact) || !(wall(*hand.impact) || overhead(*hand.impact))
            || !finite(hand.tip) || !finite(hand.base)) return false;
        const Vector axis = hand.tip-hand.base;
        const Vector normal = hand.impact->normal;
        const Vector body{bodyVelocity.x, bodyVelocity.y, overhead(*hand.impact) ? std::max(0.0f, bodyVelocity.z) : 0.0f};
        const Vector approach = hand.velocity+body;
        const Vector previous = recent+body;
        const float reach = length(axis);
        const auto inward = [normal](Vector v) { return dot(v, normal) < -.28f && dot(v, normal) <= -.41f*length(v); };
        const bool thrust = inward(approach) || (dot(approach, normal) <= .04f && inward(previous));
        const bool fallingCatch = wall(*hand.impact) && airborne && hand.slideRequested && bodyVelocity.z < -.9f
            && dot(approach, normal) < .10f;
        // A fast approach parallel to a wall must not dilute a genuine inward hand stroke.
        const auto tangent = cross(Up,wallHeading(normal));
        const float along = dot(body,tangent);
        const bool runningCatch = airborne && wall(*hand.impact) && std::abs(along)>=1.35f
            && (inward(approach-tangent*along) || (hand.slideRequested && dot(approach,normal)<=.04f));
        return reach >= .16f && reach <= .75f && length(hand.impact->point-hand.tip) <= .21f
            && dot(axis, normal) <= -.43f*reach && (thrust || fallingCatch || runningCatch);
    }

};

struct FootTarget {
    Vector ankle, soleNormal, toe;
};

inline std::optional<FootTarget> findFootTarget(Vector hip, Vector preferred, Vector wallNormal,
                                               float reach, std::span<const Surface> probes,
                                               const std::optional<FootTarget>& prior = {}) {
    if (!finite(hip) || !finite(preferred) || !valid({{}, wallNormal}) || std::abs(wallNormal.z) > .36f
        || !(reach > .25f && reach <= 1.5f)) return {};
    std::optional<FootTarget> best;
    float bestCost = 1.0e6f;
    for (const auto& surface : probes) {
        if (!valid(surface) || surface.normal.z < -.10f) continue;
        const float alignment = dot(surface.normal, wallNormal);
        // A convex corner can offer an adjacent face if the hip is in front of it.
        const float clearance = alignment < .20f && surface.normal.z < .55f ? .08f : .025f;
        if (alignment < -.15f || dot(hip-surface.point, surface.normal) < clearance) continue;
        const bool ledge = surface.normal.z > .55f;
        // Brace with the forefoot on a wall and use the whole sole on a horizontal lip.
        const Vector ankle = surface.point+surface.normal*(ledge ? .064f : .105f)+Up*(ledge ? 0.0f : .035f);
        const float distance = length(hip-ankle);
        if (distance > reach || distance < reach*.72f || ankle.z > hip.z-.17f) continue;
        const Vector lean = ledge ? surface.normal : surface.normal*.72f+Up*.69f;
        const Vector soleNormal = lean*(1.0f/length(lean));
        const Vector toe = onPlane(wallNormal*-1.0f, soleNormal);
        if (length(toe) < .1f) continue;
        const float cost = length(preferred-ankle) + (1.0f-std::max(alignment, surface.normal.z))*.03f
            + (prior ? std::min(.18f, length(prior->ankle-ankle))*.45f : 0);
        if (cost < bestCost) {
            bestCost = cost;
            best = FootTarget{ankle, soleNormal, toe*(1.0f/length(toe))};
        }
    }
    return best;
}

struct LegPose {
    Vector knee, ankle, soleNormal, toe;
};

inline std::optional<LegPose> fitLeg(Vector hip, Vector kneeHint, const FootTarget& target,
                                    float thighLength, float shinLength, bool running = false) {
    if (!finite(hip) || !finite(kneeHint) || !finite(target.ankle) || !finite(target.toe)
        || !valid({{}, target.soleNormal}) || !std::isfinite(thighLength) || !std::isfinite(shinLength)
        || thighLength < .15f || shinLength < .15f) return {};
    const Vector reach = target.ankle-hip;
    const float distance = length(reach);
    if (distance < (thighLength+shinLength)*(running ? .55f : .70f) || distance > thighLength+shinLength-.005f) return {};
    const Vector direction = reach*(1.0f/distance);
    Vector pole = onPlane(kneeHint-hip, direction);
    if (length(pole) < .015f) pole = onPlane(target.soleNormal, direction);
    if (length(pole) < .015f) return {};
    const float mid = (thighLength*thighLength - shinLength*shinLength + distance*distance)/(2.0f*distance);
    const float bend = std::sqrt(std::max(0.0f, thighLength*thighLength-mid*mid));
    const Vector knee = hip + direction*mid + pole*(bend/length(pole));
    return LegPose{knee, target.ankle, target.soleNormal, target.toe};
}

} // namespace pco::traversal
