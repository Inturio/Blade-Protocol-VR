#include "physx_probe.hpp"
#include "climb_bridge.hpp"

#include <Windows.h>
#include <bcrypt.h>
#include <RED4ext/RED4ext.hpp>
#include <RED4ext/CNamePool.hpp>
#include <RED4ext/Scripting/Natives/Vector4.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <type_traits>
#include <vector>

namespace pco::physx {
namespace {

using RED4ext::v1::PluginHandle;
using RED4ext::v1::Sdk;
using SimulateFn = void (*)(void* scene, float dt, void* completionTask, void* scratch, uint32_t scratchSize, bool control);
using FetchFn = bool (*)(void* scene, bool block, uint32_t* errorState);
using PxD6JointCreateFn = void* (*)(void* physics, void* actor0, const PxTransform* frame0, void* actor1, const PxTransform* frame1);

constexpr uint32_t MaxListedActors = 40000;
constexpr uint32_t MaxNpcCapsules = 32;
constexpr uint32_t CensusActorSlice = 300;
constexpr uint32_t CensusEnrichSlice = 150;
constexpr uint32_t CensusAggregateSlice = 36;
constexpr float CensusRadiusM = 15.f;
constexpr float NearPlayerRadiusM = .5f;
constexpr float EnrichMoveThresholdM = 12.f;
constexpr uint64_t EnrichIntervalMs = 8000;
constexpr uint32_t MaxEnrichPasses = 30;
constexpr uint64_t PhysHandsLeadMs = 5200; // Repli maximal si PhysHands est désactivé ; sinon démarre dès détection des acteurs PhysHands.
constexpr uint64_t PhysHandsMinLeadMs = 1500;
constexpr float BladeContactOffsetM = .010f; // 10 mm : contact affleurant précis sans coussin fantôme (anti-tunneling assuré par swept CCD + 24 itérations solveur).
constexpr uint64_t RecalibrateCalmMs = 350; // Pause post-contact avant toute recalibration d'avant-bras (évite de capturer un bras tordu).

template<typename T>
class Seqlock {
    static_assert(std::is_trivially_copyable_v<T>);
public:
    void write(const T& value) {
        const uint32_t s = seq.load(std::memory_order_relaxed);
        seq.store(s + 1, std::memory_order_release);
        data = value;
        seq.store(s + 2, std::memory_order_release);
    }

    bool read(T& out) const {
        for (int attempt = 0; attempt < 8; ++attempt) {
            const uint32_t s1 = seq.load(std::memory_order_acquire);
            if (s1 & 1u) continue;
            const T copy = data;
            std::atomic_thread_fence(std::memory_order_acquire);
            if (seq.load(std::memory_order_relaxed) == s1) {
                out = copy;
                return true;
            }
        }
        return false;
    }

private:
    std::atomic<uint32_t> seq{0};
    T data{};
};

struct LuaSyncData {
    bool active[2]{false, false};
    bool playerValid = false;
    bool timeScaleOk = false;
    int32_t hybridSide = -1;
    int32_t katanaSide = -1;
    Vec3 playerPos{};
    uint64_t stampMs = 0;
};

struct HandTargetData {
    Vec3 blade3World{};
    Quat blade3RotWorld{};
    Vec3 wristWorld{};
    float deployScale = 1.f;
    uint64_t stampMs = 0;
    Articulation motion{};
};

struct RawHandModelData {
    Vec3 wristModel{};
    Quat handRotModel{};
    uint64_t stampMs = 0;
    bool freeOfPhysHands = false;
    bool valid = false;
};

struct ForearmRigData {
    ForearmBladeRig rig{};
    uint64_t stampMs = 0;
};

struct SolvedPoseData {
    bool active = false;
    bool touching = false;
    bool impaling = false;
    Vec3 blade3World{};
    Quat blade3RotWorld{};
    uint64_t stampMs = 0;
    bool hybrid = false;
    bool katana = false;
    Articulation motion{};
};

struct NpcCapsulesData {
    uint32_t count = 0;
    uint64_t stampMs = 0;
    NpcCapsuleSpec caps[MaxNpcCapsules]{};
};

struct ImpaleRequestData {
    uint32_t seq = 0;
    int32_t side = 0;
    Vec3 worldPoint{};
    Vec3 worldDir{};
    int32_t maxSlots = 1;
    uint32_t proxy = 0;
    uint32_t body = 0;
    uint64_t stampMs = 0;
    bool unimpale = false;
    bool valid = false;
};

struct ImpulseRequestData {
    uint32_t seq = 0;
    Vec3 worldPoint{};
    Vec3 impulse{};
    float radius = .45f;
    uint64_t stampMs = 0;
    bool valid = false;
};

struct CorpsePinRequest {
    uint32_t seq = 0;
    Vec3 point{};
    Vec3 axis{};
    Vec3 bone{};
    bool release = false;
    bool fresh = false;        // il vient de tomber : son corps mou se crée à l'instant
    float lift = 0.f;          // m : hauteur de la zone plantée au-dessus du centre du corps ; 0 : un membre
    CorpseRail rail{};         // course le long de la lame, vers la garde et vers le mur
    bool valid = false;
};

// Où se trouve maintenant l'os de la plaie, et où il était avant la mort. Renvoyé à chaque image pendant la recherche.
struct CorpseRecallRequest {
    uint32_t seq = 0;
    Vec3 from{};
    Vec3 to{};
    Quat turn{};
    uint64_t stampMs = 0;
};

// Ce que Lua lit de la lame clouée : en recherche, tenue, rien trouvé, arrachée, corps retiré de la physique.
enum class CorpsePinCode : uint32_t { Idle = 0, Seeking = 1, Held = 2, Missing = 3, Torn = 4, Lost = 5 };

struct CorpsePinReport {
    uint32_t seq = 0;
    CorpsePinCode code = CorpsePinCode::Idle;
    uint32_t proxy = 0;
    float gap = 0.f;
    float slid = 0.f;
};

struct BodyPushData {
    Vec3 vel{};
    Vec3 blockNormal[2]{};
    uint8_t blockCount = 0;
    uint64_t stampMs = 0;
    bool valid = false;
};

// État partagé inter-threads (atomiques + seqlocks uniquement).
PluginHandle ownerPlugin = nullptr;
const Sdk* services = nullptr;
HMODULE physxModule = nullptr;
uintptr_t physxBase = 0;
void* physxRoot = nullptr;
PxD6JointCreateFn d6FactoryFn = nullptr;
SimulateFn originalSimulate = nullptr;
FetchFn originalFetch = nullptr;
std::atomic<bool> hooked{false};
std::atomic<bool> attempted{false};
std::atomic<bool> hasLiveActors{false};
std::atomic<bool> faultLogged{false};
std::atomic<bool> feedbackActive[2]{false, false};
std::atomic<uint64_t> lastFeedbackEndMs[2]{0, 0};
std::atomic<int32_t> impaleCountAtomic[2]{0, 0};
std::atomic<uint32_t> impaleSeqGen{0};
std::atomic<uint32_t> impulseSeqGen{0};
std::atomic<uint32_t> corpsePinSeqGen{0};
Seqlock<CorpsePinRequest> corpsePinChannel;
Seqlock<CorpseRecallRequest> corpseRecallChannel;
Seqlock<CorpsePinReport> corpsePinReportChannel;
ProbeState probeState;
Seqlock<LuaSyncData> syncChannel;
Seqlock<HandTargetData> handTargetChannel[2];
Seqlock<HandTargetData> hybridTargetChannel[2];
Seqlock<HandTargetData> katanaTargetChannel[2];
Seqlock<RawHandModelData> rawHandModelChannel[2];
Seqlock<ForearmRigData> forearmRigChannel[2];
struct TimedArticulation { Articulation value{}; uint64_t stamp{}; };
Seqlock<TimedArticulation> motionChannel[2];
Seqlock<SolvedPoseData> solvedPoseChannel[2];
Seqlock<NpcCapsulesData> npcCapsulesChannel;
Seqlock<ImpaleRequestData> impaleReqChannel[2];
Seqlock<ImpulseRequestData> impulseReqChannel;
Seqlock<BodyPushData> bodyPushChannel;

// Filtre de lissage VRIK & dernier repère monté (les jobs d'animation tournent sur plusieurs threads -> protégés par mutex).
std::mutex vrikMutex[2];
BladeVrikFilter vrikFilter[2];
ForearmBladeRig vrikRigCache[2]{};
Quat vrikRawMountCache[2]{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f, 1.f}};
bool vrikEvalValid[2]{false, false};
double vrikLastQpcSec[2]{-1.0, -1.0};

double nowSecondsQpc() {
    static const double invFreq = []() {
        LARGE_INTEGER f{};
        QueryPerformanceFrequency(&f);
        return f.QuadPart > 0 ? 1.0 / static_cast<double>(f.QuadPart) : 0.0;
    }();
    if (invFreq <= 0.0) return static_cast<double>(GetTickCount64()) * 0.001;
    LARGE_INTEGER c{};
    QueryPerformanceCounter(&c);
    return static_cast<double>(c.QuadPart) * invFreq;
}

// État exclusivement accédé par le job thread PhysX (`onSimulate` / `onFetchResults`).
struct PhysXEngineState {
    void* activeScene = nullptr;
    void* material = nullptr;
    void* bladeActor[2]{nullptr, nullptr};
    void* bladeShapes[2][BladeSegmentCount]{};
    bool simulating[2]{false, false};
    bool hybridTargetUsed[2]{false, false};
    Articulation motionUsed[2]{};
    bool lastTouching[2]{false, false};
    bool hasMadeSpec[2]{false, false};
    BladeCompoundSpec madeSpec[2]{};
    BladeMotor motor[2]{};
    Vec3 activeOrigin{};

    // Pool Phase 2 de capsules cinématiques sur PNJ vivants proches.
    void* npcActor[MaxNpcCapsules]{};
    void* npcShape[MaxNpcCapsules]{};
    bool npcLive[MaxNpcCapsules]{};
    float npcRadius[MaxNpcCapsules]{};
    float npcHalf[MaxNpcCapsules]{};
    std::array<uint32_t, 4> npcFilter[MaxNpcCapsules]{};
    bool npcPoolLogged = false;

    // Lot 2 : rail d'empalement / brochette multi-emplacements (`PxD6Joint`) par lame.
    struct ImpaleSlot {
        void* joint = nullptr;
        void* body = nullptr;
        uint64_t savedUserData = 0;
        uint64_t suppressedGroupBits = 0;
        float bodyMass = 5.f;
        float halfSpan = .256f;
        float deepestSolvedSlide = 0.f;
        ImpaleHandRetreat handRetreat{};
        PxTransform bladeFrame{};
        PxTransform bodyFrame{};
        uint64_t attachedAtMs = 0;
        uint64_t lateralStressSinceMs = 0;
        bool articulated = false;
        bool active = false;
    };
    ImpaleSlot impale[2][MaxImpaleSlots]{};
    int32_t impaleActiveCount[2]{0, 0};
    uint32_t handledImpaleSeq[2]{0, 0};
    uint32_t handledImpulseSeq = 0;

    // Cadavre cloué : un acteur cinématique sans forme, au point de la plaie, et un joint D6 vers le morceau traversé.
    struct CorpsePin {
        void* anchor = nullptr;
        void* joint = nullptr;
        void* body = nullptr;
        uint64_t savedUserData = 0;
        CorpsePinRequest want{};
        PxTransform bodyFrame{};
        Vec3 origin{};
        uint32_t seq = 0;
        CorpsePinCode code = CorpsePinCode::Idle;
        float seeking = 0.f;
        float strained = 0.f;
        float slid = 0.f;      // m : place du corps sur la lame depuis la plaie
    };
    CorpsePin corpsePin{};
    uint64_t thrustPierceUntilMs[2]{0, 0};
    bool thrustPierceApplied[2]{false, false};

    BladeCensus census{};
    int32_t censusPhase = 0; // 0 attente, 1 acteurs, 2 agrégats, 3 terminé (en veille d'enrichissement)
    uint32_t censusNext = 0;
    int32_t censusRetries = 0;
    uint32_t censusPasses = 0;
    bool enriching = false;
    uint64_t sceneEnteredMs = 0;
    uint64_t censusSteadySinceMs = 0;
    uint64_t censusRetryAfterMs = 0;
    uint64_t lastForeignPollMs = 0;
    uint64_t lastCensusDoneMs = 0;
    Vec3 censusAt{};
    Vec3 lastCensusPlayerPos{};

    bool filterReady = false;
    std::array<uint32_t, 4> activeFilter[2]{{0, 0, 0, 0}, {0, 0, 0, 0}};
    uint32_t activeGroupBitL = 0;
    uint32_t activeGroupBitR = 0;
    uint64_t activeWorldMask = 0;
    uint64_t staticWorldMask = 0;
    uint64_t ragdollWorldMask = 0;
    Vec3 bodyPushSmooth{};
    Vec3 wallBlockNormal[2]{};
    uint64_t wallBlockUntilMs[2]{0, 0};
    bool bladesMeet = false;
    bool bladesMeetLogged = false;
    uint64_t clashCooldownUntilMs = 0;
    uint64_t bothJamSinceMs = 0;
    float lastGapM[2]{0.f, 0.f};
    bool hasLastPlayer = false;
    Vec3 lastPlayerPos{};
    Vec3 playerPace{};
    uint64_t lastPlayerMs = 0;
    bool censusLogged = false;
    bool bladeLogged[2]{false, false};
};

PhysXEngineState engine;
void* listedActors[MaxListedActors]{};

template<typename Fn>
inline Fn vslot(void* obj, size_t slot) {
    const auto* table = *reinterpret_cast<const uintptr_t* const*>(obj);
    return reinterpret_cast<Fn>(table[slot]);
}

inline void logInfo(const char* text) {
    if (services && services->logger && ownerPlugin) services->logger->Info(ownerPlugin, text);
}

inline void logWarn(const char* text) {
    if (services && services->logger && ownerPlugin) services->logger->Warn(ownerPlugin, text);
}

// Appels PhysX 3.4.2.0 typés (tous les 49 slots sont prouvés dans CoreSlots avant activation).
inline void* pxCreateMaterial(void* physics, float sFric, float dFric, float restit) {
    using Fn = void* (*)(void*, float, float, float);
    return vslot<Fn>(physics, PhysXLayout::SlotCreateMaterial)(physics, sFric, dFric, restit);
}
inline void pxMaterialSetFrictionCombine(void* mat, int32_t mode) {
    using Fn = void (*)(void*, int32_t);
    vslot<Fn>(mat, PhysXLayout::SlotMatSetFricCombine)(mat, mode);
}
inline void pxMaterialSetRestitutionCombine(void* mat, int32_t mode) {
    using Fn = void (*)(void*, int32_t);
    vslot<Fn>(mat, PhysXLayout::SlotMatSetRestCombine)(mat, mode);
}
inline void* pxCreateRigidDynamic(void* physics, const PxTransform* pose) {
    using Fn = void* (*)(void*, const PxTransform*);
    return vslot<Fn>(physics, PhysXLayout::SlotCreateRigidDynamic)(physics, pose);
}
inline void* pxCreateSimulationShape(void* physics, const void* geom, void* mat) {
    using Fn = void* (*)(void*, const void*, void* const*, uint16_t, bool, const uint8_t*);
    void* mats[1] = {mat};
    const uint8_t flags = 1; // eSIMULATION_SHAPE uniquement : invisible aux raycasts/caméra/IA/contrôleur.
    return vslot<Fn>(physics, PhysXLayout::SlotCreateShape)(physics, geom, mats, 1, true, &flags);
}
inline void pxShapeSetLocalPose(void* sh, const PxTransform* pose) {
    using Fn = void (*)(void*, const PxTransform*);
    vslot<Fn>(sh, PhysXLayout::SlotShapeSetLocalPose)(sh, pose);
}
inline void pxShapeSetGeometry(void* sh, const void* geom) {
    using Fn = void (*)(void*, const void*);
    vslot<Fn>(sh, PhysXLayout::SlotShapeSetGeom)(sh, geom);
}
inline void pxShapeSetSimFilter(void* sh, const std::array<uint32_t, 4>& w) {
    using Fn = void (*)(void*, const uint32_t*);
    vslot<Fn>(sh, PhysXLayout::SlotShapeSetSimFilter)(sh, w.data());
}
inline std::array<uint32_t, 4> pxShapeGetSimFilter(void* sh) {
    using Fn = void* (*)(void*, uint32_t*);
    std::array<uint32_t, 4> w{};
    vslot<Fn>(sh, PhysXLayout::SlotShapeGetSimFilter)(sh, w.data());
    return w;
}
inline void pxShapeSetContactOffset(void* sh, float offset) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(sh, PhysXLayout::SlotShapeSetContactOff)(sh, offset);
}
inline int32_t pxShapeGetGeomType(void* sh) {
    using Fn = int32_t (*)(void*);
    return vslot<Fn>(sh, PhysXLayout::SlotShapeGetGeomType)(sh);
}
inline bool pxShapeGetCapsule(void* sh, PxCapsuleGeometry& out) {
    using Fn = bool (*)(void*, PxCapsuleGeometry*);
    return vslot<Fn>(sh, PhysXLayout::SlotShapeGetCapsule)(sh, &out);
}
inline void pxShapeRelease(void* sh) {
    using Fn = void (*)(void*);
    vslot<Fn>(sh, PhysXLayout::SlotShapeRelease)(sh);
}
inline uint8_t pxShapeGetFlags(void* sh) {
    using Fn = void* (*)(void*, uint8_t*);
    uint8_t flags = 0;
    vslot<Fn>(sh, PhysXLayout::SlotShapeGetFlags)(sh, &flags);
    return flags;
}
inline void pxDynWakeUp(void* actor) {
    using Fn = void (*)(void*);
    vslot<Fn>(actor, PhysXLayout::SlotDynWakeUp)(actor);
}

