#include "climb_bridge.hpp"

#include <chrono>
#include "blade_constraint.hpp"
#include "climb_ik.hpp"
#include "finisher_approach.hpp"
#include "footwork.hpp"
#include "game_layout.hpp"
#include "ledge.hpp"
#include "physx_probe.hpp"
#include "port_layout.hpp"

#include <Windows.h>
#include <intrin.h>
#include <RED4ext/CNamePool.hpp>
#include <RED4ext/Scripting/Natives/Generated/ent/Entity.hpp>

#include <atomic>
#include <cstdio>
#include <mutex>

namespace pco::climb {
namespace {
namespace t = traversal;
using climb_ik::Quaternion;
using climb_ik::Vector;
using Vectors = RED4ext::DynArray<RED4ext::Vector4>;
using MoveHook = uintptr_t (*)(void*, float*, float);
using HandHook = void (*)(int32_t, float*, float*);
using ReadWorld = bool (*)(float*, float*, float*);
constexpr uint64_t CommandLife = 100;
constexpr uint64_t FootLife = 110;
constexpr uint32_t HandRows = 11;
constexpr unsigned MaxFootProbes = 12;

struct BodyFrame {
    Vector origin;
    Quaternion rotation;
    Vector world(Vector point) const { return origin+climb_ik::rotated(rotation.data(), point); }
    Vector modelDirection(Vector direction) const { return climb_ik::rotated(inverse(rotation.data()).data(), direction); }
    Vector model(Vector point) const { return modelDirection(point-origin); }
};
using Pin = climb_ik::WallPin;
struct Foot {
    Vector hip;
    float reach{};
    std::optional<t::FootTarget> target;
    std::optional<t::FootTarget> visible;
    std::optional<std::array<Quaternion, 3>> filtered;
    uint64_t targetTime{};
    uint64_t lastFit{};
    float weight{};
};
struct State {
    void* player{};
    uint64_t frameTime{};
    uint64_t legTime{};
    uint64_t lastWallFeet{};
    uint64_t ledgeRiseTime{};
    t::Climber climber;
    t::LedgeMount mantle;
    t::Motion motion;
    std::optional<Vector> launch;
    std::optional<Vector> launchWall;
    Vector launchStart;
    uint64_t launchTime{};
    float launchBaseZ{};
    float launchHeight{};
    bool launchMoved{};
    bool launchBackflip{}, launchRun{};
    bool tuckReported{};
    std::array<std::optional<Pin>, 2> pins;
    std::array<Foot, 2> feet;
    t::Footwork footwork;
    t::WallStride stride;
    float runBlend{};
    Vector runFacing{};
};
struct Controller {
    void* player{};
    void* backend{};
    Vector velocity;
    Vector position;
    uint64_t time{};
};

std::mutex lock;
State state;
Controller controller;
t::FinisherApproach finisherApproach;
t::FinisherAirAssist finisherAir;
bool finisherAirActive{};
void* approachOwner{};
uint64_t approachTime{};
// Vitesse maximale du contrôleur relevée après chaque déplacement injecté par l'élan (diagnostic).
float approachPeak{};
int dashLead{};

std::optional<Vector> finisherStation;
std::array<t::BladeConstraint, 2> bladeHolds;
void* bladeHoldOwner{};
uintptr_t base, gameBase, controllerVtable;
MoveHook originalMove;
HandHook originalHand;
bool moveAttached, handAttached, nativesRegistered;
std::atomic_bool online;
std::atomic_bool movedCapsule, pinnedWrist, fittedFoot, fittedTuck, runningFeet;
std::atomic_uint8_t movingFeet;
std::atomic<float> completedLaunchHeight{-1};
RED4ext::v1::PluginHandle pluginHandle;
const RED4ext::v1::Sdk* services;

Vector xyz(const RED4ext::Vector4& value) { return {value.X,value.Y,value.Z}; }
RED4ext::Vector4 row(Vector v, float w) { return {v.x,v.y,v.z,w}; }

void* officialPlayer() {
    return *reinterpret_cast<void* const volatile*>(base+RoomscalePlayer);
}

std::optional<BodyFrame> bodyFrame() {
    float position[3]{}, yaw{};
    Quaternion rotation{};
    if (!reinterpret_cast<ReadWorld>(base+ReadBodyWorld)(position, rotation.data(), &yaw)) return {};
    const auto orientation = climb_ik::unitRotation(rotation);
    if (!orientation || !t::finite(climb_ik::vector(position))) return {};
    return BodyFrame{climb_ik::vector(position), *orientation};
}

// Horloge réelle de l'élan du coup de grâce : sous le gel du monde, le pas de temps du jeu est quasi nul.
std::chrono::steady_clock::time_point approachClock{};

uintptr_t move(void* backend, float* displacement, float dt) {
    alignas(16) float desired[4]{};
    float stepSeconds = dt;
    uint64_t launchInMove = 0;
    bool lungeInMove = false;
    if (online.load(std::memory_order_acquire) && backend && displacement && dt > 0 && dt <= .10f) {
        const auto* bytes = static_cast<const uint8_t*>(backend);
        const auto player = officialPlayer();
        if (player && *reinterpret_cast<void* const*>(bytes+8) == player
            && controllerVtable && *reinterpret_cast<const uintptr_t*>(bytes) == controllerVtable && bytes[0x185] != 0) {
            const auto velocity = climb_ik::vector(reinterpret_cast<const float*>(bytes+0x114));
            const auto position = climb_ik::vector(reinterpret_cast<const float*>(bytes+0x108));
            if (t::finite(velocity) && t::finite(position)) {
                std::scoped_lock guard(lock);
                const auto now = GetTickCount64();
                if (controller.backend != backend && controller.backend) {
                    state = {};
                    finisherApproach = {};
                    finisherAirActive = false;
                    approachOwner = nullptr;
                    finisherStation.reset();
                    bladeHolds = {};
                    bladeHoldOwner = nullptr;
                }
                controller = {player, backend, velocity, position, now};
                std::optional<Vector> velocityCommand;
                if (approachOwner == player && now-approachTime <= CommandLife && finisherStation) {
                    const auto delta = *finisherStation-position;
                    velocityCommand = t::limit({delta.x*5.f, delta.y*5.f, 0.f}, .65f);
                    velocityCommand->z = displacement[2]/dt;
                } else if (approachOwner == player && now-approachTime <= CommandLife && finisherAirActive) {
                    velocityCommand = finisherAir.tick(position, dt);
                    if (velocityCommand) velocityCommand->z = displacement[2]/dt;
                } else if (approachOwner == player && now-approachTime <= CommandLife
                           && finisherApproach.phase == t::FinisherApproach::Moving) {
                    const auto clock = std::chrono::steady_clock::now();
                    const float real = approachClock.time_since_epoch().count() != 0
                        ? std::chrono::duration<float>(clock-approachClock).count() : .016f;
                    approachClock = clock;
                    // Essai casque du 2 décembre : un pas de 0,0001 s sur la 1re image produisait des pics à 86 m/s.
                    stepSeconds = std::clamp(real, .004f, .05f);
                    velocityCommand = finisherApproach.tick(position, stepSeconds);
                    lungeInMove = velocityCommand.has_value();
                } else if (state.player == player && now-state.frameTime <= CommandLife) {
                    velocityCommand = state.motion.bodyVelocity;
                    if (state.mantle.active()) velocityCommand = state.mantle.move(position, dt);
                    if (!velocityCommand && state.launch) {
                        const float flight = static_cast<float>(now-state.launchTime)*.001f;
                        velocityCommand = state.launchRun ? t::runReleaseVelocity(*state.launch,flight)
                                        : state.launchBackflip ? t::backflipVelocity(*state.launch, flight)
                                                               : t::launchVelocity(*state.launch, flight);
                        // Si le jeu applique un double saut pendant un élan mural, lui céder immédiatement la main.
                        if (velocityCommand && flight >= .04f && dt > .001f) {
                            const float gameVz = displacement[2] / dt;
                            if (gameVz > std::max(velocityCommand->z, 0.f) + 2.2f && gameVz > 3.5f) {
                                completedLaunchHeight.store(state.launchHeight, std::memory_order_relaxed);
                                state.launch.reset();
                                velocityCommand.reset();
                            }
                        }
                        if (velocityCommand) {
                            if (state.launchWall) {
                                const auto normal = *state.launchWall;
                                const float drift = t::dot(position-state.launchStart, normal);
                                *velocityCommand = *velocityCommand-normal*std::clamp((drift-.012f)*11.f, 0.f, 1.5f);
                            }
                            launchInMove = state.launchTime;
                            if (!state.launchMoved) {
                                state.launchBaseZ = *reinterpret_cast<const float*>(bytes+0x110);
                                state.launchMoved = true;
                            }
                        } else if (state.launch) {
                            completedLaunchHeight.store(state.launchHeight, std::memory_order_relaxed);
                            state.launch.reset();
                        }
                    }
                }
                if (velocityCommand) {
                    desired[0] = velocityCommand->x*stepSeconds;
                    desired[1] = velocityCommand->y*stepSeconds;
                    desired[2] = velocityCommand->z*stepSeconds;
                    displacement = desired;
                    movedCapsule.store(true, std::memory_order_relaxed);
                } else {
                    // Blocage d'avance joystick + poussée murale des lames :
                    // 1. Si une lame bloque un mur vertical, annule toute composante du joystick qui pousse V DANS le mur
                    //    (empêche la lame tendue de traverser le mur en avançant au joystick ; glissement & recul libres).
                    // 2. Ajoute ensuite le repoussement doux `body_push` lorsque la main appuie plus fort dans le mur.
                    pco::physx::Vec3 pushVel{};
                    pco::physx::Vec3 blockNormals[2]{};
                    int blockCount = 0;
                    if (pco::physx::readBodyPushWorld(now, pushVel, blockNormals, &blockCount)) {
                        float dx = displacement[0];
                        float dy = displacement[1];
                        for (int b = 0; b < blockCount; ++b) {
                            const float into = dx * blockNormals[b].x + dy * blockNormals[b].y;
                            if (into < 0.f) {
                                dx -= blockNormals[b].x * into;
                                dy -= blockNormals[b].y * into;
                            }
                        }
                        desired[0] = dx + pushVel.x*dt;
                        desired[1] = dy + pushVel.y*dt;
                        desired[2] = displacement[2];
                        displacement = desired;
                    }
                }
            }
        }
    }
    // Essai casque 0.8.0 : sous le gel, le pas du jeu vaut environ 1e-6 s. Le contrôleur en déduisait une vitesse
    // déplacement/pas d'environ 400 000 m/s ; en l'air, V était projeté hors de la carte ou tué à l'atterrissage.
    // L'élan transmet donc le pas réel sur lequel son déplacement a été calculé.
    const auto result = originalMove(backend, displacement, lungeInMove ? stepSeconds : dt);
    if (lungeInMove) {
        const auto* bytes = static_cast<const uint8_t*>(backend);
        const auto after = climb_ik::vector(reinterpret_cast<const float*>(bytes+0x114));
        const auto at = climb_ik::vector(reinterpret_cast<const float*>(bytes+0x108));
        std::scoped_lock guard(lock);
        if (controller.backend == backend && t::finite(after) && t::finite(at)) {
            controller.position = at;
            controller.velocity = after;
            approachPeak = std::max(approachPeak, t::length(after));
        }
    }
    if (launchInMove) {
        const auto z = *reinterpret_cast<const float*>(static_cast<const uint8_t*>(backend)+0x110);
        std::scoped_lock guard(lock);
        if (state.launch && state.launchTime == launchInMove && std::isfinite(z)) {
            state.launchHeight = std::max(state.launchHeight, z-state.launchBaseZ);
        }
    }
    return result;
}

// Une seule lame peut rester plantée. La pose cible est distincte du suivi
// brut de la manette qui mesure l'extraction. Le bail expire si CET s'arrête.
struct Regrip {
    climb_ik::HandleGrip grip;
    Vector point{};
    Quaternion rotation{};
    void* owner{};
    int side{-1};
    uint64_t until{};
};
Regrip regrip;
// Une passe FK tardive peut encore déplacer le bras après le calcul du port.
// Réutiliser uniquement la cible validée par stopHand pour cette pose.
struct WristTarget {
    void* player{};
    int side{-1};
    uint64_t stamp{};
    Vector point{};
    Quaternion rotation{};
};
thread_local WristTarget pullingWrist;

void handleGrip(RED4ext::IScriptable*, RED4ext::CStackFrame* stack, bool* out, int64_t) {
    int32_t side{},mode{};
    RED4ext::Vector4 p{},q{},wrist{},hand{};
    RED4ext::GetParameter(stack,&side);
    RED4ext::GetParameter(stack,&mode);
    RED4ext::GetParameter(stack,&p);
    RED4ext::GetParameter(stack,&q);
    RED4ext::GetParameter(stack,&wrist);
    RED4ext::GetParameter(stack,&hand);
    stack->code++;
    if (out) *out=false;
    if (side<0 || side>1 || !online.load(std::memory_order_acquire)) return;
    const auto frame=bodyFrame();
    const auto player=officialPlayer();
    const Vector point{p.X,p.Y,p.Z};
    const Quaternion orientation{q.X,q.Y,q.Z,q.W};
    std::scoped_lock guard(lock);
    if (mode==0) {
        regrip.until=0;
        if (out) *out=true;
        return;
    }
    if (mode==1 || mode==3) regrip={};
    if (!player || !frame || !t::finite(point)) return;
    if (mode==1) {
        const Quaternion local{hand.X,hand.Y,hand.Z,hand.W};
        if (!regrip.grip.capture(point,orientation,frame->world({wrist.X,wrist.Y,wrist.Z}),
                                multiply(frame->rotation.data(),local.data()))) return;
        regrip.owner=player;
        regrip.side=side;
    } else if (mode==3) {
        // Prise libre : `p`, `q` donnent le poignet vu de l'arme.
        if (!regrip.grip.set(point,orientation)) return;
        regrip.owner=player;
        regrip.side=side;
    } else if (mode==2 && regrip.owner==player && side==regrip.side) {
        if (!regrip.grip.resolve(point,orientation,regrip.point,regrip.rotation)) return;
        regrip.until=GetTickCount64()+CommandLife;
    } else return;
    if (out) *out=true;
}

// Autorisation éphémère, limitée au katana tenu à deux mains.
std::atomic<uint64_t> supportUntil{};
std::array<std::atomic<uint64_t>,2> supportUsed{};
thread_local climb_ik::PairedWrist pairedWrist;
// Place de la deuxième main vue du poignet porteur, calculée par les scripts pour qu'elle soit sur le manche.
// Un changement de main ne doit jamais utiliser l'ancienne pose en miroir.
struct SupportSeat {
    Vector at{};
    Quaternion turn{0,0,0,1};
    uint64_t until{};
    int lead{-1};
    bool explicitPose{};
};
SupportSeat supportSeat;
void supportPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side{};
    RED4ext::Vector4 p{},q{};
    RED4ext::GetParameter(frame,&side);
    RED4ext::GetParameter(frame,&p);
    RED4ext::GetParameter(frame,&q);
    frame->code++;
    const Vector at{p.X,p.Y,p.Z};
    const auto turn=climb_ik::unitRotation({q.X,q.Y,q.Z,q.W});
    const bool valid=(side==0 || side==1) && turn && t::finite(at) && t::length(at)<1.2f;
    const auto now=GetTickCount64();
    {
        std::scoped_lock guard(lock);
        supportSeat=valid ? SupportSeat{at,*turn,now+CommandLife,side,true} : SupportSeat{};
        supportUntil.store(supportSeat.until);
    }
    if (out) *out=valid && now-supportUsed[side].load()<CommandLife;
}
void supportHand(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    const bool paired = side == 0 || side == 1;
    const auto now=GetTickCount64();
    {
        std::scoped_lock guard(lock);
        supportSeat={};
        if (paired) {
            supportSeat.lead=side;
            supportSeat.until=now+CommandLife;
        }
        supportUntil.store(supportSeat.until);
    }
    if (out) *out = paired && now-supportUsed[side].load()<CommandLife;
}

__declspec(noinline) void stopHand(int32_t side, float* target, float* rotation) {
    const auto caller = reinterpret_cast<uintptr_t>(_ReturnAddress());
    const bool trackRaw = online.load(std::memory_order_acquire) && side >= 0 && side <= 1 && target && rotation
        && caller == base+HandStopCalls[side]+RelativeCallBytes;
    if (trackRaw && pullingWrist.side==side) pullingWrist={};
    const Vector preTarget = trackRaw ? climb_ik::vector(target) : Vector{};
    const std::array<float, 4> preRot = trackRaw
        ? std::array<float, 4>{rotation[0], rotation[1], rotation[2], rotation[3]}
        : std::array<float, 4>{0.f, 0.f, 0.f, 1.f};
    originalHand(side, target, rotation);
    if (!trackRaw) return;
    const auto player = officialPlayer();
    const auto now = GetTickCount64();
    std::optional<Pin> pin;
    std::optional<t::Surface> anchor;
    bool hasBladeHold = false;
    std::optional<std::pair<Vector,Quaternion>> handle;
    {
        std::scoped_lock guard(lock);
        if (state.player == player && now-state.frameTime <= CommandLife) {
            pin = state.pins[side];
            anchor = state.motion.anchors[side];
        }
        if (regrip.until>now && regrip.owner==player && regrip.side==side)
            handle.emplace(regrip.point,regrip.rotation);
        hasBladeHold = !(pin && anchor) && bladeHoldOwner == player && player != nullptr;
    }
    const auto frame = bodyFrame();
    if (!frame) return;
    if (pin && anchor) {
        const auto wrist = frame->model(anchor->point-pin->offset+pin->correction);
        if (t::length(wrist-climb_ik::vector(target)) > .95f) return;
        std::ranges::copy(std::array{wrist.x,wrist.y,wrist.z}, target);
        std::ranges::copy(multiply(inverse(frame->rotation.data()).data(), pin->rotation.data()), rotation);
        pinnedWrist.store(true, std::memory_order_relaxed);
        return;
    }
    if (handle) {
        const auto wrist=frame->model(handle->first);
        if (t::finite(wrist) && t::length(wrist-preTarget)<.58f) {
            std::ranges::copy(std::array{wrist.x,wrist.y,wrist.z},target);
            const auto turn=multiply(inverse(frame->rotation.data()).data(),handle->second.data());
            std::ranges::copy(turn,rotation);
            pullingWrist={player,side,now,wrist,turn};
            return;
        }
    }
    const auto postModel = climb_ik::vector(target);
    const auto postWorld = frame->world(postModel);
    const auto rawWorld = frame->world(preTarget);
    const pco::physx::Vec3 rawModelPx{preTarget.x, preTarget.y, preTarget.z};
    pco::physx::Quat rawRotModelPx{preRot[0], preRot[1], preRot[2], preRot[3]};
    const pco::physx::Vec3 bodyOriginPx{frame->origin.x, frame->origin.y, frame->origin.z};
    const pco::physx::Quat bodyRotPx{frame->rotation[0], frame->rotation[1], frame->rotation[2], frame->rotation[3]};
    const bool validRotPx = pco::physx::qnorm(rawRotModelPx);
    // Autorise jusqu'à 18 mm de suivi naturel PhysHands en mouvement rapide air libre ; seul un vrai blocage
    // PhysHands (> 1,8 cm) suspend la recalibration de l'offset poignet -> lame.
    const bool freeOfPhysHands = t::finite(postModel) && t::length(postModel - preTarget) < .018f;
    if (hasBladeHold) {
        const auto rawWorldRot = validRotPx
            ? std::optional<t::BladeConstraint::Quat>(multiply(frame->rotation.data(), preRot.data()))
            : std::nullopt;
        std::optional<t::BladeConstraint::Pose> constrainedPose;
        {
            std::scoped_lock guard(lock);
            if (bladeHoldOwner == player) {
                // En FleshPin / Penetration (lame plantée), utilise toujours la position contrôleur brute (`rawWorld`)
                // afin que PhysHands (capsule PNJ) ne repousse pas la main hors de la plaie.
                const auto mode = bladeHolds[side].currentMode();
                const Vector holdInput = (mode == t::BladeConstraint::FleshPin
                                          || mode == t::BladeConstraint::FreeDrag
                                          || mode == t::BladeConstraint::Penetration)
                    ? rawWorld : postWorld;
                const float extension = mode == t::BladeConstraint::FreeDrag
                    ? pco::physx::armExtension(side, rawModelPx, now) : 0.f;
                constrainedPose = bladeHolds[side].applyPose(holdInput, rawWorldRot, now, extension);
            }
        }
        if (constrainedPose) {
            const auto wrist = frame->model(constrainedPose->position);
            if (t::finite(wrist) && t::length(wrist - preTarget) <= t::BladeConstraint::MaxPullOff) {
                std::ranges::copy(std::array{wrist.x, wrist.y, wrist.z}, target);
                pco::physx::Quat heldRotModelPx = rawRotModelPx;
                if (constrainedPose->rotation) {
                    const auto rotModel = multiply(inverse(frame->rotation.data()).data(),
                                                   constrainedPose->rotation->data());
                    const auto unitRot = climb_ik::unitRotation(rotModel);
                    if (unitRot) {
                        std::ranges::copy(*unitRot, rotation);
                        heldRotModelPx = {(*unitRot)[0], (*unitRot)[1], (*unitRot)[2], (*unitRot)[3]};
                    }
                }
                if (validRotPx && pco::physx::qnorm(heldRotModelPx)) {
                    // Maintient l'acteur PhysX aligné sur la lame visuellement plantée pour un relais PxD6Joint exact.
                    pco::physx::publishHandTargetModel(side, {wrist.x, wrist.y, wrist.z}, heldRotModelPx,
                                                       bodyOriginPx, bodyRotPx, false, now);
                }
                return;
            }
        }
    }
    if (validRotPx) {
        pco::physx::publishHandTargetModel(side, rawModelPx, rawRotModelPx, bodyOriginPx, bodyRotPx, freeOfPhysHands, now);
    }
    if (validRotPx) {
        pco::physx::Vec3 outModelPx{};
        pco::physx::Quat outRotModelPx{};
        if (pco::physx::applyHandFeedbackModel(side, rawModelPx, rawRotModelPx, bodyOriginPx, bodyRotPx, now,
                                               outModelPx, outRotModelPx)) {
            Vector wrist{outModelPx.x, outModelPx.y, outModelPx.z};
            // Coopération propre avec PhysHands hors empalement : si la paume PhysHands est déjà reculée par un mur,
            // ne jamais la ré-avancer plus profondément dans cet obstacle le long de la normale de recul PhysHands.
            if (!pco::physx::isImpaling(side) && t::finite(postModel)) {
                const Vector phShift = postModel - preTarget;
                const float phLen = t::length(phShift);
                if (phLen > .008f) {
                    const Vector phOut = phShift * (1.f / phLen);
                    const float deeper = t::dot(wrist - postModel, phOut);
                    if (deeper < 0.f) {
                        wrist = wrist - phOut * deeper;
                    }
                }
            }
            if (t::finite(wrist) && t::length(wrist-preTarget) <= .90f) {
                std::ranges::copy(std::array{wrist.x,wrist.y,wrist.z}, target);
                std::ranges::copy(std::array{outRotModelPx.x,outRotModelPx.y,outRotModelPx.z,outRotModelPx.w}, rotation);
            }
        }
    }
}

bool activeFor(void* player, uint64_t now) {
    return player && controller.player == player && officialPlayer() == player && now-controller.time <= CommandLife;
}

void ready(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    frame->code++;
    if (out) *out = online.load(std::memory_order_acquire);
}

void peak(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, float* out, int64_t) {
    frame->code++;
    std::scoped_lock guard(lock);
    if (out) *out = approachPeak;
}

// Décalage réellement calculé lors du passage dans le hook, avant la résolution
// des bras. Une commande acceptée sans échantillon ne constitue pas une mesure.
void dragPeak(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, float* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    if (!out) return;
    *out = -1.f;
    if (side < 0 || side > 1 || !online.load(std::memory_order_acquire)) return;
    std::scoped_lock guard(lock);
    if (bladeHoldOwner && bladeHolds[side].currentMode() == t::BladeConstraint::FreeDrag)
        *out = bladeHolds[side].appliedDragPeak();
}

void bladeHold(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    RED4ext::Handle<RED4ext::ent::Entity> player;
    int32_t side{}, mode{};
    RED4ext::Vector4 point{}, axis{};
    float duration{};
    RED4ext::GetParameter(frame, &player);
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &mode);
    RED4ext::GetParameter(frame, &point);
    RED4ext::GetParameter(frame, &axis);
    RED4ext::GetParameter(frame, &duration);
    frame->code++;
    if (out) *out = false;
    if (!online.load(std::memory_order_acquire) || !player.instance || player.instance != officialPlayer()) return;
    const auto now = GetTickCount64();
    std::scoped_lock guard(lock);
    if (bladeHoldOwner != player.instance) {
        bladeHolds = {};
        bladeHoldOwner = player.instance;
    }
    if (side < 0) {
        bladeHolds[0].clear(now);
        bladeHolds[1].clear(now);
        if (out) *out = true;
        return;
    }
    if (side > 1) return;
    const auto explicitPoint = point.W > .5f ? std::optional<Vector>(xyz(point)) : std::nullopt;
    const bool ok = bladeHolds[side].configure(mode, explicitPoint, xyz(axis), duration, now);
    if (out) *out = ok;
}

void penetrationRail(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    RED4ext::Handle<RED4ext::ent::Entity> player;
    int32_t side{};
    RED4ext::Vector4 anchorInit{}, axisHardness{}, depthParams{};
    RED4ext::GetParameter(frame, &player);
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &anchorInit);
    RED4ext::GetParameter(frame, &axisHardness);
    RED4ext::GetParameter(frame, &depthParams);
    frame->code++;
    if (out) *out = false;
    if (!online.load(std::memory_order_acquire) || !player.instance || player.instance != officialPlayer()) return;
    const auto now = GetTickCount64();
    std::scoped_lock guard(lock);
    if (bladeHoldOwner != player.instance) {
        bladeHolds = {};
        bladeHoldOwner = player.instance;
    }
    if (side < 0) {
        bladeHolds[0].clear(now);
        bladeHolds[1].clear(now);
        if (out) *out = true;
        return;
    }
    if (side > 1) return;
    if (anchorInit.W < -5.f) {
        bladeHolds[side].clear(now);
        if (out) *out = true;
        return;
    }
    const bool relativeShift = depthParams.Z >= .5f;
    const bool ok = bladeHolds[side].configurePenetration(
        xyz(anchorInit), xyz(axisHardness), anchorInit.W, axisHardness.W, depthParams.X, depthParams.Y, now, relativeShift);
    if (out) *out = ok;
}