// Appels PxD6Joint vérifiés (Cyberpunk2077.exe 2.50 GOG — ABI MSVC x64).
inline void pxJointRelease(void* j) {
    using Fn = void (*)(void*);
    vslot<Fn>(j, D6JointLayout::SlotRelease)(j);
}
inline void pxJointGetActors(void* j, void*& a0, void*& a1) {
    using Fn = void (*)(void*, void**, void**);
    a0 = a1 = nullptr;
    vslot<Fn>(j, D6JointLayout::SlotGetActors)(j, &a0, &a1);
}
inline void pxJointSetFlag(void* j, uint16_t flag, bool value) {
    using Fn = void (*)(void*, uint16_t, bool);
    vslot<Fn>(j, D6JointLayout::SlotSetFlag)(j, flag, value);
}
inline uint16_t pxJointGetFlags(void* j) {
    using Fn = void* (*)(void*, uint16_t*);
    uint16_t f = 0;
    vslot<Fn>(j, D6JointLayout::SlotGetFlags)(j, &f);
    return f;
}
inline void pxJointSetInvMassScale0(void* j, float s) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(j, D6JointLayout::SlotSetInvMassScale0)(j, s);
}
inline void pxJointSetInvInertiaScale0(void* j, float s) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(j, D6JointLayout::SlotSetInvInerScale0)(j, s);
}
inline void* pxJointGetScene(void* j) {
    using Fn = void* (*)(void*);
    return vslot<Fn>(j, D6JointLayout::SlotGetScene)(j);
}
inline void pxD6SetMotion(void* j, int32_t axis, int32_t motion) {
    using Fn = void (*)(void*, int32_t, int32_t);
    vslot<Fn>(j, D6JointLayout::SlotSetMotion)(j, axis, motion);
}
inline int32_t pxD6GetMotion(void* j, int32_t axis) {
    using Fn = int32_t (*)(void*, int32_t);
    return vslot<Fn>(j, D6JointLayout::SlotGetMotion)(j, axis);
}
inline void pxD6SetLinearLimit(void* j, const PxJointLinearLimit& limit) {
    using Fn = void (*)(void*, const PxJointLinearLimit*);
    vslot<Fn>(j, D6JointLayout::SlotSetLinearLimit)(j, &limit);
}
inline void pxD6SetProjectionLinearTolerance(void* j, float tol) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(j, D6JointLayout::SlotSetProjLinTol)(j, tol);
}
inline void pxD6SetProjectionAngularTolerance(void* j, float tol) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(j, D6JointLayout::SlotSetProjAngTol)(j, tol);
}
inline bool pxAttachShape(void* actor, void* sh) {
    using Fn = bool (*)(void*, void*);
    return vslot<Fn>(actor, PhysXLayout::SlotRigidAttachShape)(actor, sh);
}
inline void pxActorRelease(void* actor) {
    using Fn = void (*)(void*);
    vslot<Fn>(actor, PhysXLayout::SlotActorRelease)(actor);
}
inline int32_t pxActorGetType(void* actor) {
    using Fn = int32_t (*)(void*);
    return vslot<Fn>(actor, PhysXLayout::SlotActorGetType)(actor);
}
inline PxBounds pxActorWorldBounds(void* actor) {
    using Fn = void* (*)(void*, PxBounds*, float);
    PxBounds b{};
    vslot<Fn>(actor, PhysXLayout::SlotActorWorldBounds)(actor, &b, 1.0f);
    return b;
}
inline void pxActorSetFlag(void* actor, int32_t flag, bool val) {
    using Fn = void (*)(void*, int32_t, bool);
    vslot<Fn>(actor, PhysXLayout::SlotActorSetFlag)(actor, flag, val);
}
inline PxTransform pxGetGlobalPose(void* actor) {
    using Fn = void (*)(void*, PxTransform*);
    PxTransform t{};
    vslot<Fn>(actor, PhysXLayout::SlotRigidGetGlobalPose)(actor, &t);
    return t;
}
inline void pxSetGlobalPose(void* actor, const PxTransform* pose, bool autowake) {
    using Fn = void (*)(void*, const PxTransform*, bool);
    vslot<Fn>(actor, PhysXLayout::SlotRigidSetGlobalPose)(actor, pose, autowake);
}
inline uint32_t pxGetShapes(void* actor, void** buf, uint32_t cap) {
    using Fn = uint32_t (*)(void*, void**, uint32_t, uint32_t);
    return vslot<Fn>(actor, PhysXLayout::SlotRigidGetShapes)(actor, buf, cap, 0);
}
inline void pxSetCMassPose(void* actor, const PxTransform* pose) {
    using Fn = void (*)(void*, const PxTransform*);
    vslot<Fn>(actor, PhysXLayout::SlotBodySetCMassPose)(actor, pose);
}
inline void pxSetMass(void* actor, float m) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(actor, PhysXLayout::SlotBodySetMass)(actor, m);
}
inline float pxGetMass(void* actor) {
    using Fn = float (*)(void*);
    return vslot<Fn>(actor, PhysXLayout::SlotBodyGetMass)(actor);
}
inline void pxSetInertia(void* actor, const float inertia[3]) {
    using Fn = void (*)(void*, const float*);
    vslot<Fn>(actor, PhysXLayout::SlotBodySetInertia)(actor, inertia);
}
inline Vec3 pxGetLinVel(void* actor) {
    using Fn = void (*)(void*, float*);
    float v[3]{};
    vslot<Fn>(actor, PhysXLayout::SlotBodyGetLinVel)(actor, v);
    return {v[0], v[1], v[2]};
}
inline void pxSetLinVel(void* actor, const Vec3& v, bool wake) {
    using Fn = void (*)(void*, const float*, bool);
    const float a[3]{v.x, v.y, v.z};
    vslot<Fn>(actor, PhysXLayout::SlotBodySetLinVel)(actor, a, wake);
}
inline Vec3 pxGetAngVel(void* actor) {
    using Fn = void (*)(void*, float*);
    float w[3]{};
    vslot<Fn>(actor, PhysXLayout::SlotBodyGetAngVel)(actor, w);
    return {w[0], w[1], w[2]};
}
inline void pxSetAngVel(void* actor, const Vec3& w, bool wake) {
    using Fn = void (*)(void*, const float*, bool);
    const float a[3]{w.x, w.y, w.z};
    vslot<Fn>(actor, PhysXLayout::SlotBodySetAngVel)(actor, a, wake);
}
inline void pxBodySetFlag(void* actor, int32_t flag, bool val) {
    using Fn = void (*)(void*, int32_t, bool);
    vslot<Fn>(actor, PhysXLayout::SlotBodySetFlag)(actor, flag, val);
}
inline uint8_t pxBodyGetFlags(void* actor) {
    using Fn = void* (*)(void*, uint8_t*);
    uint8_t f = 0;
    vslot<Fn>(actor, PhysXLayout::SlotBodyGetFlags)(actor, &f);
    return f;
}
inline void pxSetMaxDepenetration(void* actor, float v) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(actor, PhysXLayout::SlotBodySetMaxDepen)(actor, v);
}
inline void pxSetLinDamping(void* actor, float d) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(actor, PhysXLayout::SlotDynSetLinDamp)(actor, d);
}
inline void pxSetAngDamping(void* actor, float d) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(actor, PhysXLayout::SlotDynSetAngDamp)(actor, d);
}
inline void pxSetMaxAngVel(void* actor, float w) {
    using Fn = void (*)(void*, float);
    vslot<Fn>(actor, PhysXLayout::SlotDynSetMaxAngVel)(actor, w);
}
inline void pxSetSolverIter(void* actor, uint32_t minPos, uint32_t minVel) {
    using Fn = void (*)(void*, uint32_t, uint32_t);
    vslot<Fn>(actor, PhysXLayout::SlotDynSetSolverIter)(actor, minPos, minVel);
}
inline void pxSceneAddActor(void* scene, void* actor) {
    using Fn = void (*)(void*, void*, const void*);
    vslot<Fn>(scene, PhysXLayout::SlotAddActor)(scene, actor, nullptr);
}
inline void pxSceneRemoveActor(void* scene, void* actor, bool wake) {
    using Fn = void (*)(void*, void*, bool);
    vslot<Fn>(scene, PhysXLayout::SlotRemoveActor)(scene, actor, wake);
}
inline void pxSceneResetFiltering(void* scene, void* actor) {
    using Fn = void (*)(void*, void*);
    vslot<Fn>(scene, PhysXLayout::SlotResetFiltering)(scene, actor);
}
inline uint32_t pxSceneGetActors(void* scene, uint16_t types, void** buf, uint32_t cap) {
    using Fn = uint32_t (*)(void*, const uint16_t*, void**, uint32_t, uint32_t);
    return vslot<Fn>(scene, PhysXLayout::SlotGetActors)(scene, &types, buf, cap, 0);
}
inline uint32_t pxSceneGetAggregates(void* scene, void** buf, uint32_t cap) {
    using Fn = uint32_t (*)(void*, void**, uint32_t, uint32_t);
    return vslot<Fn>(scene, PhysXLayout::SlotGetAggregates)(scene, buf, cap, 0);
}
inline uint32_t pxAggregateGetActors(void* ag, void** buf, uint32_t cap) {
    using Fn = uint32_t (*)(void*, void**, uint32_t, uint32_t);
    return vslot<Fn>(ag, PhysXLayout::SlotAggregateGetActors)(ag, buf, cap, 0);
}

inline float outOfRange(float c, float lo, float hi) {
    if (c < lo) return lo - c;
    if (c > hi) return c - hi;
    return 0.f;
}

bool isOwnActor(void* a) {
    if (!a) return true;
    if (a == engine.bladeActor[0] || a == engine.bladeActor[1] || a == engine.corpsePin.anchor) return true;
    for (uint32_t i = 0; i < MaxNpcCapsules; ++i) {
        if (engine.npcActor[i] == a) return true;
    }
    return false;
}

bool ensureMaterial() {
    if (engine.material) return true;
    if (!physxRoot) return false;
    // Friction basse type PhysHands (0.05 avec CombineModeMin) : glissement net le long des murs
    // sans que la friction tangentielle ne corrompe la normale `pushedOut`.
    engine.material = pxCreateMaterial(physxRoot, .06f, .05f, 0.f);
    if (!engine.material) return false;
    if (*reinterpret_cast<const uintptr_t*>(engine.material) == physxBase + PhysXLayout::MaterialTableRva) {
        pxMaterialSetFrictionCombine(engine.material, PhysXLayout::CombineModeMin);
        pxMaterialSetRestitutionCombine(engine.material, PhysXLayout::CombineModeMin);
    }
    return true;
}

// Lecture protégée SEH (sans objets C++ sur la pile) du back-pointer et de l'origine de la scène monde REDengine.
bool readWorldOriginSafe(const void* scene, float& ox, float& oy, float& oz) {
    if (!scene) return false;
    __try {
        const auto* sceneBytes = reinterpret_cast<const uint8_t*>(scene);
        const auto* owner = *reinterpret_cast<const uint8_t* const*>(sceneBytes + PhysXLayout::SceneUserDataOffset);
        if (!owner) return false;
        const auto* backPtr = *reinterpret_cast<const void* const*>(owner + PhysXLayout::OwnerSceneBackPtrOffset);
        if (backPtr != scene) return false;
        const auto* origin = reinterpret_cast<const float*>(owner + PhysXLayout::OwnerOriginOffset);
        ox = origin[0];
        oy = origin[1];
        oz = origin[2];
        return std::isfinite(ox) && std::isfinite(oy) && std::isfinite(oz);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

void clearPublishedPoses(uint64_t nowMs) {
    const SolvedPoseData off{false, false, false, {}, {0.f, 0.f, 0.f, 1.f}, nowMs};
    solvedPoseChannel[0].write(off);
    solvedPoseChannel[1].write(off);
    bodyPushChannel.write({{}, {}, 0, nowMs, false});
}

void updateEngineStats() {
    uint32_t actors = 0;
    bool anyAllocated = engine.corpsePin.anchor != nullptr;
    for (int s = 0; s < 2; ++s) {
        if (engine.bladeActor[s]) anyAllocated = true;
        if (engine.bladeActor[s] && engine.simulating[s]) actors++;
    }
    uint32_t npcActive = 0;
    for (uint32_t i = 0; i < MaxNpcCapsules; ++i) {
        if (engine.npcActor[i]) anyAllocated = true;
        if (engine.npcActor[i] && engine.npcLive[i]) npcActive++;
    }
    hasLiveActors.store(anyAllocated, std::memory_order_release);
    probeState.setEngineStats(
        engine.filterReady,
        actors,
        npcActive,
        engine.activeGroupBitL,
        engine.activeGroupBitR,
        engine.census.staticCount(),
        engine.censusPasses,
        static_cast<uint32_t>(engine.activeWorldMask & 0xFFFFFFFFULL));
}

// Abandonne l'état d'une ancienne scène déjà détruite par REDengine (NE JAMAIS appeler removeActor/release dessus).
void abandonScene(void* newScene, uint64_t nowMs) {
    engine.activeScene = newScene;
    for (int s = 0; s < 2; ++s) {
        for (size_t k = 0; k < MaxImpaleSlots; ++k) engine.impale[s][k] = {};
        engine.impaleActiveCount[s] = 0;
        impaleCountAtomic[s].store(0, std::memory_order_relaxed);
        engine.thrustPierceUntilMs[s] = 0;
        engine.thrustPierceApplied[s] = false;
        engine.bladeActor[s] = nullptr;
        for (size_t k = 0; k < BladeSegmentCount; ++k) engine.bladeShapes[s][k] = nullptr;
        engine.simulating[s] = false;
        engine.hybridTargetUsed[s] = false;
        engine.lastTouching[s] = false;
        engine.hasMadeSpec[s] = false;
        engine.motor[s].reset();
        engine.bladeLogged[s] = false;
    }
    for (uint32_t i = 0; i < MaxNpcCapsules; ++i) {
        engine.npcActor[i] = nullptr;
        engine.npcShape[i] = nullptr;
        engine.npcLive[i] = false;
        engine.npcRadius[i] = 0.f;
        engine.npcHalf[i] = 0.f;
        engine.npcFilter[i] = {0, 0, 0, 0};
    }
    engine.npcPoolLogged = false;
    const uint32_t pinSeq = engine.corpsePin.seq;
    const bool pinned = engine.corpsePin.code != CorpsePinCode::Idle;
    engine.corpsePin = {};
    engine.corpsePin.seq = pinSeq;
    if (pinned) corpsePinReportChannel.write({pinSeq, CorpsePinCode::Torn, 0, 0.f});
    engine.census.reset();
    engine.censusPhase = 0;
    engine.censusNext = 0;
    engine.censusRetries = 0;
    engine.censusPasses = 0;
    engine.enriching = false;
    engine.sceneEnteredMs = nowMs;
    engine.censusSteadySinceMs = 0;
    engine.censusRetryAfterMs = 0;
    engine.lastForeignPollMs = 0;
    engine.lastCensusDoneMs = 0;
    engine.filterReady = false;
    engine.activeFilter[0] = {0, 0, 0, 0};
    engine.activeFilter[1] = {0, 0, 0, 0};
    engine.activeGroupBitL = 0;
    engine.activeGroupBitR = 0;
    engine.activeWorldMask = 0;
    engine.staticWorldMask = 0;
    engine.ragdollWorldMask = 0;
    engine.bodyPushSmooth = {};
    engine.wallBlockNormal[0] = engine.wallBlockNormal[1] = {};
    engine.wallBlockUntilMs[0] = engine.wallBlockUntilMs[1] = 0;
    engine.bladesMeet = false;
    engine.bladesMeetLogged = false;
    engine.clashCooldownUntilMs = 0;
    engine.bothJamSinceMs = 0;
    engine.lastGapM[0] = engine.lastGapM[1] = 0.f;
    engine.hasLastPlayer = false;
    engine.lastPlayerPos = {};
    engine.playerPace = {};
    engine.lastPlayerMs = 0;
    engine.censusLogged = false;
    clearPublishedPoses(nowMs);
    updateEngineStats();
}

void rebuildAndApplyBladeFilters(void* scene);

void releaseImpaleSlot(void* scene, int side, size_t idx, const char* reason = "context",
                       float slide = 0.f, float offset = 0.f, float handRetreat = 0.f,
                       bool refreshFilter = true) {
    if (side < 0 || side > 1 || idx >= MaxImpaleSlots) return;
    auto& slot = engine.impale[side][idx];
    const bool hadSuppressed = slot.suppressedGroupBits != 0;
    if (slot.joint) {
        char message[240]{};
        std::snprintf(message, sizeof(message),
                      "Mantis D6 detached side=%d slot=%zu reason=%s held_ms=%llu slide=%.3f offset=%.3f max_depth=%.3f hand_retreat=%.3f",
                      side, idx, reason, static_cast<unsigned long long>(GetTickCount64() - slot.attachedAtMs),
                      slide, offset, std::max(0.f, slot.halfSpan - slot.deepestSolvedSlide), handRetreat);
        logInfo(message);
        if (scene && scene == engine.activeScene && pxJointGetScene(slot.joint) == scene) {
            pxJointRelease(slot.joint);
        }
        slot.joint = nullptr;
    }
    slot = {};
    if (refreshFilter && hadSuppressed && scene && scene == engine.activeScene && engine.filterReady) {
        rebuildAndApplyBladeFilters(scene);
    }
}

void releaseBladeImpales(void* scene, int side, const char* reason = "context", bool refreshFilter = true) {
    if (side < 0 || side > 1) return;
    bool hadSuppressed = false;
    for (size_t k = 0; k < MaxImpaleSlots; ++k) {
        if (engine.impale[side][k].active || engine.impale[side][k].joint) {
            if (engine.impale[side][k].suppressedGroupBits != 0) hadSuppressed = true;
            releaseImpaleSlot(scene, side, k, reason, 0.f, 0.f, 0.f, false);
        }
    }
    engine.impaleActiveCount[side] = 0;
    impaleCountAtomic[side].store(0, std::memory_order_relaxed);
    if (refreshFilter && hadSuppressed && scene && scene == engine.activeScene && engine.filterReady) {
        rebuildAndApplyBladeFilters(scene);
    }
}

bool impaledActorAlive(void* a, uint64_t savedUserData) {
    if (!a || !physxBase || savedUserData == 0 || savedUserData == ~uint64_t(0)) return false;
    if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return false;
    const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
    return ud == savedUserData;
}

// Le clou est retiré : le corps reprend son poids. `keepAnchor` : le corps a quitté la physique, il peut y revenir.
void releaseCorpsePin(void* scene, const char* reason, bool keepAnchor = false) {
    auto& pin = engine.corpsePin;
    const bool here = scene && scene == engine.activeScene;
    if (pin.joint) {
        void* a0 = nullptr;
        void* a1 = nullptr;
        if (here && pxJointGetScene(pin.joint) == scene) pxJointGetActors(pin.joint, a0, a1);
        const bool alive = a1 && a1 == pin.body && impaledActorAlive(a1, pin.savedUserData);
        if (here) pxJointRelease(pin.joint);
        if (alive && (pxBodyGetFlags(a1) & 1u) == 0) pxDynWakeUp(a1);
        char message[160]{};
        std::snprintf(message, sizeof(message), "Mantis corpse nail removed reason=%s body_alive=%d", reason, alive ? 1 : 0);
        logInfo(message);
    }
    pin.joint = nullptr;
    pin.body = nullptr;
    pin.savedUserData = 0;
    pin.strained = 0.f;
    if (!keepAnchor && pin.anchor) {
        if (here) {
            pxSceneRemoveActor(scene, pin.anchor, true);
            pxActorRelease(pin.anchor);
        }
        pin.anchor = nullptr;
    }
}

// Détruit proprement nos acteurs lames + capsules PNJ + joints d'empalement dans la scène courante encore vivante.
void destroyAllActors(void* scene, uint64_t nowMs) {
    bool removedAny = engine.corpsePin.anchor != nullptr;
    if (engine.corpsePin.code != CorpsePinCode::Idle) {
        releaseCorpsePin(scene, "disabled");
        engine.corpsePin.code = CorpsePinCode::Idle;
        corpsePinReportChannel.write({engine.corpsePin.seq, CorpsePinCode::Torn, 0, 0.f});
    }
    for (int s = 0; s < 2; ++s) {
        releaseBladeImpales(scene, s, "disabled", false);
        if (engine.bladeActor[s]) {
            pxSceneRemoveActor(scene, engine.bladeActor[s], true);
            pxActorRelease(engine.bladeActor[s]);
            engine.bladeActor[s] = nullptr;
            for (size_t k = 0; k < BladeSegmentCount; ++k) engine.bladeShapes[s][k] = nullptr;
            engine.simulating[s] = false;
            engine.lastTouching[s] = false;
            engine.hasMadeSpec[s] = false;
            engine.motor[s].reset();
            removedAny = true;
        }
    }
    uint32_t removedNpc = 0;
    for (uint32_t i = 0; i < MaxNpcCapsules; ++i) {
        if (engine.npcActor[i]) {
            pxSceneRemoveActor(scene, engine.npcActor[i], true);
            pxActorRelease(engine.npcActor[i]);
            engine.npcActor[i] = nullptr;
            engine.npcShape[i] = nullptr;
            engine.npcLive[i] = false;
            engine.npcRadius[i] = 0.f;
            engine.npcHalf[i] = 0.f;
            engine.npcFilter[i] = {0, 0, 0, 0};
            removedNpc++;
            removedAny = true;
        }
    }
    engine.bladesMeet = false;
    engine.clashCooldownUntilMs = 0;
    engine.bothJamSinceMs = 0;
    engine.lastGapM[0] = engine.lastGapM[1] = 0.f;
    engine.bodyPushSmooth = {};
    engine.wallBlockNormal[0] = engine.wallBlockNormal[1] = {};
    engine.wallBlockUntilMs[0] = engine.wallBlockUntilMs[1] = 0;
    engine.hasLastPlayer = false;
    engine.playerPace = {};
    clearPublishedPoses(nowMs);
    updateEngineStats();
    if (removedAny) {
        char msg[160]{};
        std::snprintf(msg, sizeof(msg),
                      "Mantis PhysX actors removed and released (toggle OFF, npcCapsules=%u)", removedNpc);
    logInfo(msg);
    }
}

void setBladeMassAndInertia(void* actor, const BladeCompoundSpec& spec) {
    const float m = BladeMotor::MassKg;
    const PxTransform cmass{{0.f, 0.f, 0.f, 1.f}, spec.localCom};
    pxSetCMassPose(actor, &cmass);
    pxSetMass(actor, m);
    // Inertie ISOTROPE (I_x == I_y == I_z) + zéro damping : en air libre, le couple gyroscopique w x (I*w) est
    // strictement nul -> v_after == gaveComVel et w_after == gaveAngVel exactement -> ZÉRO faux contact en air libre !
    const float s2 = spec.scale * spec.scale;
    const float iso = std::max(.024f, .028f * s2);
    const float inertia[3] = {iso, iso, iso};
    pxSetInertia(actor, inertia);
}

bool ensureBladeActor(void* scene, int side, const PxTransform& startPose, const BladeCompoundSpec& spec) {
    if (engine.bladeActor[side]) return true;
    if (!ensureMaterial()) return false;
    if (!spec.valid) return false;
    void* a = pxCreateRigidDynamic(physxRoot, &startPose);
    if (!a) return false;

    void* createdShapes[BladeSegmentCount]{};
    for (size_t i = 0; i < BladeSegmentCount; ++i) {
        PxBoxGeometry geom{};
        geom.kind = PhysXLayout::GeomBox;
        geom.half[0] = spec.boxes[i].half[0];
        geom.half[1] = spec.boxes[i].half[1];
        geom.half[2] = spec.boxes[i].half[2];
        void* sh = pxCreateSimulationShape(physxRoot, &geom, engine.material);
        if (!sh) {
            pxActorRelease(a);
            return false;
        }
        const PxTransform lp{{0.f, 0.f, 0.f, 1.f}, spec.boxes[i].center};
        pxShapeSetLocalPose(sh, &lp);
        pxShapeSetContactOffset(sh, BladeContactOffsetM);
        pxShapeSetSimFilter(sh, engine.activeFilter[side]);
        if (!pxAttachShape(a, sh)) {
            pxShapeRelease(sh);
            pxActorRelease(a);
            return false;
        }
        pxShapeRelease(sh);
        createdShapes[i] = sh;
    }

    setBladeMassAndInertia(a, spec);
    pxActorSetFlag(a, PhysXLayout::ActorFlagDisableGravity, true);
    // PhysX 3.4 ignore eENABLE_SPECULATIVE_CCD si eENABLE_CCD est déjà actif : on active uniquement swept CCD (comme PhysHands ccd=1).
    pxBodySetFlag(a, PhysXLayout::BodyFlagEnableCcd, true);
    pxSetLinDamping(a, 0.f);
    pxSetAngDamping(a, 0.f);
    pxSetMaxAngVel(a, 200.f);
    pxSetMaxDepenetration(a, 2.5f);
    pxSetSolverIter(a, 24, 8);

    *reinterpret_cast<uintptr_t*>(reinterpret_cast<uint8_t*>(a) + PhysXLayout::ActorUserDataOffset) = ~uintptr_t(0);

    pxSceneAddActor(scene, a);
    engine.bladeActor[side] = a;
    for (size_t i = 0; i < BladeSegmentCount; ++i) engine.bladeShapes[side][i] = createdShapes[i];
    engine.simulating[side] = true;
    engine.hasMadeSpec[side] = true;
    engine.madeSpec[side] = spec;
    engine.motor[side].reset();

    if (!engine.bladeLogged[side]) {
        engine.bladeLogged[side] = true;
        const auto& tip = spec.boxes[BladeSegmentCount - 1];
        const float tipThickMm = tip.half[1] * 2000.f;
        const float tipHeightMm = tip.half[2] * 2000.f;
        char msg[256]{};
        std::snprintf(msg, sizeof(msg),
                      "Mantis PhysX compound blade created: side=%s shapes=%zu scale=%.3f tip=%.1fx%.1fmm bit=%u mask=%08x%08x",
                      side == 0 ? "L" : "R",
                      BladeSegmentCount, spec.scale, tipThickMm, tipHeightMm,
                      side == 0 ? engine.activeGroupBitL : engine.activeGroupBitR,
                      engine.activeFilter[side][3], engine.activeFilter[side][2]);
        logInfo(msg);
    }
    return true;
}

void updateBladeProfile(int side, const BladeCompoundSpec& spec, uint64_t nowMs) {
    if (!engine.bladeActor[side] || engine.motor[side].isTouching(nowMs)) return;
    const auto& prior = engine.madeSpec[side];
    if (!spec.valid || (prior.katana == spec.katana && std::abs(spec.scale - prior.scale) < .02f)) return;
    for (size_t i = 0; i < BladeSegmentCount; ++i) {
        if (!engine.bladeShapes[side][i]) continue;
        PxBoxGeometry geom{};
        geom.kind = PhysXLayout::GeomBox;
        geom.half[0] = spec.boxes[i].half[0];
        geom.half[1] = spec.boxes[i].half[1];
        geom.half[2] = spec.boxes[i].half[2];
        pxShapeSetGeometry(engine.bladeShapes[side][i], &geom);
        const PxTransform lp{{0.f, 0.f, 0.f, 1.f}, spec.boxes[i].center};
        pxShapeSetLocalPose(engine.bladeShapes[side][i], &lp);
    }
    setBladeMassAndInertia(engine.bladeActor[side], spec);
    engine.madeSpec[side] = spec;
    engine.motor[side].clearGave();
}

void rebuildAndApplyBladeFilters(void* scene) {
    const uint64_t nowMs = GetTickCount64();
    const uint64_t dynamicNonStatic = engine.activeWorldMask & ~engine.staticWorldMask;
    uint64_t exclude[2]{0ULL, 0ULL};
    for (int side = 0; side < 2; ++side) {
        for (size_t k = 0; k < MaxImpaleSlots; ++k) {
            if (engine.impale[side][k].active) {
                exclude[side] |= engine.impale[side][k].suppressedGroupBits;
            }
        }
        const bool piercing = engine.thrustPierceUntilMs[side] != 0 && nowMs < engine.thrustPierceUntilMs[side];
        engine.thrustPierceApplied[side] = piercing;
        if (piercing) {
            // Pendant un estoc d'empalement (240 ms), cède les groupes dynamiques/ragdoll afin que
            // la lame pénètre franchement dans le corps au lieu de rebondir sur sa surface.
            exclude[side] |= dynamicNonStatic;
        }
    }
    const uint64_t maskL = (engine.activeWorldMask & ~exclude[0])
        | (engine.bladesMeet ? (1ULL << engine.activeGroupBitR) : 0ULL);
    const uint64_t maskR = (engine.activeWorldMask & ~exclude[1])
        | (engine.bladesMeet ? (1ULL << engine.activeGroupBitL) : 0ULL);
    engine.activeFilter[0][2] = static_cast<uint32_t>(maskL & 0xFFFFFFFFULL);
    engine.activeFilter[0][3] = static_cast<uint32_t>(maskL >> 32);
    engine.activeFilter[1][2] = static_cast<uint32_t>(maskR & 0xFFFFFFFFULL);
    engine.activeFilter[1][3] = static_cast<uint32_t>(maskR >> 32);
    for (int side = 0; side < 2; ++side) {
        if (!engine.bladeActor[side]) continue;
        bool any = false;
        for (size_t i = 0; i < BladeSegmentCount; ++i) {
            if (engine.bladeShapes[side][i]) {
                pxShapeSetSimFilter(engine.bladeShapes[side][i], engine.activeFilter[side]);
                any = true;
            }
        }
        if (any) pxSceneResetFiltering(scene, engine.bladeActor[side]);
    }
}

void updatePlayerPace(const LuaSyncData& sync, bool syncFresh, uint64_t nowMs) {
    if (!syncFresh || !sync.playerValid) {
        engine.hasLastPlayer = false;
        engine.playerPace = {};
        return;
    }
    if (!engine.hasLastPlayer) {
        engine.lastPlayerPos = sync.playerPos;
        engine.lastPlayerMs = nowMs;
        engine.hasLastPlayer = true;
        engine.playerPace = {};
        return;
    }
    const Vec3 delta = sync.playerPos - engine.lastPlayerPos;
    const float dist = len3(delta);
    const uint64_t elapsedMs = nowMs >= engine.lastPlayerMs ? nowMs - engine.lastPlayerMs : 0;
    if (dist < 1e-4f) {
        if (elapsedMs > 120) engine.playerPace = {};
        return;
    }
    engine.lastPlayerPos = sync.playerPos;
    engine.lastPlayerMs = nowMs;
    if (dist > 1.0f || elapsedMs < 4 || elapsedMs > 120) {
        engine.playerPace = {};
        return;
    }
    const float secs = static_cast<float>(elapsedMs) * .001f;
    engine.playerPace = clampLen3(delta * (1.f / secs), 15.f);
}

void stepBladeClash(void* scene, uint64_t nowMs) {
    const bool bothLive = engine.filterReady
        && engine.bladeActor[0] && engine.bladeActor[1]
        && engine.simulating[0] && engine.simulating[1];
    bool nextMeet = engine.bladesMeet;
    if (!bothLive) {
        nextMeet = false;
        engine.bothJamSinceMs = 0;
    } else {
        const PxTransform pL = pxGetGlobalPose(engine.bladeActor[0]);
        const PxTransform pR = pxGetGlobalPose(engine.bladeActor[1]);
        const Vec3 cL = pL.p + qrot(pL.q, engine.madeSpec[0].localCom);
        const Vec3 cR = pR.p + qrot(pR.q, engine.madeSpec[1].localCom);
        const float centerDist = (finite3(cL) && finite3(cR)) ? len3(cL - cR) : 0.f;
        if (!engine.bladesMeet) {
            engine.bothJamSinceMs = 0;
            // Active le clash lame-contre-lame dès que les centres sont espacés >= 6 cm hors pause anti-blocage.
            if (nowMs >= engine.clashCooldownUntilMs && centerDist >= .06f) {
                nextMeet = true;
            }
        } else {
            // Sécurité anti-enchevêtrement uniquement sur vrai blocage bilatéral profond (> 22 cm sur les
            // deux lames simultanément pendant >= 220 ms) : ne coupe jamais lors d'un croisement normal.
            const bool jammed = engine.lastTouching[0] && engine.lastTouching[1]
                && engine.lastGapM[0] > .22f && engine.lastGapM[1] > .22f;
            if (jammed) {
                if (engine.bothJamSinceMs == 0) engine.bothJamSinceMs = nowMs;
                if (nowMs - engine.bothJamSinceMs >= 220) {
                    nextMeet = false;
                    engine.bothJamSinceMs = 0;
                    engine.clashCooldownUntilMs = nowMs + 220;
                }
            } else {
                engine.bothJamSinceMs = 0;
            }
        }
    }
    if (nextMeet != engine.bladesMeet) {
        engine.bladesMeet = nextMeet;
        rebuildAndApplyBladeFilters(scene);
        if (nextMeet && !engine.bladesMeetLogged) {
            engine.bladesMeetLogged = true;
            logInfo("Mantis PhysX blade-to-blade clash enabled");
        }
    }
}

void sampleCensusActor(void* a, bool isRagdollAggregate = false) {
    if (isOwnActor(a)) return;
    int32_t kind = pxActorGetType(a);
    if (kind != 0 && kind != 1 && kind != 4) return;
    if (kind == 4) kind = 1;

    // Les acteurs créés par PhysHands portent userData == ~0 : on exclut explicitement tous leurs bits de groupe
    // quelle que soit leur position courante (même garés au repos ou avant le premier pas).
    const auto userData = *reinterpret_cast<const uintptr_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
    if (userData == ~uintptr_t(0)) {
        void* shapes[8]{};
        const uint32_t nShapes = std::min<uint32_t>(8, pxGetShapes(a, shapes, 8));
        for (uint32_t k = 0; k < nShapes; ++k) {
            if (shapes[k]) engine.census.noteForeignShape(pxShapeGetSimFilter(shapes[k]));
        }
        return;
    }

    const PxBounds b = pxActorWorldBounds(a);
    const float dx = outOfRange(engine.censusAt.x, b.lo[0], b.hi[0]);
    const float dy = outOfRange(engine.censusAt.y, b.lo[1], b.hi[1]);
    const float dz = outOfRange(engine.censusAt.z, b.lo[2], b.hi[2]);
    if (!(dx * dx + dy * dy + dz * dz <= CensusRadiusM * CensusRadiusM)) return;

    void* shapes[8]{};
    const uint32_t nShapes = std::min<uint32_t>(8, pxGetShapes(a, shapes, 8));
    if (nShapes == 0) return;

    const float h2 = dx * dx + dy * dy;
    const bool byPlayer = (h2 <= NearPlayerRadiusM * NearPlayerRadiusM)
        && b.hi[2] >= engine.censusAt.z - .2f && b.lo[2] <= engine.censusAt.z + 2.1f;
    bool isKinematic = false;
    bool isHeavy = false;
    if (kind == 1) {
        isKinematic = (pxBodyGetFlags(a) & 1u) != 0;
        isHeavy = pxGetMass(a) > BladeCensus::HeavyMassKg;
    }
    const bool isRagdoll = isRagdollAggregate && kind == 1 && !isKinematic;

    for (uint32_t k = 0; k < nShapes; ++k) {
        void* sh = shapes[k];
        if (!sh) continue;
        const auto w = pxShapeGetSimFilter(sh);
        bool isCapsule = false;
        PxCapsuleGeometry cap{};
        if (isKinematic && pxShapeGetGeomType(sh) == PhysXLayout::GeomCapsule) {
            isCapsule = pxShapeGetCapsule(sh, cap);
        }
        engine.census.recordShape(w, kind == 0, isKinematic, isHeavy, byPlayer, isCapsule, cap.radius, cap.halfHeight, isRagdoll);
    }
}

void stepCensus(void* scene, const LuaSyncData& sync, bool syncFresh, uint64_t nowMs) {
    // Passe d'enrichissement continue (sans jamais réinitialiser census ni couper les lames) :
    // capture les cadavres ragdoll et nouveaux props découverts au fil du combat et des déplacements.
    if (engine.censusPhase == 3) {
        if (!engine.filterReady || !syncFresh || !sync.playerValid || engine.censusPasses >= MaxEnrichPasses) return;
        const float moved = len3(sync.playerPos - engine.lastCensusPlayerPos);
        const uint64_t since = nowMs >= engine.lastCensusDoneMs ? nowMs - engine.lastCensusDoneMs : 0;
        if (moved >= EnrichMoveThresholdM || since >= EnrichIntervalMs) {
            engine.censusAt = sync.playerPos - engine.activeOrigin;
            engine.lastCensusPlayerPos = sync.playerPos;
            engine.censusNext = 0;
            engine.enriching = true;
            engine.censusPhase = 1;
        }
        return;
    }
    if (engine.censusPhase == 0) {
        if (!syncFresh || !sync.playerValid) {
            engine.censusSteadySinceMs = 0;
            return;
        }
        if (engine.censusRetryAfterMs != 0 && nowMs < engine.censusRetryAfterMs) return;
        if (engine.censusSteadySinceMs == 0) engine.censusSteadySinceMs = nowMs;
        const uint64_t steadyMs = nowMs >= engine.censusSteadySinceMs ? nowMs - engine.censusSteadySinceMs : 0;
        const uint64_t sceneMs = nowMs >= engine.sceneEnteredMs ? nowMs - engine.sceneEnteredMs : 0;
        if (steadyMs < PhysHandsMinLeadMs || sceneMs < PhysHandsMinLeadMs) return;
        if (steadyMs < PhysHandsLeadMs) {
            // Vérifie toutes les 200 ms si PhysHands a déjà créé ses acteurs (userData == ~0).
            // Dès qu'au moins 1 acteur PhysHands est vivant dans la scène, son recensement est terminé :
            // on peut démarrer le nôtre immédiatement en garantissant l'exclusion de ses bits.
            if (nowMs - engine.lastForeignPollMs < 200) return;
            engine.lastForeignPollMs = nowMs;
            const uint32_t dynCount = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
            bool physHandsLive = false;
            for (uint32_t i = 0; i < dynCount; ++i) {
                void* a = listedActors[i];
                if (!a || isOwnActor(a)) continue;
                const auto ud = *reinterpret_cast<const uintptr_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
                if (ud == ~uintptr_t(0)) {
                    physHandsLive = true;
                    break;
                }
            }
            if (!physHandsLive) return;
        }

        engine.census.reset();
        engine.censusAt = sync.playerPos - engine.activeOrigin;
        engine.lastCensusPlayerPos = sync.playerPos;
        engine.censusNext = 0;
        engine.enriching = false;
        engine.censusPhase = 1;
        return;
    }
    const uint32_t slice = engine.enriching ? CensusEnrichSlice : CensusActorSlice;
    if (engine.censusPhase == 1) {
        const uint32_t count = pxSceneGetActors(scene, static_cast<uint16_t>(1u | 2u), listedActors, MaxListedActors);
        const uint32_t end = std::min(engine.censusNext + slice, count);
        for (uint32_t i = engine.censusNext; i < end; ++i) {
            sampleCensusActor(listedActors[i]);
        }
        engine.censusNext = end;
        if (end >= count) {
            engine.censusNext = 0;
            engine.censusPhase = 2;
        }
        return;
    }
    if (engine.censusPhase == 2) {
        const uint32_t count = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
        const uint32_t end = std::min(engine.censusNext + CensusAggregateSlice, count);
        void* members[64]{};
        for (uint32_t i = engine.censusNext; i < end; ++i) {
            if (!listedActors[i]) continue;
            const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
            // Détecte les agrégats articulés de ragdolls/cadavres (>= 3 os dynamiques non-cinématiques)
            // afin de ne JAMAIS les inclure dans les collisions dures des lames (anti-écartement des bras).
            uint32_t dynNonKin = 0;
            for (uint32_t m = 0; m < n; ++m) {
                void* mem = members[m];
                if (!mem || isOwnActor(mem)) continue;
                const int32_t k = pxActorGetType(mem);
                if ((k == 1 || k == 4) && (pxBodyGetFlags(mem) & 1u) == 0) {
                    dynNonKin++;
                }
            }
            const bool isRagdollAgg = dynNonKin >= 3;
            for (uint32_t m = 0; m < n; ++m) {
                sampleCensusActor(members[m], isRagdollAgg);
            }
        }
        engine.censusNext = end;
        if (end < count) return;

        const auto res = engine.census.buildFilter(engine.activeGroupBitL, engine.activeGroupBitR);
        if (engine.enriching) {
            engine.censusPhase = 3;
            engine.enriching = false;
            engine.lastCensusDoneMs = nowMs;
            engine.censusPasses++;
            if (res.ok) {
                const uint64_t nextRagdoll = engine.ragdollWorldMask | res.ragdollWorldMask;
                const uint64_t nextStatic = engine.staticWorldMask | res.staticWorldMask;
                const uint64_t nextWorld = (engine.activeWorldMask | res.worldMask) & ~nextRagdoll;
                if (nextWorld != engine.activeWorldMask || nextStatic != engine.staticWorldMask
                    || nextRagdoll != engine.ragdollWorldMask) {
                    engine.ragdollWorldMask = nextRagdoll;
                    engine.staticWorldMask = nextStatic;
                    engine.activeWorldMask = nextWorld;
                    rebuildAndApplyBladeFilters(scene);
                    char msg[256]{};
                    std::snprintf(msg, sizeof(msg),
                                  "Mantis PhysX mask updated (pass %u): groups=%zu mask=%08x%08x static=%08x%08x ragdoll_excl=%08x%08x",
                                  engine.censusPasses, engine.census.groupCount(),
                                  static_cast<uint32_t>(engine.activeWorldMask >> 32),
                                  static_cast<uint32_t>(engine.activeWorldMask & 0xFFFFFFFFULL),
                                  static_cast<uint32_t>(engine.staticWorldMask >> 32),
                                  static_cast<uint32_t>(engine.staticWorldMask & 0xFFFFFFFFULL),
                                  static_cast<uint32_t>(engine.ragdollWorldMask >> 32),
                                  static_cast<uint32_t>(engine.ragdollWorldMask & 0xFFFFFFFFULL));
                    logInfo(msg);
                }
            }
            updateEngineStats();
            return;
        }

        if (res.ok && (engine.census.staticCount() >= 10 || engine.censusRetries >= 5)) {
            engine.activeFilter[0] = res.filterL;
            engine.activeFilter[1] = res.filterR;
            engine.activeGroupBitL = res.groupBitL;
            engine.activeGroupBitR = res.groupBitR;
            engine.activeWorldMask = res.worldMask;
            engine.staticWorldMask = res.staticWorldMask;
            engine.ragdollWorldMask = res.ragdollWorldMask;
            engine.filterReady = true;
            engine.censusPhase = 3;
            engine.lastCensusDoneMs = nowMs;
            engine.censusPasses = 1;
            if (!engine.censusLogged) {
                engine.censusLogged = true;
                const uint64_t fg = engine.census.foreignGroupMask();
                char msg[288]{};
                std::snprintf(msg, sizeof(msg),
                              "Mantis PhysX census ready: statics=%d lights=%d groups=%zu bits=%u/%u mask=%08x%08x ragdoll_excl=%08x%08x foreign=%08x%08x",
                              engine.census.staticCount(), engine.census.lightCount(), engine.census.groupCount(),
                              engine.activeGroupBitL, engine.activeGroupBitR,
                              engine.activeFilter[0][3], engine.activeFilter[0][2],
                              static_cast<uint32_t>(engine.ragdollWorldMask >> 32),
                              static_cast<uint32_t>(engine.ragdollWorldMask & 0xFFFFFFFFULL),
                              static_cast<uint32_t>(fg >> 32), static_cast<uint32_t>(fg & 0xFFFFFFFFULL));
                logInfo(msg);
            }
        } else if (engine.censusRetries < 5) {
            engine.censusRetries++;
            engine.censusPhase = 0;
            engine.censusSteadySinceMs = 0;
            engine.censusRetryAfterMs = nowMs + 2500;
        } else {
            engine.censusPhase = 3;
            engine.filterReady = false;
            logWarn("Mantis PhysX census finished with no usable world groups");
        }
        updateEngineStats();
    }
}

void parkNpcCapsule(uint32_t i) {
    if (engine.npcActor[i] && engine.npcLive[i]) {
        pxActorSetFlag(engine.npcActor[i], PhysXLayout::ActorFlagDisableSimulation, true);
        engine.npcLive[i] = false;
    }
}

void stepNpcCapsules(void* scene, bool allowPeople, uint64_t nowMs) {
    NpcCapsulesData data{};
    const bool readOk = allowPeople && engine.filterReady && npcCapsulesChannel.read(data)
        && (nowMs >= data.stampMs ? nowMs - data.stampMs <= 220 : true);
    const uint32_t n = readOk ? std::min<uint32_t>(data.count, MaxNpcCapsules) : 0;

    if (n > 0 && !ensureMaterial()) {
        for (uint32_t i = 0; i < MaxNpcCapsules; ++i) parkNpcCapsule(i);
        return;
    }

    const uint64_t bitL = 1ULL << engine.activeGroupBitL;
    const uint64_t bitR = 1ULL << engine.activeGroupBitR;

    for (uint32_t i = 0; i < MaxNpcCapsules; ++i) {
        if (i >= n) {
            parkNpcCapsule(i);
            continue;
        }
        const auto& spec = data.caps[i];
        const uint8_t meet = spec.meetMask & 3u;
        if (meet == 0) {
            parkNpcCapsule(i);
            continue;
        }
        PxTransform pose{};
        float half = 0.f;
        const Vec3 aPx = spec.a - engine.activeOrigin;
        const Vec3 bPx = spec.b - engine.activeOrigin;
        if (!computeCapsulePose(aPx, bPx, spec.radius, pose, half)) {
            parkNpcCapsule(i);
            continue;
        }

        // Filtre strictement privé : group = 0, mask = bit(s) des lames autorisées.
        // Aucun mur, objet, ragdoll ou main PhysHands ne touche jamais ces capsules.
        const uint64_t mask = ((meet & 1u) ? bitL : 0ULL) | ((meet & 2u) ? bitR : 0ULL);
        const std::array<uint32_t, 4> filter{
            0u, 0u,
            static_cast<uint32_t>(mask & 0xFFFFFFFFULL),
            static_cast<uint32_t>(mask >> 32)
        };
        PxCapsuleGeometry geom{};
        geom.kind = PhysXLayout::GeomCapsule;
        geom.radius = spec.radius;
        geom.halfHeight = half;

        if (!engine.npcActor[i]) {
            void* a = pxCreateRigidDynamic(physxRoot, &pose);
            if (!a) break;
            pxBodySetFlag(a, PhysXLayout::BodyFlagKinematic, true);
            void* sh = pxCreateSimulationShape(physxRoot, &geom, engine.material);
            if (!sh) {
                pxActorRelease(a);
                break;
            }
            pxShapeSetContactOffset(sh, BladeContactOffsetM);
            pxShapeSetSimFilter(sh, filter);
            if (!pxAttachShape(a, sh)) {
                pxShapeRelease(sh);
                pxActorRelease(a);
                break;
            }
            pxShapeRelease(sh);
            *reinterpret_cast<uintptr_t*>(reinterpret_cast<uint8_t*>(a) + PhysXLayout::ActorUserDataOffset) = ~uintptr_t(0);
            pxSceneAddActor(scene, a);
            engine.npcActor[i] = a;
            engine.npcShape[i] = sh;
            engine.npcLive[i] = true;
            engine.npcRadius[i] = spec.radius;
            engine.npcHalf[i] = half;
            engine.npcFilter[i] = filter;
            if (!engine.npcPoolLogged) {
                engine.npcPoolLogged = true;
                char msg[192]{};
                std::snprintf(msg, sizeof(msg),
                              "Mantis PhysX Phase 2 living-NPC capsules active (count=%u, bits=%u/%u)",
                              n, engine.activeGroupBitL, engine.activeGroupBitR);
                logInfo(msg);
            }
        } else {
            if (std::abs(spec.radius - engine.npcRadius[i]) > 1e-3f || std::abs(half - engine.npcHalf[i]) > 1e-3f) {
                pxShapeSetGeometry(engine.npcShape[i], &geom);
                engine.npcRadius[i] = spec.radius;
                engine.npcHalf[i] = half;
            }
            if (engine.npcFilter[i] != filter) {
                pxShapeSetSimFilter(engine.npcShape[i], filter);
                engine.npcFilter[i] = filter;
                pxSceneResetFiltering(scene, engine.npcActor[i]);
            }
            if (!engine.npcLive[i]) {
                pxActorSetFlag(engine.npcActor[i], PhysXLayout::ActorFlagDisableSimulation, false);
                engine.npcLive[i] = true;
            }
            pxSetGlobalPose(engine.npcActor[i], &pose, true);
        }
    }
}

bool isBodyAlreadyImpaled(void* a) {
    for (int s = 0; s < 2; ++s) {
        for (size_t k = 0; k < MaxImpaleSlots; ++k) {
            if (engine.impale[s][k].active && engine.impale[s][k].body == a) return true;
        }
    }
    return false;
}

void* findImpaleCandidate(void* scene, int side, const PxTransform& bladePose,
                          const ImpaleRequestData& request,
                          uint64_t& outUserData, float& outMass, uint64_t& outBodyGroupBits,
                          bool& outArticulated) {
    const float sc = engine.madeSpec[side].scale;
    const float sx = side == 0 ? 1.f : -1.f;
    const Vec3 axis = qrot(bladePose.q, {sx, 0.f, 0.f});
    const float minAlign = request.proxy != 0 ? .45f : .25f;
    if (dot3(axis, request.worldDir) < minAlign) return nullptr;
    const Vec3 segA = bladePose.p + qrot(bladePose.q, {-.105f * sx * sc, 0.f, 0.f});
    const Vec3 segB = bladePose.p + qrot(bladePose.q, {+.408f * sx * sc, 0.f, 0.f});
    Vec3 preferPx = request.worldPoint - engine.activeOrigin;
    if (request.proxy == 0) {
        // Pour un handoff mort->ragdoll ou un estoc libre, le corps peut tomber de 15-30 cm avant son 1er step ragdoll :
        // recale la référence sur le segment ACTUEL de la lame si l'ancien point est devenu trop éloigné.
        const Vec3 ab = segB - segA;
        const float ab2 = dot3(ab, ab);
        const float t = ab2 > 1e-6f ? std::clamp(dot3(preferPx - segA, ab) / ab2, 0.f, 1.f) : .72f;
        const Vec3 onBlade = segA + ab * t;
        if (len3(preferPx - onBlade) > .14f) {
            preferPx = segA + ab * .72f;
        }
    }

    void* bestActor = nullptr;
    void* bestAggregate = nullptr;
    uint32_t bestAggCount = 0;
    float bestScore = 1e9f;
    uint64_t bestUd = 0;
    float bestMass = 5.f;
    uint64_t bestGroupBits = 0;

    const auto readActorGroups = [&](void* a) -> uint64_t {
        if (!a || isOwnActor(a)) return 0ULL;
        void* shapes[4]{};
        const uint32_t ns = std::min<uint32_t>(4, pxGetShapes(a, shapes, 4));
        uint64_t bits = 0ULL;
        for (uint32_t i = 0; i < ns; ++i) {
            if (!shapes[i] || (pxShapeGetFlags(shapes[i]) & 1u) == 0) continue;
            const auto w = pxShapeGetSimFilter(shapes[i]);
            const uint64_t grp = uint64_t(w[0]) | (uint64_t(w[1]) << 32);
            if (grp == 0 || grp == ~uint64_t(0) || (grp & engine.census.foreignGroupMask()) != 0) continue;
            bits |= grp;
        }
        return bits;
    };

    const auto inspect = [&](void* a, void* aggPtr, uint32_t aggMembers) {
        if (!a || isOwnActor(a) || isBodyAlreadyImpaled(a)) return;
        if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return;
        const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
        if (ud == 0 || ud == ~uint64_t(0)) return;
        // Même disposition proxy/corps que ids_of() dans le port 0.2.7 vérifié.
        const bool traced = request.proxy != 0;
        if (traced && (static_cast<uint32_t>(ud) != request.proxy
                       || ((ud >> 32) & 0xFFFFu) != request.body)) return;
        // Ne jamais lier deux os distincts d'un même cadavre/proxy sur la même lame.
        for (const auto& slot : engine.impale[side]) {
            if (slot.active && static_cast<uint32_t>(slot.savedUserData) == static_cast<uint32_t>(ud)) return;
        }
        const bool isKin = (pxBodyGetFlags(a) & 1u) != 0;
        const float m = pxGetMass(a);
        const PxBounds b = pxActorWorldBounds(a);
        const bool isAggRagdoll = aggPtr && aggMembers >= 4;
        const float maxDist = traced ? .18f : (isAggRagdoll ? .30f : .15f);
        float score = 0.f;
        if (!scoreImpaleCandidate(m, b, isKin, segA, segB, preferPx, maxDist, score)) return;
        // Privilégie un vrai os de ragdoll (dans un agrégat articulé) et les gros os (torse/tête) face aux extrémités.
        if (isAggRagdoll) score -= .055f;
        if (m >= 2.5f && m <= 10.f) score -= .022f;
        if (score >= bestScore) return;
        const uint64_t bodyGroups = readActorGroups(a);
        if (bodyGroups == 0) return;
        const bool met = traced || (aggPtr != nullptr)
            || (bodyGroups & (engine.activeWorldMask | engine.ragdollWorldMask)) != 0;
        if (!met) return;
        bestActor = a;
        bestAggregate = aggPtr;
        bestAggCount = aggMembers;
        bestScore = score;
        bestUd = ud;
        bestMass = m;
        bestGroupBits = bodyGroups;
    };

    const uint32_t aggCount = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
    void* members[64]{};
    for (uint32_t i = 0; i < aggCount; ++i) {
        if (!listedActors[i]) continue;
        const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
        for (uint32_t m = 0; m < n; ++m) inspect(members[m], listedActors[i], n);
    }
    if (!bestActor || request.proxy == 0) {
        const uint32_t dynCount = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
        for (uint32_t i = 0; i < dynCount; ++i) inspect(listedActors[i], nullptr, 0);
    }

    if (bestActor) {
        // Un même ragdoll CP2077 répartit ses os sur plusieurs bits (ex. 0x400 et 0x800 pour le même proxy).
        // Collecte TOUS les bits de groupe de l'agrégat et de tous les os partageant le même proxy.
        const uint32_t bestProxy = static_cast<uint32_t>(bestUd);
        uint32_t proxyBoneCount = 0;
        if (bestAggregate) {
            const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(bestAggregate, members, 64));
            for (uint32_t m = 0; m < n; ++m) {
                bestGroupBits |= readActorGroups(members[m]);
            }
        }
        if (bestProxy != 0) {
            const uint32_t aggCount2 = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
            for (uint32_t i = 0; i < aggCount2; ++i) {
                if (!listedActors[i]) continue;
                const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
                for (uint32_t m = 0; m < n; ++m) {
                    void* a = members[m];
                    if (!a || isOwnActor(a)) continue;
                    if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) continue;
                    const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
                    if (static_cast<uint32_t>(ud) == bestProxy) {
                        proxyBoneCount++;
                        bestGroupBits |= readActorGroups(a);
                    }
                }
            }
            const uint32_t dynCount2 = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
            for (uint32_t i = 0; i < dynCount2; ++i) {
                void* a = listedActors[i];
                if (!a || isOwnActor(a)) continue;
                if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) continue;
                const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
                if (static_cast<uint32_t>(ud) == bestProxy) {
                    proxyBoneCount++;
                    bestGroupBits |= readActorGroups(a);
                }
            }
        }
        outUserData = bestUd;
        outMass = bestMass;
        outBodyGroupBits = bestGroupBits;
        outArticulated = (bestAggCount >= 4) || (proxyBoneCount >= 4);
    }
    return bestActor;
}