void penetrationState(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    if (!out) return;
    *out = {0.f, 0.f, 0.f, 0.f};
    if (side < 0 || side > 1 || !online.load(std::memory_order_acquire)) return;
    const auto now = GetTickCount64();
    std::scoped_lock guard(lock);
    if (!bladeHoldOwner) return;
    const auto st = bladeHolds[side].penetrationTelemetry(now);
    *out = {st.depth, st.slipSpeed, st.tension, st.active ? 1.f : static_cast<float>(st.end)};
}

void penetrationTwist(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, float* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    if (!out) return;
    *out = 0.f;
    if (side < 0 || side > 1 || !online.load(std::memory_order_acquire)) return;
    std::scoped_lock guard(lock);
    if (bladeHoldOwner) *out = bladeHolds[side].penetrationTelemetry(GetTickCount64()).twist;
}

// Poussée de la vraie main sur une lame plantée : déplacement monde voulu pour la plaie (w = 1 rail actif).
void penetrationPull(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    if (!out) return;
    *out = {0.f, 0.f, 0.f, 0.f};
    if (side < 0 || side > 1 || !online.load(std::memory_order_acquire)) return;
    std::scoped_lock guard(lock);
    if (!bladeHoldOwner) return;
    const auto st = bladeHolds[side].penetrationTelemetry(GetTickCount64());
    if (st.active && t::finite(st.pull)) *out = {st.pull.x, st.pull.y, st.pull.z, 1.f};
}