void stepImpaleRails(void* scene, float dt, uint64_t nowMs) {
    const float safeDt = std::clamp(dt, .004f, .05f);
    for (int side = 0; side < 2; ++side) {
        void* blade = engine.bladeActor[side];
        const bool bladeLive = blade && engine.simulating[side] && engine.hasMadeSpec[side];
        if (!bladeLive || !d6FactoryFn) {
            releaseBladeImpales(scene, side, "blade_inactive");
            continue;
        }

        // Libère le filtre de pénétration temporaire dès la fin de sa fenêtre.
        if (engine.thrustPierceApplied[side] && nowMs >= engine.thrustPierceUntilMs[side]) {
            engine.thrustPierceUntilMs[side] = 0;
            rebuildAndApplyBladeFilters(scene);
        }

        // 1. Traite les requêtes Lua (`PCOMantisPhysXImpale` / `PCOMantisPhysXUnimpale`).
        ImpaleRequestData req{};
        if (impaleReqChannel[side].read(req) && req.valid && req.seq != engine.handledImpaleSeq[side]) {
            if (req.unimpale) {
                engine.thrustPierceUntilMs[side] = 0;
                releaseBladeImpales(scene, side, "requested");
                engine.handledImpaleSeq[side] = req.seq;
            } else if (nowMs >= req.stampMs ? nowMs - req.stampMs <= 950 : true) {
                // Ouvre une fenêtre de pénétration (280 ms) sur les groupes dynamiques pour laisser la lame
                // traverser la chair du cadavre au lieu de rebondir en surface avant la liaison du joint.
                if (engine.thrustPierceUntilMs[side] < nowMs + 280) {
                    engine.thrustPierceUntilMs[side] = nowMs + 280;
                    if (!engine.thrustPierceApplied[side] && engine.filterReady) {
                        rebuildAndApplyBladeFilters(scene);
                    }
                }
                const int32_t cap = std::clamp(req.maxSlots, 1, static_cast<int32_t>(MaxImpaleSlots));
                int32_t liveNow = 0;
                int freeIdx = -1;
                for (size_t k = 0; k < MaxImpaleSlots; ++k) {
                    if (engine.impale[side][k].active) liveNow++;
                    else if (freeIdx < 0) freeIdx = static_cast<int>(k);
                }
                if (liveNow >= cap || freeIdx < 0) {
                    engine.handledImpaleSeq[side] = req.seq;
                } else {
                    const PxTransform bladePose = pxGetGlobalPose(blade);
                    Vec3 preferPx = req.worldPoint - engine.activeOrigin;
                    uint64_t ud = 0;
                    uint64_t bodyGroupBits = 0;
                    float bodyMass = 5.f;
                    bool articulated = false;
                    void* cand = findImpaleCandidate(scene, side, bladePose, req, ud, bodyMass, bodyGroupBits, articulated);
                    if (cand) {
                        const PxTransform bodyPose = pxGetGlobalPose(cand);
                        if (req.proxy == 0 && len3(preferPx - bodyPose.p) > .16f) {
                            preferPx = bodyPose.p;
                        }
                        PxTransform bladeFrame{}, bodyFrame{};
                        float halfSpan = .256f, initialSlide = 0.f;
                        bool framesOk = buildBladeRailFrames(side, engine.madeSpec[side].scale, bladePose, bodyPose, preferPx,
                                                             bladeFrame, bodyFrame, halfSpan, initialSlide);
                        if (!framesOk && req.proxy == 0 && articulated && finite3(bodyPose.p) && finiteQ(bodyPose.q)) {
                            // Repli handoff vivant->ragdoll : si l'os torse naît à <= 24 cm perpendiculairement
                            // de la lame (ex. overhead_lift_kill), ancre directement son centre sur le rail
                            // (ePROJECT_TO_ACTOR0 l'aligne dès le 1er step PhysX grâce à la grâce 260 ms).
                            Quat bq = bladePose.q;
                            Quat tq = bodyPose.q;
                            if (qnorm(bq) && qnorm(tq)) {
                                const float sc = std::clamp(engine.madeSpec[side].scale, .5f, 2.0f);
                                const float sx = side == 0 ? 1.f : -1.f;
                                const float minX = -.105f * sc;
                                const float maxX = +.408f * sc;
                                halfSpan = .5f * (maxX - minX);
                                bladeFrame.p = {.5f * (minX + maxX) * sx, 0.f, 0.f};
                                bladeFrame.q = side == 0 ? Quat{0.f, 0.f, 0.f, 1.f} : Quat{0.f, 1.f, 0.f, 0.f};
                                const Quat bladeFrameWorldQ = qmul(bq, bladeFrame.q);
                                const Vec3 bladeMidWorld = bladePose.p + qrot(bq, bladeFrame.p);
                                const Vec3 railAxisWorld = norm3(qrot(bladeFrameWorldQ, {1.f, 0.f, 0.f}), {1.f, 0.f, 0.f});
                                const float rawProj = dot3(bodyPose.p - bladeMidWorld, railAxisWorld);
                                const float clampedProj = std::clamp(rawProj, -halfSpan + .025f, halfSpan - .130f);
                                const Vec3 onBlade = bladeMidWorld + railAxisWorld * clampedProj;
                                const float perpGap = len3(bodyPose.p - onBlade);
                                bodyFrame.p = {0.f, 0.f, 0.f};
                                bodyFrame.q = qmul(qconj(tq), bladeFrameWorldQ);
                                initialSlide = clampedProj;
                                framesOk = qnorm(bodyFrame.q) && perpGap <= .24f
                                    && rawProj >= -halfSpan - .08f && rawProj <= halfSpan + .12f;
                            }
                        }
                        if (framesOk) {
                            void* joint = d6FactoryFn(physxRoot, blade, &bladeFrame, cand, &bodyFrame);
                            if (joint) {
                                // Rail prismatique 1-DOF strict (style Blade & Sorcery) : seule la glisse axiale +X
                                // est autorisée ; les translations Y/Z et les 3 rotations (twist/swing) sont VERROUILLÉES.
                                pxD6SetMotion(joint, 0, D6JointLayout::MotionLimited);
                                for (int32_t ax = 1; ax <= 5; ++ax) pxD6SetMotion(joint, ax, D6JointLayout::MotionLocked);
                                bool motionOk = pxD6GetMotion(joint, 0) == D6JointLayout::MotionLimited;
                                for (int32_t ax = 1; ax <= 5 && motionOk; ++ax) {
                                    motionOk = pxD6GetMotion(joint, ax) == D6JointLayout::MotionLocked;
                                }
                                if (motionOk) {
                                    PxJointLinearLimit lim{};
                                    lim.value = halfSpan;
                                    lim.contactDistance = .01f;
                                    pxD6SetLinearLimit(joint, lim);
                                    // Rail Blade & Sorcery : ePROJECT_TO_ACTOR0 maintient TOUJOURS l'os du cadavre/membre
                                    // strictement enfilé sur la lame (impossible qu'il glisse sur le côté ni qu'un cadavre
                                    // de 70 kg cloue le bras du joueur par terre à 90 cm de sa vraie main !).
                                    // invMassScale0 = 0.08/0.12 donne une masse effective ~8 kg à la lame -> vrai poids
                                    // ressenti dans le bras tout en pouvant réellement traîner et soulever le cadavre !
                                    const bool heavyCorpse = articulated || bodyMass >= 3.5f;
                                    pxJointSetFlag(joint, D6JointLayout::ConstraintFlagProjectToActor0, true);
                                    pxJointSetFlag(joint, D6JointLayout::ConstraintFlagProjectToActor1, false);
                                    pxD6SetProjectionLinearTolerance(joint, heavyCorpse ? .012f : .010f);
                                    pxD6SetProjectionAngularTolerance(joint, heavyCorpse ? .06f : .05f);
                                    pxJointSetInvMassScale0(joint, heavyCorpse ? .03f : .12f);
                                    pxJointSetInvInertiaScale0(joint, heavyCorpse ? .04f : .16f);
                                    pxDynWakeUp(cand);
                                    auto& slot = engine.impale[side][freeIdx];
                                    slot.joint = joint;
                                    slot.body = cand;
                                    slot.savedUserData = ud;
                                    // Masque TOUS les groupes non-statiques du cadavre/agrégat (ex. 0x400 | 0x800) pour
                                    // qu'aucun os frère ne repousse la lame hors de la plaie (murs statiques intacts).
                                    slot.suppressedGroupBits = bodyGroupBits & ~engine.staticWorldMask;
                                    slot.bodyMass = bodyMass;
                                    slot.halfSpan = halfSpan;
                                    slot.deepestSolvedSlide = initialSlide;
                                    slot.handRetreat = {};
                                    slot.bladeFrame = bladeFrame;
                                    slot.bodyFrame = bodyFrame;
                                    slot.attachedAtMs = nowMs;
                                    slot.lateralStressSinceMs = 0;
                                    slot.articulated = articulated;
                                    slot.active = true;
                                    engine.thrustPierceUntilMs[side] = 0;
                                    rebuildAndApplyBladeFilters(scene);
                                    engine.handledImpaleSeq[side] = req.seq;
                                    char msg[296]{};
                                    std::snprintf(msg, sizeof(msg),
                                                  "Mantis PhysX D6Joint 1DOF impale bound: side=%s slot=%d mass=%.2fkg art=%d span=%.2fm entry=%.3f proxy=%u body=%u sup=%08x%08x",
                                                  side == 0 ? "L" : "R", freeIdx, bodyMass, articulated ? 1 : 0, halfSpan * 2.f, initialSlide,
                                                  static_cast<uint32_t>(ud), static_cast<uint32_t>((ud >> 32) & 0xFFFFu),
                                                  static_cast<uint32_t>(slot.suppressedGroupBits >> 32),
                                                  static_cast<uint32_t>(slot.suppressedGroupBits & 0xFFFFFFFFULL));
                                    logInfo(msg);
                                } else {
                                    pxJointRelease(joint);
                                }
                            }
                        }
                    }
                }
            } else {
                engine.handledImpaleSeq[side] = req.seq;
                if (req.proxy != 0) {
                    char msg[128]{};
                    std::snprintf(msg, sizeof(msg), "Mantis D6 exact request expired side=%d proxy=%u body=%u",
                                  side, req.proxy, req.body);
                    logInfo(msg);
                }
            }
        }

        // 2. Maintient, amortit (friction chair) et détache proprement les corps/têtes glissant hors pointe.
        const PxTransform bladePose = pxGetGlobalPose(blade);
        const Vec3 bladeVel = pxGetLinVel(blade);
        const Vec3 bladeAng = pxGetAngVel(blade);
        const Vec3 bladeCom = qrot(bladePose.q, engine.madeSpec[side].localCom);
        HandTargetData hand{};
        const bool handFresh = (engine.madeSpec[side].katana ? katanaTargetChannel[side] :
            engine.hybridTargetUsed[side] ? hybridTargetChannel[side] : handTargetChannel[side]).read(hand)
            && finite3(hand.blade3World)
            && finite3(hand.wristWorld) && nowMs >= hand.stampMs && nowMs - hand.stampMs <= 150;
        int32_t activeCount = 0;
        for (size_t k = 0; k < MaxImpaleSlots; ++k) {
            auto& slot = engine.impale[side][k];
            if (!slot.active || !slot.joint) continue;
            void* a0 = nullptr;
            void* a1 = nullptr;
            pxJointGetActors(slot.joint, a0, a1);
            const uint16_t flags = pxJointGetFlags(slot.joint);
            const bool alive = a0 == blade && a1 == slot.body && (flags & 1u) == 0
                && pxJointGetScene(slot.joint) == scene
                && impaledActorAlive(slot.body, slot.savedUserData);
            if (!alive) {
                releaseImpaleSlot(scene, side, k, "joint_or_actor_invalid");
                continue;
            }
            const PxTransform bodyPose = pxGetGlobalPose(slot.body);
            const uint64_t heldMs = nowMs >= slot.attachedAtMs ? nowMs - slot.attachedAtMs : 0;
            float slideFromMid = 0.f, perpDist = 0.f, alignCos = 1.f;
            Vec3 axisWorld{1.f, 0.f, 0.f};
            if (!evaluateImpaleSlide(bladePose, slot.bladeFrame, bodyPose, slot.bodyFrame,
                                     slideFromMid, perpDist, axisWorld, &alignCos)) {
                releaseImpaleSlot(scene, side, k, "rail_separation", slideFromMid, perpDist);
                continue;
            }
            // Grâce de convergence 260 ms : laisse PhysX (ePROJECT_TO_ACTOR0) aligner l'os sur la lame avant
            // d'évaluer une rupture de rail (élimine 100 % des détachements instantanés à held_ms=0 !).
            if (heldMs >= 260 && perpDist > .18f) {
                releaseImpaleSlot(scene, side, k, "rail_separation", slideFromMid, perpDist);
                continue;
            }
            if (heldMs >= 260 && alignCos < .55f) {
                releaseImpaleSlot(scene, side, k, "rail_angle_break", slideFromMid, perpDist);
                continue;
            }
            Vec3 bodyVel = pxGetLinVel(slot.body);
            slot.deepestSolvedSlide = std::min(slot.deepestSolvedSlide, slideFromMid);
            const float handRetreat = handFresh ? slot.handRetreat.update(hand.wristWorld, axisWorld) : 0.f;
            float handSlide = slideFromMid;
            if (handFresh) {
                const PxTransform handBladePose{hand.blade3RotWorld, hand.blade3World - engine.activeOrigin};
                float rawSlide = slideFromMid;
                if (computeRawImpaleSlide(handBladePose, slot.bladeFrame, bodyPose, slot.bodyFrame, rawSlide)) {
                    handSlide = rawSlide;
                }
                // Si le joueur force la main très loin latéralement hors d'un cadavre coincé (> 58 cm pendant > 350 ms),
                // arrachement propre au lieu d'un étirement élastique infini.
                const Vec3 handGap = handBladePose.p - bladePose.p;
                const float handPerp = len3(handGap - axisWorld * dot3(handGap, axisWorld));
                if (heldMs >= 320 && handPerp > .58f) {
                    if (slot.lateralStressSinceMs == 0) slot.lateralStressSinceMs = nowMs;
                    if (nowMs - slot.lateralStressSinceMs >= 350) {
                        releaseImpaleSlot(scene, side, k, "lateral_tear_out", slideFromMid, handPerp, handRetreat);
                        continue;
                    }
                } else {
                    slot.lateralStressSinceMs = 0;
                }
            }
            const bool slidOffTip = handFresh && heldMs >= 160
                && impaleWithdrawn(slideFromMid, handSlide, handRetreat, slot.halfSpan);
            if (slidOffTip) {
                releaseImpaleSlot(scene, side, k, "controller_withdrawal", handSlide, perpDist, handRetreat);
                continue;
            }
            const Vec3 railArm = qrot(bladePose.q, slot.bladeFrame.p) + axisWorld * slideFromMid - bladeCom;
            Vec3 railVel = bladeVel + cross3(bladeAng, railArm);
            if (shouldDetachSlidOffTip(heldMs, slideFromMid, slot.halfSpan,
                                       dot3(bodyVel - railVel, axisWorld), axisWorld.z, handRetreat)) {
                releaseImpaleSlot(scene, side, k, "slid_off_tip", slideFromMid, perpDist, handRetreat);
                continue;
            }
            const bool heavyCorpse = slot.articulated || slot.bodyMass >= 3.5f;
            const float dampingRate = impaleEntryDamping(slideFromMid, slot.halfSpan,
                dot3(railVel - bodyVel, axisWorld), slot.bodyMass);
            Vec3 bladeLinOut = bladeVel;
            bool bodyVelChanged = false;
            if (dampingRate > 0.f && dampImpaleSlide(bladeLinOut, bodyVel, axisWorld, BladeMotor::MassKg,
                                                   slot.bodyMass, dampingRate, safeDt, false, heavyCorpse)) {
                bodyVelChanged = true;
                if (heavyCorpse) {
                    pxSetLinVel(blade, bladeLinOut, true);
                    engine.motor[side].syncGivenLinVel(bladeLinOut);
                }
            }
            // Assistance gravitaire proportionnelle sur cadavre articulé (~70 kg) : lorsque le joueur soulève la lame
            // (main réelle au-dessus de la lame résolue ou lame en montée), allège la gravité sur l'os empalé pour
            // que le torse décolle réellement du sol tandis que les membres pendent naturellement par gravité !
            if (heavyCorpse && handFresh) {
                const float handZ = hand.blade3World.z - engine.activeOrigin.z;
                const float liftPull = handZ - bladePose.p.z;
                if (liftPull > .02f || bladeLinOut.z > .15f) {
                    const float assistAccel = std::clamp(liftPull * 32.f + std::max(0.f, bladeLinOut.z) * 4.0f, 0.f, 9.2f);
                    const float targetZ = std::min(bladeLinOut.z + .7f, 3.6f);
                    if (bodyVel.z < targetZ) {
                        bodyVel.z = std::min(targetZ, bodyVel.z + assistAccel * safeDt);
                        bodyVelChanged = true;
                    }
                }
            }
            if (bodyVelChanged) {
                pxSetLinVel(slot.body, bodyVel, true);
            }
            activeCount++;
        }
        engine.impaleActiveCount[side] = activeCount;
        impaleCountAtomic[side].store(activeCount, std::memory_order_relaxed);
    }
}