void approach(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    RED4ext::Handle<RED4ext::ent::Entity> player;
    int32_t mode{};
    RED4ext::Vector4 goal{};
    RED4ext::GetParameter(frame, &player);
    RED4ext::GetParameter(frame, &mode);
    RED4ext::GetParameter(frame, &goal);
    frame->code++;
    if (!out) return;
    *out = t::FinisherApproach::Idle;
    std::scoped_lock guard(lock);
    if (mode == 0 && player.instance == approachOwner) {
        finisherApproach = {};
        finisherAirActive = false;
        approachOwner = nullptr;
        finisherStation.reset();
        return;
    }
    const auto now = GetTickCount64();
    if (!online.load(std::memory_order_acquire) || !activeFor(player.instance, now)) return;
    if (now-approachTime > CommandLife || approachOwner != player.instance) {
        finisherApproach = {};
        finisherAirActive = false;
        finisherStation.reset();
    }
    if (mode == 4) {
        if (!finisherAir.begin(controller.position, xyz(goal))) return;
        approachOwner = player.instance;
        approachTime = now;
        finisherAirActive = true;
        finisherStation.reset();
        state = {};
        *out = t::FinisherApproach::Moving;
        return;
    } else if (mode == 5) {
        if (approachOwner != player.instance || !finisherAirActive) return;
        approachTime = now;
        *out = t::FinisherApproach::Moving;
        return;
    } else if (mode == 1 || mode == 9) {
        if (mode == 9) {
            if (!finisherApproach.beginGroundDash(controller.position, controller.position+xyz(goal))) return;
            dashLead = goal.W == 1.f ? 0 : 1;
        } else if (!finisherApproach.begin(controller.position, controller.position+xyz(goal))) return;
        approachClock = std::chrono::steady_clock::now();
        approachPeak = 0;
        approachOwner = player.instance;
        finisherStation.reset();
        state = {};
    } else if (mode == 6 || mode == 7) {
        if (finisherApproach.phase != t::FinisherApproach::Moving) finisherApproach = {};
        if (!finisherApproach.beginDash(controller.position, controller.position+xyz(goal), mode == 7)) return;
        approachClock = std::chrono::steady_clock::now();
        approachPeak = 0;
        approachOwner = player.instance;
        finisherStation.reset();
        state = {};
    } else if (mode == 8) {
        if (finisherApproach.phase != t::FinisherApproach::Moving) finisherApproach = {};
        if (!finisherApproach.beginAirDive(controller.position, controller.position+xyz(goal))) return;
        approachClock = std::chrono::steady_clock::now();
        approachPeak = 0;
        approachOwner = player.instance;
        finisherAirActive = false;
        finisherStation.reset();
        state = {};
    } else if (mode == 3) {
        finisherAirActive = false;
        if (!finisherStation) finisherStation = controller.position;
        approachOwner = player.instance;
        approachTime = now;
        *out = t::FinisherApproach::Arrived;
        return;
    } else if (mode == 2 && approachOwner == player.instance) {
        // Suivi dynamique de cible en vol : si `goal.W > 0.5`, recale la destination sur la position courante du PNJ.
        if (goal.W > .5f && finisherApproach.phase == t::FinisherApproach::Moving) {
            finisherApproach.retarget(controller.position+xyz(goal));
        }
    } else return;
    approachTime = now;
    *out = finisherApproach.phase;
}