// Morceau de cadavre le plus près de la plaie : un vrai ragdoll (au moins quatre corps), libre de bouger.
// `trunkWound` : la plaie est au tronc ou à la tête, un bras resté contre la lame passe après.
void* findCorpseBody(void* scene, const Vec3& pointPx, const Vec3& bonePx, float maxGap, bool trunkWound, uint64_t& outUserData) {
    void* best = nullptr;
    float bestScore = 1e9f;
    const auto usable = [](void* a, uint64_t& ud) {
        if (!a || isOwnActor(a)) return false;
        if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return false;
        ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
        return ud != 0 && ud != ~uint64_t(0) && (pxBodyGetFlags(a) & 1u) == 0;
    };
    const auto inspect = [&](void* a, uint64_t ud) {
        float score = 0.f;
        if (!scoreCorpseBody(pxGetMass(a), pxActorWorldBounds(a), pxGetGlobalPose(a).p, pointPx, bonePx, maxGap, score)) return;
        if (trunkWound && humanLimb(static_cast<uint32_t>((ud >> 32) & 0xFFFFu))) score += .35f;
        if (score >= bestScore) return;
        best = a;
        bestScore = score;
        outUserData = ud;
    };
    uint64_t ud = 0;
    void* members[64]{};
    const uint32_t aggCount = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
    for (uint32_t i = 0; i < aggCount; ++i) {
        if (!listedActors[i]) continue;
        const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
        if (n < 4) continue;
        for (uint32_t m = 0; m < n; ++m) {
            if (usable(members[m], ud)) inspect(members[m], ud);
        }
    }
    if (best) return best;
    // Ragdoll sans agrégat : au moins quatre corps du même proxy.
    const uint32_t dynCount = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
    for (uint32_t i = 0; i < dynCount; ++i) {
        if (!usable(listedActors[i], ud)) continue;
        uint32_t kin = 0;
        uint64_t other = 0;
        const PxBounds b = pxActorWorldBounds(listedActors[i]);
        if (outOfRange(pointPx.x, b.lo[0], b.hi[0]) > maxGap || outOfRange(pointPx.y, b.lo[1], b.hi[1]) > maxGap
            || outOfRange(pointPx.z, b.lo[2], b.hi[2]) > maxGap) continue;
        for (uint32_t k = 0; k < dynCount && kin < 4; ++k) {
            if (usable(listedActors[k], other) && static_cast<uint32_t>(other) == static_cast<uint32_t>(ud)) kin++;
        }
        if (kin >= 4) inspect(listedActors[i], ud);
    }
    return best;
}

bool bindCorpsePin(void* scene, void* body, uint64_t ud) {
    auto& pin = engine.corpsePin;
    PxTransform anchorPose{};
    if (!corpsePinFrames(pxGetGlobalPose(body), pin.want.point - engine.activeOrigin, pin.want.axis, anchorPose, pin.bodyFrame,
                         pin.want.rail, pin.slid)) return false;
    if (!pin.anchor) {
        void* a = pxCreateRigidDynamic(physxRoot, &anchorPose);
        if (!a) return false;
        pxBodySetFlag(a, PhysXLayout::BodyFlagKinematic, true);
        *reinterpret_cast<uintptr_t*>(reinterpret_cast<uint8_t*>(a) + PhysXLayout::ActorUserDataOffset) = ~uintptr_t(0);
        pxSceneAddActor(scene, a);
        pin.anchor = a;
    } else {
        pxSetGlobalPose(pin.anchor, &anchorPose, true);
    }
    pin.origin = engine.activeOrigin;
    const PxTransform centre{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f}};
    void* joint = d6FactoryFn(physxRoot, pin.anchor, &centre, body, &pin.bodyFrame);
    if (!joint) return false;
    // Le corps ne quitte pas la lame et ne bascule pas autour d'elle. Il pend en tournant sur son axe, et y coulisse
    // entre la garde et le mur.
    const bool slides = pin.want.rail.slides();
    bool ok = true;
    for (int32_t ax = 0; ax <= 5; ++ax) {
        const int32_t motion = ax == 3 ? D6JointLayout::MotionFree
            : ax == 0 && slides ? D6JointLayout::MotionLimited : D6JointLayout::MotionLocked;
        pxD6SetMotion(joint, ax, motion);
        ok = ok && pxD6GetMotion(joint, ax) == motion;
    }
    if (!ok) {
        pxJointRelease(joint);
        return false;
    }
    if (slides) {
        PxJointLinearLimit limit{};
        limit.value = pin.want.rail.half();
        limit.contactDistance = .01f;
        pxD6SetLinearLimit(joint, limit);
    }
    pxJointSetFlag(joint, D6JointLayout::ConstraintFlagProjectToActor0, true);
    pxJointSetFlag(joint, D6JointLayout::ConstraintFlagProjectToActor1, false);
    pxD6SetProjectionLinearTolerance(joint, .03f);
    pxD6SetProjectionAngularTolerance(joint, .12f);
    pin.joint = joint;
    pin.body = body;
    pin.savedUserData = ud;
    pin.strained = 0.f;
    pxDynWakeUp(body);
    return true;
}