// Rows: allowed/grounded, hand packets, then a checked ledge landing (W=1 when present).
// Returns actions, anchor pairs, release impulse, two hips, then mantle event/status and body velocity.
void step(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, Vectors* out, int64_t) {
    RED4ext::Handle<RED4ext::ent::Entity> player;
    float dt = 0;
    Vectors rows;
    RED4ext::GetParameter(frame, &player);
    RED4ext::GetParameter(frame, &dt);
    RED4ext::GetParameter(frame, &rows);
    frame->code++;
    if (!out) return;
    out->Clear();
    if (!online.load(std::memory_order_acquire)) return;
    const auto now = GetTickCount64();
    const auto world = rows.Size() == 2+2*HandRows && (rows[HandRows].W > .5f || rows[2*HandRows].W > .5f)
        ? bodyFrame() : std::nullopt;
    std::array<RED4ext::Vector4, 12> result{};
    {
        std::scoped_lock guard(lock);
        if (state.player != player.instance || now-state.frameTime > CommandLife) state = {};
        if (rows.Size() != 2+2*HandRows || rows[0].X <= .5f || !(dt > 0 && dt <= .10f)) {
            state = {};
            return;
        }
        if (!activeFor(player.instance, now)) {
            state = {};
            return;
        }
        state.player = player.instance;
        state.frameTime = now;
        t::Frame input{dt, true, rows[0].Y > .5f, controller.velocity};
        if (rows[0].Z >= 1.5f && std::isfinite(rows[0].Z)) {
            input.slideCruise = std::clamp(rows[0].Z, 2.0f, 12.0f);
        }
        input.backflip = rows[0].W > .5f;
        // The unused W of each wrist velocity carries a logical movement axis.
        // Old CET payloads put zero here. No shifted indices for the ledge or hands.
        input.strafe = rows[5].W;
        input.forward = rows[5+HandRows].W;
        // The unused W of hand 0's hit normal carries a Jump button edge (0 in legacy payloads).
        input.jumpRequested = rows[7].W > .5f;
        input.capsule = controller.position;
        if (input.grounded && state.launchRun) state.launch.reset();
        for (uint32_t s = 0; s < 2; ++s) {
            const uint32_t i = 1+s*HandRows;
            auto& hand = input.hands[s];
            auto& pin = state.pins[s];
            hand.tracked = rows[i].X > .5f;
            hand.deployed = rows[i].Y > .5f;
            hand.grip = rows[i].Z > .5f;
            hand.slideRequested = rows[i].W > .5f;
            hand.base = xyz(rows[i+1]);
            hand.tip = xyz(rows[i+2]);
            hand.freeTip = pin ? pin->freeTip(xyz(rows[i+3])) : hand.tip;
            hand.velocity = xyz(rows[i+4]);
            if (rows[i+5].W > .5f) hand.impact = t::Surface{xyz(rows[i+5]), xyz(rows[i+6])};
            if (rows[i+7].W > .5f) hand.slideSurface = t::Surface{xyz(rows[i+7]), xyz(rows[i+8])};
            const auto& q = rows[i+9];
            const auto rot = climb_ik::unitRotation({q.X,q.Y,q.Z,q.W});
            if (!t::finite(xyz(rows[i+3])) || !rot) hand.tracked = false;
            const auto& rawMotion = rows[i+10];
            if (world && rawMotion.W > .5f && t::finite(xyz(rawMotion))) {
                hand.controllerVelocity = climb_ik::rotated(world->rotation.data(), xyz(rawMotion));
            }
        }
        const auto previous = state.motion;
        state.motion = state.mantle.active() ? t::Motion{} : state.climber.update(input);
        const auto& ledge = rows[1+2*HandRows];
        if (!state.motion.bodyVelocity || state.motion.slideSpeed > 0) state.ledgeRiseTime = 0;
        else if (state.motion.bodyVelocity->z > .18f) state.ledgeRiseTime = now;
        if (ledge.W > .5f && state.ledgeRiseTime && now-state.ledgeRiseTime <= 270) {
            const auto landing = xyz(ledge);
            const auto shift = landing-controller.position;
            for (size_t side = 0; side < state.motion.anchors.size(); ++side) {
                const auto& anchor = state.motion.anchors[side];
                if (anchor && t::wall(*anchor) && t::dot(shift, {anchor->normal.x,anchor->normal.y,0}) < -.30f
                    && state.mantle.begin(controller.position, landing, ledge.W-1.f)) {
                    state.climber = {};
                    state.motion = {};
                    state.launch.reset();
                    state.ledgeRiseTime = 0;
                    break;
                }
            }
        }
        if (state.motion.bodyVelocity && state.launch) {
            if (state.launchMoved) completedLaunchHeight.store(state.launchHeight, std::memory_order_relaxed);
            state.launch.reset();
        }
        if (input.jumpRequested && !state.motion.bodyVelocity && !state.motion.launch
            && state.launch && now >= state.launchTime + 60) {
            if (state.launchMoved) completedLaunchHeight.store(state.launchHeight, std::memory_order_relaxed);
            state.launch.reset();
        }
        if (state.motion.launch) {
            state.launch = state.motion.launch;
            state.launchWall = state.motion.launchWall;
            state.launchBackflip = state.motion.backflip;
            state.launchRun = state.motion.runRelease;
            state.tuckReported = false;
            state.launchStart = controller.position;
            state.launchTime = now;
            state.launchMoved = false;
            state.launchHeight = 0;
        }
        for (uint32_t s = 0; s < 2; ++s) {
            const uint32_t i = 1+s*HandRows;
            const auto& anchor = state.motion.anchors[s];
            auto& pin = state.pins[s];
            if (!anchor) {
                pin.reset();
                result[2+2*s].W = -static_cast<float>(state.motion.losses[s]);
                continue;
            }
            if (!pin) {
                const auto& q = rows[i+9];
                const auto rotation = climb_ik::unitRotation({q.X,q.Y,q.Z,q.W});
                pin.emplace(*rotation, input.hands[s].tip-xyz(rows[i+3]),input.hands[s].tip-input.hands[s].base);
            } else if (previous.anchors[s] && rows[i+2].W > .5f) {
                // Only compensate the solved blade, not the intended change of station during a scrape.
                const auto error = previous.anchors[s]->point-input.hands[s].tip;
                if (t::finite(error) && t::length(error) < .24f) {
                    pin->correction = t::limit(pin->correction + (error-t::onPlane(error,anchor->normal)*state.motion.runWeight)*std::min(1.0f, dt*9.0f), .16f);
                }
            }
            pin->steer(anchor->normal,state.motion.wallSpeed,state.motion.runWeight,dt,
                       anchor->point-xyz(rows[i+3]));
            result[1+2*s] = row(anchor->point, 1);
            result[2+2*s] = row(anchor->normal, state.motion.sliding[s] ? 1.0f : 0.0f);
        }
        result[0] = {static_cast<float>(state.motion.actions[0]), static_cast<float>(state.motion.actions[1]), state.motion.slideSpeed, 1};
        // W = 2 marks a backflip, W = 3 marks an intentional wall jump via the Jump button.
        if (state.motion.launch) {
            result[5] = row(*state.motion.launch, state.motion.backflip ? 2.0f : (state.motion.wallJump ? 3.0f : 1.0f));
        }
        if (now-state.legTime <= FootLife) {
            for (uint32_t s = 0; s < 2; ++s) result[6+s] = row(state.feet[s].hip, state.feet[s].reach);
        }
        result[8] = {static_cast<float>(state.mantle.takeEvent()), state.mantle.active() ? 1.f : 0.f, 0, 1};
        if (state.motion.bodyVelocity) result[9] = row(*state.motion.bodyVelocity, 1);
        result[10] = row(controller.position, 1);
        result[8].Z = state.motion.wallSpeed;
        result[11] = row(state.motion.scrape, state.motion.runningCatch ? 2.f : state.motion.runWeight);
    }
    out->Reserve(static_cast<uint32_t>(result.size()));
    for (const auto& value : result) out->PushBack(value);
    if (movedCapsule.exchange(false, std::memory_order_relaxed)) {
        static bool reported;
        if (!reported) services->logger->Info(pluginHandle, "Mantis climb movement submitted to the player capsule");
        reported = true;
    }
    if (pinnedWrist.exchange(false, std::memory_order_relaxed)) {
        static bool reported;
        if (!reported) services->logger->Info(pluginHandle, "Mantis climb wrist target applied before arm IK");
        reported = true;
    }
    if (fittedTuck.exchange(false, std::memory_order_relaxed)) {
        services->logger->Info(pluginHandle, "Mantis backflip tuck applied to both legs");
    }
    if (fittedFoot.exchange(false, std::memory_order_relaxed)) {
        static bool reported;
        if (!reported) services->logger->Info(pluginHandle, "Mantis climb foot rotations applied before shadow and pose cache");
        reported = true;
    }
    if (runningFeet.exchange(false,std::memory_order_relaxed)) {
        static bool reported;
        if (!reported) services->logger->Info(pluginHandle,"Mantis wallrun leg cycle applied to the player rig");
        reported=true;
    }
    const auto moved = movingFeet.exchange(0, std::memory_order_relaxed);
    if (moved) {
        static uint8_t reported;
        if ((moved & 1) && !(reported & 1)) services->logger->Info(pluginHandle, "Mantis climb left foot stepping to its next hold");
        if ((moved & 2) && !(reported & 2)) services->logger->Info(pluginHandle, "Mantis climb right foot stepping to its next hold");
        reported |= moved;
    }
    if (const auto height = completedLaunchHeight.exchange(-1, std::memory_order_relaxed); height >= 0) {
        char line[96]{};
        std::snprintf(line, sizeof(line), "Mantis climb launch moved the capsule %.2f m vertically", height);
        services->logger->Info(pluginHandle, line);
    }
}