// Visite tous les corps PhysX des personnages, seuls ou en agrégat : use(acteur, identifiant, cinématique).
template <class Fn>
void eachActorBody(void* scene, Fn&& use) {
    const auto visit = [&](void* a) {
        if (!a || isOwnActor(a) || *reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return;
        const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
        if (ud != 0 && ud != ~uint64_t(0)) use(a, ud, (pxBodyGetFlags(a) & 1u) != 0);
    };
    void* members[64]{};
    const uint32_t aggCount = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
    for (uint32_t i = 0; i < aggCount; ++i) {
        if (!listedActors[i]) continue;
        const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
        for (uint32_t m = 0; m < n; ++m) visit(members[m]);
    }
    const uint32_t count = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
    for (uint32_t i = 0; i < count; ++i) visit(listedActors[i]);
}

// La chair serre la lame : tout le cadavre ralentit le long d'elle. Freiner le seul morceau cloué laisserait le reste le tirer.
void brakeCorpse(void* scene, uint32_t proxy, const Vec3& axis, float change) {
    uint32_t parts = 0;
    const auto slow = [&](void* a) {
        if (!a || isOwnActor(a) || *reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return;
        const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
        if (ud == 0 || ud == ~uint64_t(0) || static_cast<uint32_t>(ud) != proxy || (pxBodyGetFlags(a) & 1u) != 0) return;
        parts++;
        const Vec3 vel = pxGetLinVel(a);
        const float along = dot3(vel, axis), kept = corpseRailBrake(along, change);
        if (kept != along) pxSetLinVel(a, vel + axis * (kept - along), false);
    };
    void* members[64]{};
    const uint32_t aggCount = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
    for (uint32_t i = 0; i < aggCount && parts < 4; ++i) {
        if (!listedActors[i]) continue;
        const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
        for (uint32_t m = 0; m < n; ++m) slow(members[m]);
    }
    if (parts >= 4) return;
    const uint32_t count = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
    for (uint32_t i = 0; i < count; ++i) slow(listedActors[i]);
}

// Il vient de tomber mou au mur : son corps mou n'existe que depuis cet instant, là où l'animation du jeu le tenait.
// En une seule fois, avant le premier pas de physique : couché, il est relevé ; puis tout le corps glisse jusqu'à la lame.
// Relire l'os pour corriger ne marche pas : pendant 0,2 s le jeu mélange l'animation et la physique.
void* catchCorpse(void* scene, uint64_t& outUserData) {
    auto& pin = engine.corpsePin;
    const Vec3 bone = pin.want.bone - engine.activeOrigin, nail = pin.want.point - engine.activeOrigin;
    CorpseRecallRequest back{};
    const bool told = corpseRecallChannel.read(back) && back.seq == pin.seq;
    const Vec3 from = told ? back.from - engine.activeOrigin : bone;
    // Le corps mou le plus récent autour de la plaie : les cadavres déjà à ses pieds ont un numéro plus ancien.
    struct Seen { uint32_t proxy, parts; } seen[24]{};
    uint32_t kinds = 0;
    eachActorBody(scene, [&](void* a, uint64_t ud, bool kinematic) {
        const Vec3 at = pxGetGlobalPose(a).p;
        if (kinematic || (len3(at - bone) > 1.2f && len3(at - from) > 1.2f)) return;
        uint32_t k = 0;
        while (k < kinds && seen[k].proxy != static_cast<uint32_t>(ud)) ++k;
        if (k == kinds) {
            if (kinds == 24) return;
            seen[kinds++] = {static_cast<uint32_t>(ud), 0};
        }
        seen[k].parts++;
    });
    uint32_t proxy = 0;
    for (uint32_t k = 0; k < kinds; ++k) if (seen[k].parts >= 10) proxy = std::max(proxy, seen[k].proxy);
    if (!proxy) return nullptr;

    void* parts[64]{};
    uint64_t ids[64]{};
    Vec3 middles[64]{};
    PxBounds boxes[64]{};
    uint32_t count = 0;
    eachActorBody(scene, [&](void* a, uint64_t ud, bool kinematic) {
        if (kinematic || static_cast<uint32_t>(ud) != proxy || count >= 64 || std::find(parts, parts + count, a) != parts + count) return;
        const PxBounds b = pxActorWorldBounds(a);
        const Vec3 mid{(b.lo[0] + b.hi[0]) * .5f, (b.lo[1] + b.hi[1]) * .5f, (b.lo[2] + b.hi[2]) * .5f};
        if (!finite3(mid)) return;
        boxes[count] = b;
        middles[count] = mid;
        ids[count] = ud;
        parts[count++] = a;
    });
    const CorpseShape shape = CorpseShape::of(middles, count);
    const auto partOf = [](uint64_t ud) { return static_cast<uint32_t>((ud >> 32) & 0xFFFFu); };
    uint32_t trunk = corpsePart(boxes, middles, count, shape, pin.want.lift);
    if (count == HumanCorpseParts) {
        const uint32_t wanted = humanCorpsePart(pin.want.lift);
        for (uint32_t i = 0; i < count; ++i) if (partOf(ids[i]) == wanted) trunk = i;
    }
    if (trunk >= count) return nullptr;
    outUserData = ids[trunk];
    const Vec3 middle = middles[trunk];
    const bool lying = shape.lying();
    CorpseRecall put{middle, middle + corpseSlide(middle, nail, pin.want.axis), {}};
    if (lying) put.turn = corpseUpright(shape.up * -1.f, pin.want.axis, told ? back.turn : Quat{});
    char message[192]{};
    std::snprintf(message, sizeof(message), "Mantis corpse caught proxy=%u parts=%u lying=%d off_cm=%.0f slide_cm=%.0f size=%.2f speed=%.1f wait_ms=%.0f",
                  proxy, count, lying ? 1 : 0, len3(middle - nail) * 100.f, len3(put.to - put.from) * 100.f, shape.scale,
                  len3(pxGetLinVel(parts[trunk])), pin.seeking * 1000.f);
    logInfo(message);
    if (!put.valid()) return nullptr;
    for (uint32_t i = 0; i < count; ++i) {
        PxTransform t = put.apply(pxGetGlobalPose(parts[i]));
        if (!finite3(t.p) || !qnorm(t.q)) continue;
        pxSetGlobalPose(parts[i], &t, true);
        pxSetLinVel(parts[i], {}, true);
        pxSetAngVel(parts[i], {}, true);
    }
    return parts[trunk];
}

void stepCorpsePin(void* scene, float dt) {
    constexpr float SeekFor = 1.60f;     // s : un ennemi qui vient de mourir devient mou une à dix images plus tard
    constexpr float TornGap = .30f;      // m : tiré du clou à la main, ou soufflé par une explosion
    constexpr float TornFor = .30f;      // s
    auto& pin = engine.corpsePin;
    const float step = std::clamp(dt, 0.f, .05f);
    const auto report = [&](CorpsePinCode code, float gap) {
        pin.code = code;
        corpsePinReportChannel.write({pin.seq, code, static_cast<uint32_t>(pin.savedUserData), gap, pin.slid});
    };
    CorpsePinRequest req{};
    if (corpsePinChannel.read(req) && req.valid && req.seq != pin.seq) {
        releaseCorpsePin(scene, req.release ? "withdrawn" : "replaced");
        pin.seq = req.seq;
        pin.want = req;
        pin.seeking = 0.f;
        pin.slid = 0.f;
        report(req.release ? CorpsePinCode::Idle : CorpsePinCode::Seeking, 0.f);
    }
    if (pin.code == CorpsePinCode::Seeking || pin.code == CorpsePinCode::Lost) {
        pin.seeking += step;
        // Corps mis au repos par le jeu : le clou l'attend, dix fois par seconde, au cas où il redeviendrait mou.
        const bool waiting = pin.code == CorpsePinCode::Lost;
        if (waiting && pin.seeking < .10f) return;
        uint64_t ud = 0;
        const bool fresh = pin.want.fresh && !waiting;
        void* body = fresh && d6FactoryFn ? catchCorpse(scene, ud) : nullptr;
        // Son corps mou tarde : un autre cadavre à ses pieds ne doit pas prendre le clou à sa place.
        if (!body && d6FactoryFn && (!fresh || pin.seeking > .60f)) {
            const Vec3 along = pin.want.axis * pin.slid - engine.activeOrigin;
            body = findCorpseBody(scene, pin.want.point + along, pin.want.bone + along, waiting ? .12f : .30f,
                                  pin.want.lift > 0.f, ud);
        }
        if (body && bindCorpsePin(scene, body, ud)) {
            report(CorpsePinCode::Held, 0.f);
            char message[192]{};
            const PxBounds b = pxActorWorldBounds(body);
            std::snprintf(message, sizeof(message), "Mantis corpse nailed mass=%.1fkg proxy=%u body=%u size_cm=%.0fx%.0fx%.0f again=%d wait_ms=%.0f guard_cm=%.0f wall_cm=%.0f",
                          pxGetMass(body), static_cast<uint32_t>(ud), static_cast<uint32_t>((ud >> 32) & 0xFFFFu),
                          (b.hi[0] - b.lo[0]) * 100.f, (b.hi[1] - b.lo[1]) * 100.f, (b.hi[2] - b.lo[2]) * 100.f,
                          waiting ? 1 : 0, pin.seeking * 1000.f, pin.want.rail.guard * 100.f, pin.want.rail.wall * 100.f);
            logInfo(message);
        } else if (waiting) {
            pin.seeking = 0.f;
        } else if (pin.seeking >= SeekFor || !d6FactoryFn) {
            releaseCorpsePin(scene, "no_body");
            report(CorpsePinCode::Missing, 0.f);
            logInfo("Mantis corpse nail found no ragdoll at the wound");
        }
        return;
    }
    if (pin.code != CorpsePinCode::Held) return;
    void* a0 = nullptr;
    void* a1 = nullptr;
    pxJointGetActors(pin.joint, a0, a1);
    if (a0 != pin.anchor || a1 != pin.body || (pxJointGetFlags(pin.joint) & 1u) != 0 || pxJointGetScene(pin.joint) != scene
        || !impaledActorAlive(pin.body, pin.savedUserData)) {
        releaseCorpsePin(scene, "body_left_physics", true);
        pin.seeking = 0.f;
        report(CorpsePinCode::Lost, 0.f);
        return;
    }
    const CorpseRail& rail = pin.want.rail;
    PxTransform anchorPose{qfromUnitXTo(pin.want.axis), pin.want.point + pin.want.axis * rail.mid() - engine.activeOrigin};
    // L'ancre ne bouge que si l'origine de la scène a changé : un corps endormi reste endormi.
    if (len3(engine.activeOrigin - pin.origin) > 1e-4f) {
        pin.origin = engine.activeOrigin;
        pxSetGlobalPose(pin.anchor, &anchorPose, false);
        return;
    }
    const PxTransform bodyPose = pxGetGlobalPose(pin.body);
    const float gap = corpsePinGap(anchorPose, bodyPose, pin.bodyFrame, rail);
    if (rail.slides()) {
        pin.slid = std::clamp(corpsePinSlide(anchorPose, bodyPose, pin.bodyFrame, rail), -rail.guard, rail.wall);
        // Endormi, il n'a pas de vitesse : rien n'est écrit et il reste endormi.
        const float along = dot3(pxGetLinVel(pin.body), pin.want.axis), change = corpseRailSpeed(along, step) - along;
        if (std::abs(change) > 1e-4f) brakeCorpse(scene, static_cast<uint32_t>(pin.savedUserData), pin.want.axis, change);
    }
    if ((pxBodyGetFlags(pin.body) & 1u) != 0 || !(gap > TornGap)) {
        pin.strained = 0.f;
    } else if ((pin.strained += step) >= TornFor) {
        releaseCorpsePin(scene, "torn");
        report(CorpsePinCode::Torn, gap);
        return;
    }
    report(CorpsePinCode::Held, gap);
}

void stepImpulseRequest(void* scene, uint64_t nowMs) {
    ImpulseRequestData req{};
    if (!impulseReqChannel.read(req) || !req.valid || req.seq == engine.handledImpulseSeq) return;
    engine.handledImpulseSeq = req.seq;
    if (nowMs >= req.stampMs && nowMs - req.stampMs > 160) return;
    if (!finite3(req.worldPoint) || !finite3(req.impulse) || !(req.radius > .05f && req.radius <= 1.8f)) return;

    const Vec3 centerPx = req.worldPoint - engine.activeOrigin;
    const Vec3 imp = clampLen3(req.impulse, 14.f);
    const float r2 = req.radius * req.radius;

    void* closest = nullptr;
    float bestDistSq = r2;
    float closestMass = 0.f;
    const auto considerBody = [&](void* a) {
        if (!a || isOwnActor(a) || isBodyAlreadyImpaled(a)) return;
        if (*reinterpret_cast<const uintptr_t*>(a) != physxBase + PhysXLayout::DynamicTableRva) return;
        const uint64_t ud = *reinterpret_cast<const uint64_t*>(reinterpret_cast<const uint8_t*>(a) + PhysXLayout::ActorUserDataOffset);
        if (ud == 0 || ud == ~uint64_t(0)) return;
        if ((pxBodyGetFlags(a) & 1u) != 0) return;
        const float m = pxGetMass(a);
        if (!(m >= .15f && m <= 48.f)) return;
        const PxBounds b = pxActorWorldBounds(a);
        const float dx = outOfRange(centerPx.x, b.lo[0], b.hi[0]);
        const float dy = outOfRange(centerPx.y, b.lo[1], b.hi[1]);
        const float dz = outOfRange(centerPx.z, b.lo[2], b.hi[2]);
        const float d2 = dx * dx + dy * dy + dz * dz;
        if (d2 >= bestDistSq) return;
        closest = a;
        bestDistSq = d2;
        closestMass = m;
    };

    const uint32_t aggCount = pxSceneGetAggregates(scene, listedActors, MaxListedActors);
    void* members[64]{};
    for (uint32_t i = 0; i < aggCount; ++i) {
        if (!listedActors[i]) continue;
        const uint32_t n = std::min<uint32_t>(64, pxAggregateGetActors(listedActors[i], members, 64));
        for (uint32_t m = 0; m < n; ++m) considerBody(members[m]);
    }
    const uint32_t dynCount = pxSceneGetActors(scene, static_cast<uint16_t>(2u), listedActors, MaxListedActors);
    for (uint32_t i = 0; i < dynCount; ++i) considerBody(listedActors[i]);
    if (closest) {
        const float falloff = 1.f - .6f * std::sqrt(bestDistSq) / req.radius;
        const float scale = std::min(.6f, falloff / std::max(1.2f, closestMass));
        pxDynWakeUp(closest);
        pxSetLinVel(closest, pxGetLinVel(closest) + imp * scale, true);
    }
}

void parkBlade(void* scene, int side, uint64_t nowMs) {
    engine.thrustPierceUntilMs[side] = 0;
    engine.thrustPierceApplied[side] = false;
    releaseBladeImpales(scene, side, "parked");
    if (engine.bladeActor[side] && engine.simulating[side]) {
        pxActorSetFlag(engine.bladeActor[side], PhysXLayout::ActorFlagDisableSimulation, true);
        engine.simulating[side] = false;
    }
    engine.lastTouching[side] = false;
    engine.hybridTargetUsed[side] = false;
    engine.motor[side].reset();
    solvedPoseChannel[side].write({false, false, false, {}, {0.f, 0.f, 0.f, 1.f}, nowMs});
}

void stepWorldSimulateBody(void* scene, float dt, float ox, float oy, float oz) {
    const uint64_t nowMs = GetTickCount64();
    if (scene != engine.activeScene) {
        abandonScene(scene, nowMs);
    }
    engine.activeOrigin = {ox, oy, oz};

    if (!probeState.isEnabled()) {
        if (hasLiveActors.load(std::memory_order_relaxed)) {
            destroyAllActors(scene, nowMs);
        }
        return;
    }

    probeState.recordSimulate(scene, dt, true, ox, oy, oz);

    LuaSyncData sync{};
    const bool syncRead = syncChannel.read(sync);
    const bool syncFresh = syncRead && (nowMs >= sync.stampMs ? nowMs - sync.stampMs <= 250 : true);

    stepCensus(scene, sync, syncFresh, nowMs);
    updatePlayerPace(sync, syncFresh, nowMs);
    stepCorpsePin(scene, dt);

    if (!engine.filterReady) {
        for (int s = 0; s < 2; ++s) parkBlade(scene, s, nowMs);
        stepNpcCapsules(scene, false, nowMs);
        updateEngineStats();
        return;
    }

    bool anyBladeActive = false;
    Vec3 bodyPushWant{};
    for (int side = 0; side < 2; ++side) {
        const bool wantSide = syncFresh && sync.playerValid && sync.timeScaleOk && sync.active[side];
        HandTargetData ht{};
        const bool katana = sync.katanaSide == side;
        const bool hybrid = sync.hybridSide == side || katana;
        const bool htRead = (katana ? katanaTargetChannel[side] :
            hybrid ? hybridTargetChannel[side] : handTargetChannel[side]).read(ht);
        const bool htFresh = htRead && (nowMs >= ht.stampMs ? nowMs - ht.stampMs <= 150 : true)
            && finite3(ht.blade3World) && finiteQ(ht.blade3RotWorld);

        if (!wantSide || !htFresh) {
            parkBlade(scene, side, nowMs);
            continue;
        }

        PxTransform targetPose{};
        targetPose.p = ht.blade3World - engine.activeOrigin;
        targetPose.q = ht.blade3RotWorld;
        if (!qnorm(targetPose.q) || !finite3(targetPose.p)) {
            parkBlade(scene, side, nowMs);
            continue;
        }

        const bool createdNow = !engine.bladeActor[side];
        const auto& priorSpec = engine.madeSpec[side];
        const float sc = katana ? ht.deployScale / .643f : ht.deployScale;
        const bool reshape = createdNow || priorSpec.katana != katana || std::abs(priorSpec.scale - sc) >= .02f;
        const auto spec = !reshape ? priorSpec : katana ? buildKatanaCompoundSpec(side, ht.deployScale)
                                                         : buildMantisCompoundSpec(side, ht.deployScale);
        if (!spec.valid || (createdNow && !ensureBladeActor(scene, side, targetPose, spec))) {
            parkBlade(scene, side, nowMs);
            continue;
        }

        anyBladeActive = true;
        // Une transition de profil invalide contacts, rails et vitesse accumulée.
        if (!createdNow && engine.madeSpec[side].katana != katana) parkBlade(scene, side, nowMs);
        if (katana && !engine.hybridTargetUsed[side]) {
            logInfo(side == 0 ? "PhysX katana target side=L" : "PhysX katana target side=R");
        } else if (hybrid && !engine.hybridTargetUsed[side]) {
            logInfo(side == 0 ? "Mantis PhysX hybrid target side=L" : "Mantis PhysX hybrid target side=R");
        }
        engine.hybridTargetUsed[side] = hybrid;
        engine.motionUsed[side] = ht.motion;

        void* a = engine.bladeActor[side];
        const bool wasParked = !engine.simulating[side];
        if (wasParked) {
            updateBladeProfile(side, spec, nowMs);
            pxSetGlobalPose(a, &targetPose, true);
            pxSetLinVel(a, {}, true);
            pxSetAngVel(a, {}, true);
            pxActorSetFlag(a, PhysXLayout::ActorFlagDisableSimulation, false);
            engine.simulating[side] = true;
            engine.lastTouching[side] = false;
            engine.motor[side].reset();
            continue;
        }

        if (createdNow) {
            engine.lastTouching[side] = false;
            continue;
        }

        const PxTransform nowPose = pxGetGlobalPose(a);
        engine.lastGapM[side] = len3(targetPose.p - nowPose.p);
        updateBladeProfile(side, spec, nowMs);
        const Vec3 curLin = pxGetLinVel(a);
        const Vec3 curAng = pxGetAngVel(a);
        const bool carrying = engine.impaleActiveCount[side] > 0;
        BladeMotor::ImpaleDrive impaleDrive{};
        if (carrying) {
            impaleDrive.active = true;
            const float sx = side == 0 ? 1.f : -1.f;
            impaleDrive.railAxis = norm3(qrot(nowPose.q, {sx, 0.f, 0.f}), {1.f, 0.f, 0.f});
            for (size_t k = 0; k < MaxImpaleSlots; ++k) {
                if (engine.impale[side][k].active
                    && (engine.impale[side][k].articulated || engine.impale[side][k].bodyMass >= 3.5f)) {
                    impaleDrive.heavy = true;
                    break;
                }
            }
        }
        const auto cmd = engine.motor[side].computeSteer(
            nowPose, targetPose, curLin, curAng, engine.madeSpec[side].localCom, dt, nowMs, false,
            engine.playerPace, carrying, &engine.madeSpec[side], carrying ? &impaleDrive : nullptr);

        if (cmd.teleport) {
            releaseBladeImpales(scene, side, "resync");
            pxSetGlobalPose(a, &targetPose, true);
            pxSetLinVel(a, {}, true);
            pxSetAngVel(a, {}, true);
            engine.lastTouching[side] = false;
            engine.lastGapM[side] = 0.f;
            engine.wallBlockUntilMs[side] = 0;
        } else {
            pxSetLinVel(a, cmd.linearVel, true);
            pxSetAngVel(a, cmd.angularVel, true);
            engine.lastTouching[side] = cmd.touching;
            if (cmd.newContact) probeState.addContact(side);
            const Vec3 contactN = engine.motor[side].contactNormal();
            bodyPushWant = bodyPushWant + BladeMotor::computeWallBodyPush(
                cmd.touching, carrying, nowPose.p, targetPose.p, contactN);
            const Vec3 blockN = BladeMotor::computeWallBlockNormal(
                cmd.touching, carrying, nowPose.p, targetPose.p, contactN);
            if (len3(blockN) > .5f) {
                engine.wallBlockNormal[side] = blockN;
                engine.wallBlockUntilMs[side] = nowMs + 80;
            } else if (!cmd.touching || carrying) {
                engine.wallBlockUntilMs[side] = 0;
            }
        }
    }

    // Lissage exponentiel (70 ms) de la poussée murale + publication des normales bloquantes pour `climb_bridge.cpp::move`.
    {
        const float safeDt = std::clamp(dt, .004f, .05f);
        const float mag = std::sqrt(bodyPushWant.x * bodyPushWant.x + bodyPushWant.y * bodyPushWant.y);
        if (mag > BladeMotor::BodyPushMaxSpeedMps) {
            const float sc = BladeMotor::BodyPushMaxSpeedMps / mag;
            bodyPushWant.x *= sc;
            bodyPushWant.y *= sc;
        }
        const float w = 1.f - std::exp(-safeDt / .070f);
        engine.bodyPushSmooth.x += (bodyPushWant.x - engine.bodyPushSmooth.x) * w;
        engine.bodyPushSmooth.y += (bodyPushWant.y - engine.bodyPushSmooth.y) * w;
        engine.bodyPushSmooth.z = 0.f;
        BodyPushData pub{};
        pub.stampMs = nowMs;
        for (int s = 0; s < 2; ++s) {
            if (engine.simulating[s] && engine.wallBlockUntilMs[s] != 0 && nowMs < engine.wallBlockUntilMs[s]
                && len3(engine.wallBlockNormal[s]) > .5f) {
                pub.blockNormal[pub.blockCount++] = engine.wallBlockNormal[s];
            }
        }
        const bool activePush = (engine.bodyPushSmooth.x * engine.bodyPushSmooth.x
                                 + engine.bodyPushSmooth.y * engine.bodyPushSmooth.y) > 1e-4f;
        pub.vel = activePush ? engine.bodyPushSmooth : Vec3{};
        pub.valid = activePush || pub.blockCount > 0;
        bodyPushChannel.write(pub);
    }

    // Lot 2 : rail d'empalement/brochette PxD6Joint et impulsions directes sur cadavres/membres.
    stepImpaleRails(scene, dt, nowMs);
    stepImpulseRequest(scene, nowMs);
    // Active/désactive dynamiquement le clash acier-contre-acier entre les deux lames Mantis (avec anti-blocage).
    stepBladeClash(scene, nowMs);
    // Met à jour les capsules cinématiques PNJ vivants avant simulate (uniquement si au moins une lame simule).
    stepNpcCapsules(scene, anyBladeActive, nowMs);
    updateEngineStats();
}

void stepWorldFetchBody(void* scene) {
    if (scene != engine.activeScene) return;
    const uint64_t nowMs = GetTickCount64();
    if (!probeState.isEnabled()) {
        clearPublishedPoses(nowMs);
        return;
    }
    probeState.recordFetch(true);
    for (int side = 0; side < 2; ++side) {
        if (engine.bladeActor[side] && engine.simulating[side]) {
            PxTransform solved = pxGetGlobalPose(engine.bladeActor[side]);
            if (finite3(solved.p) && qnorm(solved.q)) {
                const bool impaling = engine.impaleActiveCount[side] > 0;
                const bool immediateStop = !engine.lastTouching[side]
                    && engine.motor[side].detectStopImmediate(
                        pxGetLinVel(engine.bladeActor[side]), pxGetAngVel(engine.bladeActor[side]), impaling);
                solvedPoseChannel[side].write({
                    true,
                    engine.lastTouching[side] || immediateStop || impaling,
                    impaling,
                    solved.p + engine.activeOrigin,
                    solved.q,
                    nowMs,
                    engine.hybridTargetUsed[side], engine.madeSpec[side].katana, engine.motionUsed[side]
                });
                continue;
            }
        }
        solvedPoseChannel[side].write({false, false, false, {}, {0.f, 0.f, 0.f, 1.f}, nowMs});
    }
}

void stepWorldSimulateSafe(void* scene, float dt, float ox, float oy, float oz) {
    __try {
        stepWorldSimulateBody(scene, dt, ox, oy, oz);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        probeState.setEnabled(false);
        if (!faultLogged.exchange(true, std::memory_order_acq_rel)) {
            logWarn("Mantis PhysX disabled after unexpected SEH exception in simulate step");
        }
    }
}

void stepWorldFetchSafe(void* scene) {
    __try {
        stepWorldFetchBody(scene);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        probeState.setEnabled(false);
        if (!faultLogged.exchange(true, std::memory_order_acq_rel)) {
            logWarn("Mantis PhysX disabled after unexpected SEH exception in fetchResults step");
        }
    }
}

bool matchesPhysXFile(HMODULE module) {
    std::wstring path(32768, L'\0');
    const auto length = GetModuleFileNameW(module, path.data(), static_cast<DWORD>(path.size()));
    if (!length || length >= path.size()) return false;
    path.resize(length);
    const std::filesystem::path file(path);
    if (_wcsicmp(file.filename().c_str(), L"PhysX3_x64.dll") != 0) return false;
    std::ifstream input(file, std::ios::binary | std::ios::ate);
    if (!input) return false;
    const auto size = input.tellg();
    if (size <= 0 || size > 32 * 1024 * 1024) return false;
    std::vector<uint8_t> bytes(static_cast<size_t>(size));
    input.seekg(0);
    if (!input.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()))) return false;
    std::array<uint8_t, 32> digest{};
    const auto status = BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes.data(),
                                   static_cast<ULONG>(bytes.size()), digest.data(), static_cast<ULONG>(digest.size()));
    if (!BCRYPT_SUCCESS(status)) return false;
    for (const auto& known : PhysXLayout::Sha256s) {
        if (digest == known) return true;
    }
    return false;
}

size_t verifiedImageSize(HMODULE module) {
    const auto* base = reinterpret_cast<const uint8_t*>(module);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < 0 || dos->e_lfanew > 4096) return 0;
    const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    if (pe->Signature != IMAGE_NT_SIGNATURE || pe->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64) return 0;
    return pe->OptionalHeader.SizeOfImage;
}

bool swapVtableSlot(uintptr_t slotAddr, uintptr_t expected, uintptr_t replacement) {
    DWORD oldProtect = 0;
    if (!VirtualProtect(reinterpret_cast<void*>(slotAddr), sizeof(uintptr_t), PAGE_READWRITE, &oldProtect)) {
        return false;
    }
    auto* target = reinterpret_cast<volatile LONG64*>(slotAddr);
    const LONG64 prev = InterlockedCompareExchange64(target, static_cast<LONG64>(replacement), static_cast<LONG64>(expected));
    DWORD ignored = 0;
    VirtualProtect(reinterpret_cast<void*>(slotAddr), sizeof(uintptr_t), oldProtect, &ignored);
    return static_cast<uintptr_t>(prev) == expected;
}

__declspec(noinline) void onSimulate(void* scene, float dt, void* completionTask,
                                     void* scratch, uint32_t scratchSize, bool control) {
    if (scene && (probeState.isEnabled() || hasLiveActors.load(std::memory_order_acquire))) {
        float ox = 0.f, oy = 0.f, oz = 0.f;
        if (readWorldOriginSafe(scene, ox, oy, oz)) {
            stepWorldSimulateSafe(scene, dt, ox, oy, oz);
        }
    }
    if (originalSimulate) {
        originalSimulate(scene, dt, completionTask, scratch, scratchSize, control);
    }
}

__declspec(noinline) bool onFetchResults(void* scene, bool block, uint32_t* errorState) {
    const bool done = originalFetch ? originalFetch(scene, block, errorState) : false;
    if (done && scene && (probeState.isEnabled() || hasLiveActors.load(std::memory_order_acquire))) {
        stepWorldFetchSafe(scene);
    }
    return done;
}

void nativeAvailable(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    frame->code++;
    if (out) *out = hooked.load(std::memory_order_acquire);
}

void nativeEnable(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    bool want = false;
    RED4ext::GetParameter(frame, &want);
    frame->code++;
    const bool active = hooked.load(std::memory_order_acquire) && want;
    probeState.setEnabled(active);
    if (out) *out = active;
}

void nativeSync(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    bool leftActive = false;
    bool rightActive = false;
    RED4ext::Vector4 playerAndScale{};
    int32_t hybridSide = -1;
    RED4ext::GetParameter(frame, &leftActive);
    RED4ext::GetParameter(frame, &rightActive);
    RED4ext::GetParameter(frame, &playerAndScale);
    RED4ext::GetParameter(frame, &hybridSide);
    frame->code++;
    const bool ready = hooked.load(std::memory_order_acquire);
    if (ready) {
        LuaSyncData data{};
        data.active[0] = leftActive;
        data.active[1] = rightActive;
        if (hybridSide >= 0 && hybridSide <= 1 && data.active[hybridSide]) data.hybridSide = hybridSide;
        // 0/1 désignent toujours le bras hybride seul. 2/3 désignent la main
        // du katana, l'autre côté ne peut être simulé que par le bras hybride.
        if (hybridSide == 2 || hybridSide == 3) {
            data.katanaSide = hybridSide - 2;
            if (data.active[1-data.katanaSide]) data.hybridSide = 1-data.katanaSide;
        }
        data.playerPos = {playerAndScale.X, playerAndScale.Y, playerAndScale.Z};
        data.playerValid = playerAndScale.W > 0.f && finite3(data.playerPos);
        data.timeScaleOk = playerAndScale.W >= .95f;
        data.stampMs = GetTickCount64();
        syncChannel.write(data);
    }
    if (out) *out = ready;
}

// PCOMantisPhysXPeople(array:Vector4 capsules) -> Int32
// 2 Vector4 par capsule : [2k] = (ax, ay, az, radius), [2k+1] = (bx, by, bz, meetMask 1|2|3).
void nativePeople(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    RED4ext::DynArray<RED4ext::Vector4> rows;
    RED4ext::GetParameter(frame, &rows);
    frame->code++;
    int32_t accepted = 0;
    if (hooked.load(std::memory_order_acquire)) {
        NpcCapsulesData data{};
        const uint32_t pairs = std::min<uint32_t>(rows.Size() / 2u, MaxNpcCapsules);
        uint32_t dst = 0;
        for (uint32_t i = 0; i < pairs; ++i) {
            const auto& a = rows[i * 2u];
            const auto& b = rows[i * 2u + 1u];
            const uint8_t mask = static_cast<uint8_t>(std::clamp(static_cast<int>(std::lround(b.W)), 0, 3));
            const Vec3 va{a.X, a.Y, a.Z};
            const Vec3 vb{b.X, b.Y, b.Z};
            if (mask != 0 && finite3(va) && finite3(vb) && std::isfinite(a.W) && a.W >= .015f && a.W <= .45f) {
                data.caps[dst++] = {va, vb, a.W, mask};
            }
        }
        data.count = dst;
        data.stampMs = GetTickCount64();
        npcCapsulesChannel.write(data);
        accepted = static_cast<int32_t>(dst);
    }
    if (out) *out = accepted;
}

void nativeStats(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::DynArray<RED4ext::Vector4>* out, int64_t) {
    frame->code++;
    if (!out) return;
    out->Clear();
    const auto s = probeState.read();
    out->EmplaceBack(static_cast<float>(s.simSteps), static_cast<float>(s.fetchSteps),
                     s.worldSceneValid ? 1.f : 0.f, s.enabled ? 1.f : 0.f);
    out->EmplaceBack(s.originX, s.originY, s.originZ, s.lastDt);
    out->EmplaceBack(static_cast<float>(s.worldSceneChanges), hooked.load(std::memory_order_acquire) ? 1.f : 0.f,
                     s.censusReady ? 1.f : 0.f, static_cast<float>(s.activeActors));
    out->EmplaceBack(static_cast<float>(s.contactsL), static_cast<float>(s.contactsR),
                     static_cast<float>(s.filterGroupBit), static_cast<float>(s.censusStatics));
    out->EmplaceBack(static_cast<float>(s.activeNpcCapsules), static_cast<float>(s.filterGroupBitR),
                     static_cast<float>(s.censusPasses), static_cast<float>(s.worldMaskLow & 0xFFFFFFu));
    out->EmplaceBack(s.feedbackOffL, s.feedbackOffR, s.feedbackAngL, s.feedbackAngR);
}

// PCOMantisPhysXImpale(Int32 side, Vector4 worldPoint, Vector4 worldDir, Int32 maxSlots, Int32 proxy, Int32 body) -> Int32
void nativeImpale(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    int32_t side = -1;
    RED4ext::Vector4 worldPoint{};
    RED4ext::Vector4 worldDir{};
    int32_t maxSlots = 1;
    int32_t proxy = 0, body = 0;
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &worldPoint);
    RED4ext::GetParameter(frame, &worldDir);
    RED4ext::GetParameter(frame, &maxSlots);
    RED4ext::GetParameter(frame, &proxy);
    RED4ext::GetParameter(frame, &body);
    frame->code++;
    int32_t count = 0;
    if (hooked.load(std::memory_order_acquire) && d6FactoryFn && (side == 0 || side == 1)) {
        const Vec3 pt{worldPoint.X, worldPoint.Y, worldPoint.Z};
        const Vec3 dir{worldDir.X, worldDir.Y, worldDir.Z};
        if (finite3(pt) && finite3(dir) && proxy >= 0 && body >= 0 && body <= 0xFFFF) {
            ImpaleRequestData req{};
            req.seq = impaleSeqGen.fetch_add(1, std::memory_order_relaxed) + 1;
            req.side = side;
            req.worldPoint = pt;
            req.worldDir = norm3(dir, {0.f, 1.f, 0.f});
            req.maxSlots = std::clamp(maxSlots, 1, static_cast<int32_t>(MaxImpaleSlots));
            req.proxy = static_cast<uint32_t>(proxy);
            req.body = static_cast<uint32_t>(body);
            req.stampMs = GetTickCount64();
            req.unimpale = false;
            req.valid = true;
            impaleReqChannel[side].write(req);
        }
        count = impaleCountAtomic[side].load(std::memory_order_relaxed);
    }
    if (out) *out = count;
}

// PCOMantisPhysXUnimpale(Int32 side) -> Bool (side = 0 gauche, 1 droite, -1 deux lames)
void nativeUnimpale(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side = -1;
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    bool accepted = false;
    if (hooked.load(std::memory_order_acquire)) {
        const auto send = [](int s) {
            ImpaleRequestData req{};
            req.seq = impaleSeqGen.fetch_add(1, std::memory_order_relaxed) + 1;
            req.side = s;
            req.stampMs = GetTickCount64();
            req.unimpale = true;
            req.valid = true;
            impaleReqChannel[s].write(req);
        };
        if (side == 0 || side == 1) {
            send(side);
            accepted = true;
        } else if (side < 0) {
            send(0);
            send(1);
            accepted = true;
        }
    }
    if (out) *out = accepted;
}

// PCOMantisPhysXImpaleCount(Int32 side) -> Int32
void nativeImpaleCount(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    int32_t side = -1;
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    int32_t count = 0;
    if (side == 0 || side == 1) count = impaleCountAtomic[side].load(std::memory_order_relaxed);
    else if (side < 0) count = impaleCountAtomic[0].load(std::memory_order_relaxed) + impaleCountAtomic[1].load(std::memory_order_relaxed);
    if (out) *out = count;
}

// PCOMantisCorpsePin(Int32 mode, Vector4 point, Vector4 axis, Vector4 bone) -> Vector4(code, proxy, écart, 0)
// mode : 1 cloue le cadavre traversé à ce point du monde, 0 retire le clou, 2 lit l'état. Code -1 : indisponible.
// mode 3, pendant la recherche : point = os de la plaie maintenant, bone = le même avant la mort, axis = (i, j, k) de la
// rotation de l'un à l'autre (partie réelle positive). Sert à relever un corps que le jeu a déjà couché. Rend aussi l'état.
// mode 4 : comme 1, pour un ennemi qui vient de tomber mou au mur ; bone = os de la plaie juste avant.
// point.W : hauteur de la zone plantée au-dessus du centre du corps, entre 0 et 1 ; 1 pour un membre.
// axis.W et bone.W : course du corps le long de la lame vers la garde et vers le mur, en m. Le dernier nombre rendu est la
// place du corps sur cette course, depuis la plaie (négative vers la garde).
void nativeCorpsePin(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    int32_t mode = 2;
    RED4ext::Vector4 point{}, axis{}, bone{};
    RED4ext::GetParameter(frame, &mode);
    RED4ext::GetParameter(frame, &point);
    RED4ext::GetParameter(frame, &axis);
    RED4ext::GetParameter(frame, &bone);
    frame->code++;
    RED4ext::Vector4 result{-1.f, 0.f, 0.f, 0.f};
    if (hooked.load(std::memory_order_acquire) && d6FactoryFn && probeState.isEnabled()) {
        result.X = static_cast<float>(CorpsePinCode::Seeking);
        if (mode == 0 || mode == 1 || mode == 4) {
            CorpsePinRequest req{};
            req.point = {point.X, point.Y, point.Z};
            req.axis = norm3({axis.X, axis.Y, axis.Z}, {0.f, 0.f, 0.f});
            req.bone = {bone.X, bone.Y, bone.Z};
            req.release = mode == 0;
            req.fresh = mode == 4;
            if (point.W > .01f && point.W < 1.f) req.lift = point.W;
            req.rail = {axis.W, bone.W};
            req.valid = req.release || (finite3(req.point) && finite3(req.bone) && len3(req.axis) > .5f);
            if (req.valid) {
                req.seq = corpsePinSeqGen.fetch_add(1, std::memory_order_relaxed) + 1;
                corpsePinChannel.write(req);
            } else {
                result.X = -1.f;
            }
        } else {
            if (mode == 3) {
                const float r2 = 1.f - axis.X * axis.X - axis.Y * axis.Y - axis.Z * axis.Z;
                CorpseRecallRequest req{corpsePinSeqGen.load(std::memory_order_relaxed), {point.X, point.Y, point.Z},
                                        {bone.X, bone.Y, bone.Z}, {axis.X, axis.Y, axis.Z, std::sqrt(std::max(0.f, r2))}, GetTickCount64()};
                if (std::isfinite(r2) && r2 > -.01f && CorpseRecall{req.from, req.to, req.turn}.valid()) corpseRecallChannel.write(req);
            }
            CorpsePinReport now{};
            if (corpsePinReportChannel.read(now) && now.seq == corpsePinSeqGen.load(std::memory_order_relaxed)) {
                result = {static_cast<float>(now.code), static_cast<float>(now.proxy), now.gap, now.slid};
            }
        }
    }
    if (out) *out = result;
}

// PCOMantisPhysXImpulse(Vector4 worldPoint, Vector4 impulse, Float radius) -> Bool
void nativeImpulse(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    RED4ext::Vector4 worldPoint{};
    RED4ext::Vector4 impulse{};
    float radius = .45f;
    RED4ext::GetParameter(frame, &worldPoint);
    RED4ext::GetParameter(frame, &impulse);
    RED4ext::GetParameter(frame, &radius);
    frame->code++;
    bool ok = false;
    if (hooked.load(std::memory_order_acquire)) {
        const Vec3 pt{worldPoint.X, worldPoint.Y, worldPoint.Z};
        const Vec3 imp{impulse.X, impulse.Y, impulse.Z};
        if (finite3(pt) && finite3(imp) && std::isfinite(radius) && radius > .05f) {
            ImpulseRequestData req{};
            req.seq = impulseSeqGen.fetch_add(1, std::memory_order_relaxed) + 1;
            req.worldPoint = pt;
            req.impulse = clampLen3(imp, 14.f);
            req.radius = std::clamp(radius, .10f, 1.5f);
            req.stampMs = GetTickCount64();
            req.valid = true;
            impulseReqChannel.write(req);
            ok = true;
        }
    }
    if (out) *out = ok;
}

// Le bras hybride est calculé par Lua avec les slots du joueur, sans passage par le FK des deux Mantis.
void nativeHybridRig(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side = -1;
    RED4ext::Vector4 wrist{}, blade{}, rotation{};
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &wrist);
    RED4ext::GetParameter(frame, &blade);
    RED4ext::GetParameter(frame, &rotation);
    frame->code++;

    const Vec3 w{wrist.X, wrist.Y, wrist.Z};
    const Vec3 p{blade.X, blade.Y, blade.Z};
    Quat q{rotation.X, rotation.Y, rotation.Z, rotation.W};
    const bool ready = hooked.load(std::memory_order_acquire) && side >= 0 && side < 2
        && finite3(w) && finite3(p) && len3(p - w) < .75f && qnorm(q);
    if (ready) hybridTargetChannel[side].write({p, q, w, 1.f, GetTickCount64()});
    if (out) *out = ready;
}

void nativeKatanaRig(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side = -1;
    RED4ext::Vector4 wrist{}, anchor{}, rot{};
    float length = 0.f;
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &wrist);
    RED4ext::GetParameter(frame, &anchor);
    RED4ext::GetParameter(frame, &rot);
    RED4ext::GetParameter(frame, &length);
    frame->code++;
    const Vec3 w{wrist.X, wrist.Y, wrist.Z}, p{anchor.X, anchor.Y, anchor.Z};
    Quat q{rot.X, rot.Y, rot.Z, rot.W};
    const bool ready = hooked.load(std::memory_order_acquire) && buildKatanaCompoundSpec(side, length).valid
        && finite3(w) && finite3(p) && len3(p - w) < .90f && qnorm(q);
    if (ready) katanaTargetChannel[side].write({p, q, w, length, GetTickCount64()});
    if (out) *out = ready;
}

template<bool Katana>
void nativeExternalPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame,
                      RED4ext::DynArray<RED4ext::Vector4>* out, int64_t) {
    int32_t side = -1;
    RED4ext::GetParameter(frame, &side);
    frame->code++;
    if (!out) return;
    out->Clear();

    LuaSyncData sync{};
    SolvedPoseData solved{};
    const auto now = GetTickCount64();
    if (side < 0 || side > 1 || !syncChannel.read(sync) || (Katana ? sync.katanaSide : sync.hybridSide) != side
        || !sync.active[side] || now < sync.stampMs || now - sync.stampMs > 150
        || !solvedPoseChannel[side].read(solved) || !solved.hybrid || solved.katana != Katana || !solved.active || !solved.touching
        || now < solved.stampMs || now - solved.stampMs > 100) return;
    const auto& p = solved.blade3World;
    const auto& q = solved.blade3RotWorld;
    out->EmplaceBack(p.x, p.y, p.z, 1.f);
    out->EmplaceBack(q.x, q.y, q.z, q.w);
}

bool verifiedExePe(HMODULE exe, size_t& outImageSize, uint32_t& outTimeStamp) {
    if (!exe) return false;
    const auto* base = reinterpret_cast<const uint8_t*>(exe);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < 0 || dos->e_lfanew > 4096) return false;
    const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    if (pe->Signature != IMAGE_NT_SIGNATURE || pe->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64) return false;
    outImageSize = pe->OptionalHeader.SizeOfImage;
    outTimeStamp = pe->FileHeader.TimeDateStamp;
    return true;
}

}