void footProbes(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    Vectors rows;
    RED4ext::GetParameter(frame, &rows);
    frame->code++;
    if (out) *out = false;
    if (rows.Size() < 3 || !online.load(std::memory_order_acquire)) return;
    const auto count = [](float n) { return n >= 0 && n <= MaxFootProbes ? static_cast<unsigned>(n) : 0u; };
    const std::array counts{count(rows[0].X), count(rows[0].Y)};
    if (rows.Size() != 3+2*(counts[0]+counts[1])) return;
    const auto now = GetTickCount64();
    std::scoped_lock guard(lock);
    if (!state.motion.bodyVelocity || now-state.legTime > FootLife || now-state.frameTime > CommandLife) return;
    uint32_t offset = 3;
    for (uint32_t side = 0; side < 2; ++side) {
        auto& foot = state.feet[side];
        const auto& own = state.motion.anchors[side];
        const auto& other = state.motion.anchors[1-side];
        const auto* anchor = own && t::wall(*own) ? &*own : other && t::wall(*other) ? &*other : nullptr;
        std::array<t::Surface, MaxFootProbes> probes{};
        for (uint32_t j = 0; j < counts[side]; ++j) {
            probes[j] = {xyz(rows[offset]), xyz(rows[offset+1])};
            offset += 2;
        }
        if (!anchor) continue;
        const auto lead = t::footLead(*state.motion.bodyVelocity, anchor->normal);
        const auto target = t::findFootTarget(foot.hip+lead, xyz(rows[1+side]), anchor->normal, foot.reach-.02f,
                                             {probes.data(), counts[side]}, foot.target);
        if (target) {
            foot.target = target;
            foot.targetTime = now;
            if (out) *out = true;
        }
    }
}

template<class Function>
bool addNative(RED4ext::CRTTISystem* rtti, const char* name, Function handler, const char* type,
               std::initializer_list<std::pair<RED4ext::CName, const char*>> params = {}) {
    const auto fullName = RED4ext::CNamePool::Add(name);
    if (rtti->GetFunction(fullName)) return true;
    auto* fn = RED4ext::CGlobalFunction::Create(name, name, handler);
    if (!fn || !fn->SetReturnType(type)) return false;
    for (const auto& [arg, nameTag] : params) if (!fn->AddParam(arg, nameTag)) return false;
    fn->flags = {.isNative=true, .isStatic=true};
    rtti->RegisterFunction(fn);
    return rtti->GetFunction(fullName) == fn;
}
}

bool registerNatives() {
    if (nativesRegistered) return true;
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti || !online.load(std::memory_order_acquire)) return false;
    const auto entity = RED4ext::CNamePool::Add("handle:entEntity");
    const auto array = RED4ext::CNamePool::Add("array:Vector4");
    if (!rtti->GetType(entity) || !rtti->GetType(array)) return false;
    nativesRegistered = addNative(rtti, "PCOMantisClimbStep", &step, "array:Vector4", {{entity,"player"}, {"Float","dt"}, {array,"samples"}})
        && addNative(rtti, "PCOMantisClimbFeet", &footProbes, "Bool", {{array,"probes"}})
        && addNative(rtti, "PCOMantisClimbReady", &ready, "Bool");
    if (!addNative(rtti, "PCOMantisApproach", &approach, "Int32", {{entity,"player"}, {"Int32","mode"}, {"Vector4","goal"}})) {
        services->logger->Warn(pluginHandle, "Mantis finisher approach unavailable");
    }
    addNative(rtti, "PCOMantisApproachPeak", &peak, "Float");
    addNative(rtti, "PCOMantisGripPose", &handleGrip, "Bool",
              {{"Int32","side"},{"Int32","mode"},{"Vector4","p"},{"Vector4","q"},{"Vector4","wrist"},{"Vector4","hand"}});
    addNative(rtti, "PCOMantisSupport", &supportHand, "Bool", {{"Int32","side"}});
    addNative(rtti, "PCOMantisSupportPose", &supportPose, "Bool", {{"Int32","side"},{"Vector4","p"},{"Vector4","q"}});
    addNative(rtti, "PCOMantisDragPeak", &dragPeak, "Float", {{"Int32","side"}});
    addNative(rtti, "PCOMantisBladeHold", &bladeHold, "Bool",
              {{entity,"player"}, {"Int32","side"}, {"Int32","mode"}, {"Vector4","point"}, {"Vector4","axis"}, {"Float","duration"}});
    addNative(rtti, "PCOMantisPenetrationRail", &penetrationRail, "Bool",
              {{entity,"player"}, {"Int32","side"}, {"Vector4","anchorInit"}, {"Vector4","axisHardness"}, {"Vector4","depthParams"}});
    addNative(rtti, "PCOMantisPenetrationState", &penetrationState, "Vector4", {{"Int32","side"}});
    addNative(rtti, "PCOMantisPenetrationTwist", &penetrationTwist, "Float", {{"Int32","side"}});
    addNative(rtti, "PCOMantisPenetrationPull", &penetrationPull, "Vector4", {{"Int32","side"}});
    return nativesRegistered;
}

bool connect(std::span<const uint8_t> image, RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk) {
    if (!traversalMatches(image)) return false;
    base = reinterpret_cast<uintptr_t>(image.data());
    gameBase = reinterpret_cast<uintptr_t>(GetModuleHandleW(nullptr));
    pluginHandle = plugin;
    services = sdk;
    // Build inconnu : le contrôleur de V n'est jamais reconnu, la grimpe et l'élan restent inactifs.
    const auto* game = gameAt(GetModuleHandleW(nullptr));
    controllerVtable = game ? gameBase+game->characterControllerVtable : 0;
    if (!game) services->logger->Warn(plugin, "Mantis climb inactive: unknown Cyberpunk2077.exe build");
    auto* movement = reinterpret_cast<void*>(base+RoomscaleMove);
    auto* hands = reinterpret_cast<void*>(base+ApplyHandStop);
    moveAttached = services->hooking->Attach(plugin, movement, reinterpret_cast<void*>(&move), reinterpret_cast<void**>(&originalMove));
    if (!moveAttached) return false;
    handAttached = services->hooking->Attach(plugin, hands, reinterpret_cast<void*>(&stopHand), reinterpret_cast<void**>(&originalHand));
    if (!handAttached) {
        if (services->hooking->Detach(plugin, movement)) moveAttached = false;
        return false;
    }
    online.store(true, std::memory_order_release);
    return true;
}

bool disconnect() {
    online.store(false, std::memory_order_release);
    const bool hand = !handAttached || services->hooking->Detach(pluginHandle, reinterpret_cast<void*>(base+ApplyHandStop));
    const bool movement = !moveAttached || services->hooking->Detach(pluginHandle, reinterpret_cast<void*>(base+RoomscaleMove));
    return hand && movement;
}

bool support(Bone* pose, int32_t count) {
    const auto now=GetTickCount64();
    SupportSeat seat;
    if (now<supportUntil.load()) {
        std::scoped_lock guard(lock);
        seat=supportSeat;
    }
    const int lead=now<seat.until ? seat.lead : -1;
    const auto request=pullingWrist;
    pullingWrist={};
    if (!online.load(std::memory_order_acquire)) return false;
    const bool pulling=request.side>=0 && now-request.stamp<CommandLife && request.player==officialPlayer();
    if (lead<0 || pulling) pairedWrist.armed=-1;
    if (lead<0 && !pulling) return false;
    if (!pose || count<=24 || count>static_cast<int>(MaxRigBones)) return false;
    const auto* parents=reinterpret_cast<const int16_t*>(base+RigParents);
    const auto* pos=reinterpret_cast<const float(*)[3]>(base+FkPositions);
    const auto* rot=reinterpret_cast<const float(*)[4]>(base+FkRotations);
    const auto read=[&](int i) {return Quaternion{rot[i][0],rot[i][1],rot[i][2],rot[i][3]};};
    const int side=pulling ? request.side : 1-lead;
    const int wrist=23+side;
    const auto old=climb_ik::vector(pos[wrist]);
    auto target=old;
    auto q=read(wrist);
    if (pulling) {
        if (!(t::length(request.point-old)<.40f)) return false;
        target=request.point;
        q=request.rotation;
    } else {
        const int hand=23+lead;
        const bool placed=seat.explicitPose
            ? pairedWrist.sit(lead,now,seat.at,seat.turn,climb_ik::vector(pos[hand]),read(hand),target,q)
            : pairedWrist.follow(lead,now,climb_ik::vector(pos[hand]),read(hand),target,q);
        if (!placed) return false;
    }
    if (!climb_ik::seatArm(pose,count,parents,side,target,q,
            [&](int i){return climb_ik::vector(pos[i]);}, [&](int i){return rot[i];})) return false;
    if (!pulling) supportUsed[lead].store(now);
    return true;
}