void publishForearmCalibration(int32_t side, const Vec3& shoulderModel, const Vec3& forearmModel,
                               const Vec3& blade2PosModel, const Vec3& blade3PosModel,
                               const Vec3& blade5PosModel, const Quat& blade3RotModel,
                               float deployScale, bool fullyOpen, uint64_t nowMs) {
    if (side < 0 || side > 1 || !hooked.load(std::memory_order_acquire) || !finite3(forearmModel)) return;
    ForearmRigData cur{};
    forearmRigChannel[side].read(cur);
    const uint64_t endMs = lastFeedbackEndMs[side].load(std::memory_order_relaxed);
    const bool calmAfterContact = !feedbackActive[side].load(std::memory_order_relaxed)
        && (endMs == 0 || (nowMs >= endMs && nowMs - endMs >= RecalibrateCalmMs));
    if (fullyOpen && calmAfterContact) {
        RawHandModelData raw{};
        const bool rawFresh = rawHandModelChannel[side].read(raw) && raw.valid
            && (nowMs >= raw.stampMs ? nowMs - raw.stampMs <= 120 : true);
        if (rawFresh && (raw.freeOfPhysHands || !cur.rig.calibrated)) {
            ForearmBladeRig calibrated = cur.rig;
            if (calibrateForearmBladeRig(side, shoulderModel, forearmModel, raw.wristModel, raw.handRotModel,
                                         blade3PosModel, blade3RotModel, deployScale, calibrated)) {
                static std::atomic<bool> diagLogged[2]{false, false};
                if (!diagLogged[side].exchange(true, std::memory_order_relaxed)) {
                    Vec3 predB3{};
                    Quat predQ{}, predM{};
                    computeRawBlade3Model(side, calibrated, raw.wristModel, raw.handRotModel, predB3, predQ, predM);
                    const Quat invB3 = qconj(blade3RotModel);
                    const Vec3 b2Local = qrot(invB3, blade2PosModel - blade3PosModel);
                    const Vec3 b5Local = qrot(invB3, blade5PosModel - blade3PosModel);
                    const Vec3 errPos = predB3 - blade3PosModel;
                    const float errAngDeg = qAngleRad(qmul(predQ, invB3)) * (180.f / 3.14159265f);
                    const float biasDeg = qAngleRad(calibrated.mountBias) * (180.f / 3.14159265f);
                    char msg[360]{};
                    std::snprintf(msg, sizeof(msg),
                        "Mantis PhysX geom audit side=%s freePH=%d hasSh=%d l1=%.3f l2=%.3f scale=%.3f off=(%.3f,%.3f,%.3f) bias=%.2fdeg predErr=%.1fmm/%.2fdeg b2L=(%.3f,%.3f,%.3f) b5L=(%.3f,%.3f,%.3f)",
                        side == 0 ? "L" : "R", raw.freeOfPhysHands ? 1 : 0, calibrated.hasShoulder ? 1 : 0,
                        finite3(shoulderModel) ? len3(forearmModel - shoulderModel) : -1.f,
                        len3(raw.wristModel - forearmModel), deployScale,
                        calibrated.wristOffsetInMount.x, calibrated.wristOffsetInMount.y, calibrated.wristOffsetInMount.z,
                        biasDeg, len3(errPos) * 1000.f, errAngDeg,
                        b2Local.x, b2Local.y, b2Local.z, b5Local.x, b5Local.y, b5Local.z);
                    logInfo(msg);
                }
                forearmRigChannel[side].write({calibrated, nowMs});
                return;
            }
        }
        // En air libre pour notre lame (même si PhysHands décale temporairement la paume), garde toujours
        // le coude et l'épaule à jour pour que l'avant-bras ne se fige jamais en plein mouvement.
        if (cur.rig.calibrated) {
            cur.rig.forearmModel = forearmModel;
            if (finite3(shoulderModel)) cur.rig.shoulderModel = shoulderModel;
            cur.stampMs = nowMs;
            forearmRigChannel[side].write(cur);
            return;
        }
    }
    // Pendant un contact actif de notre lame, ne jamais réinjecter le coude déplacé par le VRIK :
    // seule l'épaule fixe (`shoulderModel`, intouchée par VRIK_SolveArm) est rafraîchie afin de
    // reconstruire le coude brut analytiquement sans aucune boucle de rétroaction oscillante.
    if (cur.rig.calibrated && finite3(shoulderModel)) {
        cur.rig.shoulderModel = shoulderModel;
        cur.stampMs = nowMs;
        forearmRigChannel[side].write(cur);
    }
}

ArmSample readArmSample(int32_t side, uint64_t nowMs) {
    ForearmRigData data{};
    RawHandModelData raw{};
    ArmSample sample{};
    if (side >= 0 && side < 2 && forearmRigChannel[side].read(data)
        && (nowMs <= data.stampMs || nowMs-data.stampMs <= 120)
        && rawHandModelChannel[side].read(raw) && raw.valid
        && sampleArm(side,data.rig,raw.wristModel,raw.handRotModel,raw.stampMs,sample)) return sample;
    return {};
}

void publishArticulation(int32_t side, Articulation value, uint64_t nowMs) {
    motionChannel[side].write({value,nowMs});
}

float armExtension(int32_t side, const Vec3& rawWristModel, uint64_t nowMs) {
    ForearmRigData data{};
    if (side < 0 || side > 1 || !forearmRigChannel[side].read(data)
        || data.stampMs > nowMs || nowMs - data.stampMs > 120) return 0.f;
    const auto& rig = data.rig;
    if (!rig.calibrated || !rig.hasShoulder) return 0.f;
    const float span = rig.upperArmLen + rig.foreArmLen;
    const float reach = len3(rawWristModel - rig.shoulderModel);
    return span > .15f && std::isfinite(reach) ? reach / span : 0.f;
}

void publishHandTargetModel(int32_t side, const Vec3& rawWristModel, const Quat& rawHandRotModel,
                            const Vec3& bodyOriginWorld, const Quat& bodyRotWorld,
                            bool freeOfPhysHands, uint64_t nowMs) {
    if (side < 0 || side > 1 || !hooked.load(std::memory_order_acquire)) return;
    Quat hRot = rawHandRotModel;
    Quat bRot = bodyRotWorld;
    if (!finite3(rawWristModel) || !qnorm(hRot) || !finite3(bodyOriginWorld) || !qnorm(bRot)) return;

    rawHandModelChannel[side].write({rawWristModel, hRot, nowMs, freeOfPhysHands, true});

    ForearmRigData rigData{};
    if (!forearmRigChannel[side].read(rigData) || !rigData.rig.calibrated) {
        std::scoped_lock guard(vrikMutex[side]);
        vrikEvalValid[side] = false;
        return;
    }

    Vec3 blade3PosModel{};
    Quat blade3RotModel{};
    Quat rawMountModel{};
    if (!computeRawBlade3Model(side, rigData.rig, rawWristModel, hRot, blade3PosModel, blade3RotModel, rawMountModel)) {
        std::scoped_lock guard(vrikMutex[side]);
        vrikEvalValid[side] = false;
        return;
    }

    TimedArticulation motion{};
    if (!motionChannel[side].read(motion) || (nowMs > motion.stamp && nowMs-motion.stamp > 120)) motion = {};
    motion.value.transform(side,rigData.rig.deployScale,blade3PosModel,blade3RotModel);
    const Vec3 blade3World = bodyOriginWorld + qrot(bRot, blade3PosModel);
    const Vec3 wristWorld = bodyOriginWorld + qrot(bRot, rawWristModel);
    Quat blade3RotWorld = qmul(bRot, blade3RotModel);
    if (!finite3(blade3World) || !qnorm(blade3RotWorld)) {
        std::scoped_lock guard(vrikMutex[side]);
        vrikEvalValid[side] = false;
        return;
    }

    {
        std::scoped_lock guard(vrikMutex[side]);
        vrikRigCache[side] = rigData.rig;
        vrikRawMountCache[side] = rawMountModel;
        vrikEvalValid[side] = true;
    }
    handTargetChannel[side].write({blade3World, blade3RotWorld, wristWorld, rigData.rig.deployScale, nowMs, motion.value});
}

bool isFeedbackActive(int32_t side) {
    return (side == 0 || side == 1) && feedbackActive[side].load(std::memory_order_relaxed);
}

bool isImpaling(int32_t side) {
    return (side == 0 || side == 1) && impaleCountAtomic[side].load(std::memory_order_relaxed) > 0;
}

bool readBodyPushWorld(uint64_t nowMs, Vec3& outVelWorld,
                       Vec3* outBlockNormals, int* outBlockCount) {
    outVelWorld = {};
    if (outBlockCount) *outBlockCount = 0;
    if (!hooked.load(std::memory_order_acquire) || !probeState.isEnabled()) return false;
    BodyPushData push{};
    if (!bodyPushChannel.read(push) || !push.valid) return false;
    if (nowMs >= push.stampMs && nowMs - push.stampMs > 120) return false;
    if (!finite3(push.vel)) return false;
    outVelWorld = {push.vel.x, push.vel.y, 0.f};
    int count = 0;
    if (outBlockNormals && outBlockCount) {
        const uint8_t n = std::min<uint8_t>(push.blockCount, 2);
        for (uint8_t i = 0; i < n; ++i) {
            if (finite3(push.blockNormal[i]) && len3(push.blockNormal[i]) > .5f) {
                outBlockNormals[count++] = push.blockNormal[i];
            }
        }
        *outBlockCount = count;
    }
    return (outVelWorld.x * outVelWorld.x + outVelWorld.y * outVelWorld.y) > 1e-4f || count > 0;
}

bool applyHandFeedbackModel(int32_t side, const Vec3& rawWristModel, const Quat& rawHandRotModel,
                            const Vec3& bodyOriginWorld, const Quat& bodyRotWorld, uint64_t nowMs,
                            Vec3& outWristModel, Quat& outHandRotModel) {
    if (side < 0 || side > 1 || !hooked.load(std::memory_order_acquire)) return false;
    Quat hRot = rawHandRotModel;
    Quat bRot = bodyRotWorld;
    if (!finite3(rawWristModel) || !qnorm(hRot) || !finite3(bodyOriginWorld) || !qnorm(bRot)) return false;

    std::scoped_lock guard(vrikMutex[side]);

    SolvedPoseData solved{};
    const bool readOk = solvedPoseChannel[side].read(solved);
    const bool live = readOk && !solved.hybrid && vrikEvalValid[side] && probeState.isEnabled() && solved.active
        && (nowMs >= solved.stampMs ? nowMs - solved.stampMs <= 120 : true);

    const bool impaling = live && solved.impaling;
    const Quat invBody = qconj(bRot);

    Vec3 solvedWristModel = rawWristModel;
    Quat solvedHandRotModel = hRot;
    bool touching = false;
    if (live && solved.touching && finite3(solved.blade3World) && finiteQ(solved.blade3RotWorld)) {
        Vec3 solvedB3Model = qrot(invBody, solved.blade3World - bodyOriginWorld);
        Quat solvedB3RotModel = qmul(invBody, solved.blade3RotWorld);
        // The returned contact can be older than the current hand target.
        solved.motion.transform(side,vrikRigCache[side].deployScale,solvedB3Model,solvedB3RotModel,true);
        if (qnorm(solvedB3RotModel)
            && computeWristFromBlade3Model(side, vrikRigCache[side], solvedB3Model, solvedB3RotModel,
                                           vrikRawMountCache[side], hRot, solvedWristModel, solvedHandRotModel,
                                           impaling, impaling ? 1.f : .80f)) {
            touching = true;
        }
    }

    const double qpcNow = nowSecondsQpc();
    const float qpcDt = vrikLastQpcSec[side] > 0.0
        ? static_cast<float>(std::clamp(qpcNow - vrikLastQpcSec[side], 0.0, 0.05))
        : .011f;
    if (vrikLastQpcSec[side] <= 0.0 || qpcNow - vrikLastQpcSec[side] >= 0.004) {
        vrikLastQpcSec[side] = qpcNow;
    }

    const Vec3* shoulderPtr = vrikRigCache[side].hasShoulder ? &vrikRigCache[side].shoulderModel : nullptr;
    const bool applied = vrikFilter[side].computeVrikFeedback(
        live, touching, rawWristModel, hRot,
        solvedWristModel, solvedHandRotModel, nowMs,
        outWristModel, outHandRotModel, impaling, qpcDt, shoulderPtr);
    const bool prevActive = feedbackActive[side].exchange(applied, std::memory_order_relaxed);
    if (prevActive && !applied) {
        lastFeedbackEndMs[side].store(nowMs, std::memory_order_relaxed);
    }
    if (applied) {
        if (!finite3(outWristModel) || !qnorm(outHandRotModel)) return false;
        const float offM = len3(outWristModel - rawWristModel);
        Quat dq = qmul(outHandRotModel, qconj(hRot));
        qnorm(dq);
        const float angDeg = qAngleRad(dq) * (180.f / 3.14159265f);
        probeState.recordFeedback(side, offM, angDeg);
    } else {
        probeState.recordFeedback(side, 0.f, 0.f);
    }
    return applied;
}

bool connect(PluginHandle plugin, const Sdk* sdk) {
    if (hooked.load(std::memory_order_acquire)) return true;
    ownerPlugin = plugin;
    services = sdk;
    if (!sdk || !sdk->logger) return false;
    const HMODULE mod = GetModuleHandleW(L"PhysX3_x64.dll");
    if (!mod) return false;
    if (attempted.exchange(true, std::memory_order_acq_rel)) return hooked.load(std::memory_order_acquire);
    if (!matchesPhysXFile(mod)) {
        sdk->logger->Warn(plugin, "Mantis PhysX skipped: PhysX3_x64.dll SHA-256 does not match verified 3.4.2.0");
        return false;
    }
    const size_t imgSize = verifiedImageSize(mod);
    const auto base = reinterpret_cast<uintptr_t>(mod);
    if (!verifyVtableSlots(base, imgSize) || !GetProcAddress(mod, "PxGetPhysics")) {
        sdk->logger->Warn(plugin, "Mantis PhysX skipped: PhysX3_x64.dll 49-slot vtable or PxGetPhysics check failed");
        return false;
    }
    void* physicsPtr = *reinterpret_cast<void* const*>(base + PhysXLayout::PhysicsGlobalRva);
    if (!physicsPtr || *reinterpret_cast<const uintptr_t*>(physicsPtr) != base + PhysXLayout::PhysicsTableRva) {
        sdk->logger->Warn(plugin, "Mantis PhysX skipped: PxPhysics global instance check failed");
        return false;
    }
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
                            reinterpret_cast<const wchar_t*>(mod), &physxModule)) {
        return false;
    }
    physxBase = base;
    physxRoot = physicsPtr;
    const uintptr_t simTarget = physxBase + PhysXLayout::RvaSimulate;
    const uintptr_t fetchTarget = physxBase + PhysXLayout::RvaFetchResults;

    originalSimulate = reinterpret_cast<SimulateFn>(simTarget);
    originalFetch = reinterpret_cast<FetchFn>(fetchTarget);
    const uintptr_t simSlot = physxBase + PhysXLayout::SceneTableRva + PhysXLayout::SlotSimulate * sizeof(uintptr_t);
    const uintptr_t fetchSlot = physxBase + PhysXLayout::SceneTableRva + PhysXLayout::SlotFetchResults * sizeof(uintptr_t);

    if (!swapVtableSlot(simSlot, simTarget, reinterpret_cast<uintptr_t>(&onSimulate))) {
        FreeLibrary(physxModule);
        physxModule = nullptr;
        sdk->logger->Warn(plugin, "Mantis PhysX failed: could not swap NpScene::simulate vtable slot");
        return false;
    }
    if (!swapVtableSlot(fetchSlot, fetchTarget, reinterpret_cast<uintptr_t>(&onFetchResults))) {
        swapVtableSlot(simSlot, reinterpret_cast<uintptr_t>(&onSimulate), simTarget);
        FreeLibrary(physxModule);
        physxModule = nullptr;
        sdk->logger->Warn(plugin, "Mantis PhysX failed: could not swap NpScene::fetchResults vtable slot");
        return false;
    }
    probeState.reset();
    vrikFilter[0].reset();
    vrikFilter[1].reset();
    d6FactoryFn = nullptr;
    if (const HMODULE exeMod = GetModuleHandleW(nullptr)) {
        size_t exeSize = 0;
        uint32_t exeStamp = 0;
        const auto exeBase = reinterpret_cast<uintptr_t>(exeMod);
        const GameLayout* game = verifiedExePe(exeMod, exeSize, exeStamp)
            ? verifyD6JointLayout(exeBase, exeSize, exeStamp) : nullptr;
        if (game) {
            d6FactoryFn = reinterpret_cast<PxD6JointCreateFn>(exeBase + game->d6Factory);
            sdk->logger->InfoF(plugin, "Mantis PhysX D6Joint impale factory verified (14/14 slots, Cyberpunk2077.exe %s)",
                               game->version);
        } else {
            sdk->logger->Warn(plugin, "Mantis PhysX D6Joint impale factory unavailable (exe layout mismatch)");
        }
    }
    hooked.store(true, std::memory_order_release);
    sdk->logger->Info(plugin, "Mantis PhysX Phase 1.5+2 engine attached via NpScene vtable (49/49 slots verified, PhysX3_x64.dll 3.4.2.0)");
    return true;
}

bool disconnect() {
    probeState.setEnabled(false);
    if (!hooked.exchange(false, std::memory_order_acq_rel)) return true;
    bool ok = true;
    if (physxBase) {
        const uintptr_t simSlot = physxBase + PhysXLayout::SceneTableRva + PhysXLayout::SlotSimulate * sizeof(uintptr_t);
        const uintptr_t fetchSlot = physxBase + PhysXLayout::SceneTableRva + PhysXLayout::SlotFetchResults * sizeof(uintptr_t);
        ok = swapVtableSlot(fetchSlot, reinterpret_cast<uintptr_t>(&onFetchResults), physxBase + PhysXLayout::RvaFetchResults) && ok;
        ok = swapVtableSlot(simSlot, reinterpret_cast<uintptr_t>(&onSimulate), physxBase + PhysXLayout::RvaSimulate) && ok;
    }
    if (ok && physxModule) {
        FreeLibrary(physxModule);
        physxModule = nullptr;
    }
    return ok;
}

bool registerNatives() {
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti) return false;
    const auto ensure = [&](const char* name, auto handler, const char* retType,
                            std::initializer_list<std::pair<const char*, const char*>> params = {}) {
        if (rtti->GetFunction(RED4ext::CNamePool::Add(name))) return true;
        auto* fn = RED4ext::CGlobalFunction::Create(name, name, handler);
        if (!fn || !fn->SetReturnType(retType)) return false;
        for (const auto& [paramType, paramName] : params) {
            if (!fn->AddParam(paramType, paramName)) return false;
        }
        fn->flags = {.isNative = true, .isStatic = true};
        rtti->RegisterFunction(fn);
        return rtti->GetFunction(fn->fullName) == fn;
    };
    return ensure("PCOMantisPhysXAvailable", &nativeAvailable, "Bool")
        && ensure("PCOMantisPhysXEnable", &nativeEnable, "Bool", {{"Bool", "enabled"}})
        && ensure("PCOMantisPhysXSync", &nativeSync, "Bool",
                  {{"Bool", "leftActive"}, {"Bool", "rightActive"}, {"Vector4", "playerPosAndScale"}, {"Int32", "hybridSide"}})
        && ensure("PCOMantisPhysXPeople", &nativePeople, "Int32", {{"array:Vector4", "capsules"}})
        && ensure("PCOMantisPhysXStats", &nativeStats, "array:Vector4")
        && ensure("PCOMantisPhysXImpale", &nativeImpale, "Int32",
                  {{"Int32", "side"}, {"Vector4", "worldPoint"}, {"Vector4", "worldDir"}, {"Int32", "maxSlots"},
                   {"Int32", "proxy"}, {"Int32", "body"}})
        && ensure("PCOMantisPhysXUnimpale", &nativeUnimpale, "Bool", {{"Int32", "side"}})
        && ensure("PCOMantisPhysXImpaleCount", &nativeImpaleCount, "Int32", {{"Int32", "side"}})
        && ensure("PCOMantisCorpsePin", &nativeCorpsePin, "Vector4",
                  {{"Int32", "mode"}, {"Vector4", "point"}, {"Vector4", "axis"}, {"Vector4", "bone"}})
        && ensure("PCOMantisPhysXImpulse", &nativeImpulse, "Bool",
                  {{"Vector4", "worldPoint"}, {"Vector4", "impulse"}, {"Float", "radius"}})
        && ensure("PCOMantisPhysXHybridRig", &nativeHybridRig, "Bool",
                  {{"Int32", "side"}, {"Vector4", "wristWorld"}, {"Vector4", "blade3World"}, {"Vector4", "blade3Rot"}})
        && ensure("PCOMantisPhysXKatanaRig", &nativeKatanaRig, "Bool",
                  {{"Int32", "side"}, {"Vector4", "wrist"}, {"Vector4", "anchor"}, {"Vector4", "rotation"}, {"Float", "length"}})
        && ensure("PCOMantisPhysXKatanaPose", &nativeExternalPose<true>, "array:Vector4", {{"Int32", "side"}})
        && ensure("PCOMantisPhysXHybridPose", &nativeExternalPose<false>, "array:Vector4", {{"Int32", "side"}});
}

bool available() {
    return hooked.load(std::memory_order_acquire);
}

}