bool feet(Bone* pose, int32_t count) {
    constexpr int firstHeel = 29, firstToe = 43;
    if (!pose || count <= firstToe+1 || count > static_cast<int32_t>(MaxRigBones) || !online.load(std::memory_order_acquire)) return false;
    const auto now = GetTickCount64();
    // The current player's stock pose supplies the connected hip, thigh, shin, ankle, heel and toe joints.
    const auto* parents = reinterpret_cast<const int16_t*>(base+RigParents);
    const auto* position = reinterpret_cast<const float(*)[3]>(base+FkPositions);
    const auto* rotation = reinterpret_cast<const float(*)[4]>(base+FkRotations);
    auto* owned = reinterpret_cast<bool*>(base+LegOwned);
    std::scoped_lock guard(lock);
    const float tuck = state.launch && state.launchBackflip && now >= state.launchTime
        ? climb_ik::tuckWeight(state.launch->z, static_cast<float>(now-state.launchTime)*.001f) : 0.f;
    const float phase = approachOwner && now-approachTime <= CommandLife
        && approachOwner == officialPlayer() ? finisherApproach.dashProgress() : 0.f;
    const float ramp = std::clamp(std::min(phase/.22f, (1.f-phase)/.35f), 0.f, 1.f);
    const float dash = ramp*ramp*(3.f-2.f*ramp);
    if (dash <= 0 && (!state.player || state.player != officialPlayer() || now-state.frameTime > CommandLife
        || (!state.motion.bodyVelocity && tuck <= 0 && state.feet[0].weight <= 0 && state.feet[1].weight <= 0))) return false;
    const auto frame = bodyFrame();
    if (!frame) return false;
    bool changed = false;
    const float dt = static_cast<float>(std::min(now-state.legTime, uint64_t{40}))*.001f;
    state.legTime = now;
    struct LegRig {
        std::array<int, 3> joints;
        climb_ik::Leg leg;
    };
    std::array<std::optional<LegRig>, 2> rigs;
    std::array<t::FootPlacement, 2> placements{};
    for (int side = 0; side < 2; ++side) {
        const int thigh = *reinterpret_cast<const int32_t*>(base+LegIndices[side][0]);
        const int shin = *reinterpret_cast<const int32_t*>(base+LegIndices[side][1]);
        const int foot = *reinterpret_cast<const int32_t*>(base+LegIndices[side][2]);
        const int heel = firstHeel+side, toe = firstToe+side;
        const auto inRig = [count](int joint) { return joint >= 0 && joint < count; };
        if (!inRig(thigh) || !inRig(shin) || !inRig(foot) || !inRig(toe) || !inRig(parents[thigh])
            || parents[shin] != thigh || parents[foot] != shin
            || parents[heel] != foot || parents[toe] != heel) continue;
        const climb_ik::Leg leg{climb_ik::vector(position[thigh]), climb_ik::vector(position[shin]), climb_ik::vector(position[foot]),
                                climb_ik::vector(position[heel]), climb_ik::vector(position[toe])};
        auto& contact = state.feet[side];
        contact.hip = frame->world(leg.hip);
        contact.reach = leg.reach();
        placements[side] = {contact.hip, contact.reach, now-contact.targetTime <= FootLife ? contact.target : std::nullopt};
        rigs[side] = LegRig{{thigh, shin, foot}, leg};
    }
    if (tuck > 0.f || dash > 0.f) {
        std::array<std::array<climb_ik::Quaternion, 3>, 2> both;
        for (int side = 0; side < 2; ++side) {
            if (!rigs[side]) return false;
            const auto& rig = *rigs[side];
            const auto thigh = rig.joints[0];
            const auto solved = dash > 0.f
                ? climb_ik::dashStep(rig.leg, rotation[parents[thigh]], rotation[thigh], rotation[rig.joints[2]], side, dashLead, phase)
                : climb_ik::tuck(rig.leg, rotation[parents[thigh]], rotation[thigh],
                                               rotation[rig.joints[2]], side);
            if (!solved) return false;
            both[side] = *solved;
        }
        for (int side = 0; side < 2; ++side) {
            auto& contact = state.feet[side];
            // Blend from the last wall pose instead of snapping to the standing pose on take-off.
            const float wallWeight = contact.weight = std::max(0.f, contact.weight-dt*6.5f);
            for (size_t j = 0; j < both[side].size(); ++j) {
                const int index = rigs[side]->joints[j];
                auto from = localPose(pose[index]);
                auto aim = from;
                if (contact.filtered && wallWeight > 0.f) {
                    std::ranges::copy((*contact.filtered)[j], aim.rotation);
                    from = blend(from, aim, wallWeight);
                }
                std::ranges::copy(both[side][j], aim.rotation);
                writePose(pose[index], blend(from, aim, dash > 0.f ? dash : tuck));
                owned[index] = true;
            }
        }
        if (tuck >= .9f && !state.tuckReported) {
            fittedTuck.store(true, std::memory_order_relaxed);
            state.tuckReported = true;
        }
        state.footwork = {};
        state.stride = {};
        state.runBlend = 0.f;
        return true;
    }
    std::array<std::optional<t::FootTarget>, 2> targets;
    const t::Surface* wallAnchor = nullptr;
    for (const auto& anchor : state.motion.anchors) {
        if (anchor && t::wall(*anchor)) {
            wallAnchor = &*anchor;
            break;
        }
    }
    const bool stepping = wallAnchor && state.motion.slideSpeed <= 0;
    const auto movement = stepping ? t::onPlane(state.motion.bodyVelocity.value_or(t::Vector{}), wallAnchor->normal) : t::Vector{};
    const bool running=wallAnchor && state.motion.runWeight>.05f && std::abs(state.motion.wallSpeed)>.4f;
    const auto runFacing=running ? t::cross(t::Up,t::wallHeading(wallAnchor->normal))
        *std::copysign(1.f,state.motion.wallSpeed) : Vector{};
    if (running && t::dot(runFacing,state.runFacing)<.8f) state.runBlend=0;
    state.runFacing=runFacing;
    const float goal=running ? state.motion.runWeight : 0.f;
    state.runBlend += std::clamp(goal-state.runBlend,-dt/.14f,dt/.15f);
    if (running) {
        state.footwork={};
        state.lastWallFeet=now;
        auto facing=Vector{0,1,0};
        for (const auto& rig : rigs) if (rig) {
            facing=climb_ik::rotated(rotation[parents[rig->joints[0]]],{-.245f,-.970f,0});
            break;
        }
        targets=state.stride.run(placements,*wallAnchor,state.motion.wallSpeed,controller.position,
                                 climb_ik::rotated(frame->rotation.data(),facing));
    } else if (stepping) {
        state.lastWallFeet = now;
        targets = state.footwork.walk(dt, placements, wallAnchor->normal, movement);
    } else if (state.motion.slideSpeed > 0 || now-state.lastWallFeet > 145) {
        state.footwork = {};
        if (wallAnchor) targets = {placements[0].candidate, placements[1].candidate};
    }
    if (!running) state.stride={};
    const auto movingFoot = stepping ? state.footwork.movingFoot() : std::nullopt;
    for (int side = 0; side < 2; ++side) {
        if (!rigs[side]) continue;
        const auto& [joints, leg] = *rigs[side];
        const auto& [thigh, shin, foot] = joints;
        auto& contact = state.feet[side];
        auto target = targets[side];
        if (stepping && (target || placements[side].candidate || movement.z > .18f)) {
            if (target) target = t::wallFootPose(contact.hip, contact.reach, *wallAnchor, *target);
            if (!target && placements[side].candidate)
                target = t::wallFootPose(contact.hip, contact.reach, *wallAnchor, *placements[side].candidate);
            // Keep the knee flexed during the transfer while the next surface probe catches up.
            if (!target && movement.z > .18f) target = t::looseWallFoot(contact.hip, contact.reach, *wallAnchor);
        }
        const bool supported = target && t::length(target->ankle-contact.hip) < contact.reach+.065f;
        if (supported) contact.visible = target;
        if (contact.visible) {
            auto visible = *contact.visible;
            // The last foothold remains the target during small reach fluctuations at the end of a step.
            const auto reach = visible.ankle-contact.hip;
            visible.ankle = contact.hip+t::limit(reach, contact.reach-.010f);
            const t::FootTarget local{frame->model(visible.ankle), frame->modelDirection(visible.soleNormal), frame->modelDirection(visible.toe)};
            const auto rotations = climb_ik::solve(leg, local, rotation[parents[thigh]], rotation[thigh], rotation[foot], side,running);
            if (rotations) {
                // The target is already animated in world space; a delayed local rotation drags a planted foot.
                const bool steady=running ? state.runBlend>=.998f : stepping && state.runBlend<=.002f;
                if (steady || !contact.filtered) contact.filtered = rotations;
                else for (size_t i = 0; i < joints.size(); ++i) {
                    auto& joint = (*contact.filtered)[i];
                    const float response=running ? .055f*(1.f-state.runBlend)+.003f : .062f;
                    joint = climb_ik::smoothRotation(joint, (*rotations)[i], dt, response);
                }
                contact.lastFit = now;
            }
        }
        const float maximum = state.motion.slideSpeed > 0 ? .72f+.28f*state.runBlend : 1.f;
        const bool braced = supported && contact.filtered && now-contact.lastFit < 110;
        contact.weight += std::clamp((braced ? maximum : 0.f)-contact.weight,-dt*6.5f,dt*7.5f);
        if (contact.weight == 0 || !contact.filtered) {
            if (!supported) {
                contact.filtered.reset();
                contact.visible.reset();
            }
            continue;
        }
        for (size_t i = 0; i < joints.size(); ++i) {
            auto& bone = pose[joints[i]];
            auto aim = localPose(bone);
            std::ranges::copy((*contact.filtered)[i], aim.rotation);
            writePose(bone, blend(localPose(bone), aim, contact.weight));
            owned[joints[i]] = true;
        }
        changed = true;
        if (movingFoot == static_cast<size_t>(side) || (running && !state.stride.supported(side))) {
            movingFeet.fetch_or(static_cast<uint8_t>(1u << side), std::memory_order_relaxed);
        }
    }
    if (changed && running && state.stride.active() && state.runBlend>.9f) runningFeet.store(true,std::memory_order_relaxed);
    if (changed) fittedFoot.store(true, std::memory_order_relaxed);
    return changed;
}

bool readBodyFrame(float (&origin)[3], float (&rotation)[4]) {
    if (!online.load(std::memory_order_acquire) || !base) return false;
    const auto frame = bodyFrame();
    if (!frame) return false;
    origin[0] = frame->origin.x;
    origin[1] = frame->origin.y;
    origin[2] = frame->origin.z;
    std::ranges::copy(frame->rotation, rotation);
    return true;
}
}
