#pragma once

#include "game_layout.hpp"
#include "physx_blade_math.hpp"
#include "articulation.hpp"

#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>

#if __has_include(<RED4ext/RED4ext.hpp>)
#include <RED4ext/RED4ext.hpp>
#endif

namespace pco::physx {

// Empreintes vérifiées de PhysX3_x64.dll 3.4.2.0 livrée avec Cyberpunk 2077 2.50 puis 2.51 GOG. Le fichier de la 2.51
// a une autre empreinte, mais le même build PhysX (horodatage 0x64c978b4, SizeOfImage 0x281000) : les 49 emplacements
// ci-dessous et PhysicsGlobalRva y ont été relus à l'identique.
struct PhysXLayout {
    static constexpr std::array<std::array<uint8_t, 32>, 2> Sha256s = {{
        {0x4d,0x19,0xdd,0x03,0xdc,0x56,0xb9,0x2a,0xc9,0x02,0xff,0xe0,0xc7,0xf3,0xed,0x22,
         0x97,0xa3,0x1e,0x0b,0x24,0x66,0x3d,0x3d,0x67,0x4d,0xc9,0x4b,0xa8,0x37,0x4f,0x41},
        {0x43,0xd1,0xc3,0xd5,0x3a,0x45,0xa1,0xc3,0x34,0x58,0x2a,0x67,0x32,0x6b,0x15,0xef,
         0xf9,0xdf,0x1f,0xd1,0x61,0xb1,0x72,0x76,0x9e,0xfb,0x27,0x19,0x0c,0xb0,0x76,0xf8},
    }};
    static constexpr size_t MinImageSize = 0x281000;

    static constexpr uintptr_t PhysicsTableRva  = 0x20A310;
    static constexpr uintptr_t SceneTableRva    = 0x20CAF0;
    static constexpr uintptr_t DynamicTableRva  = 0x20B2E8;
    static constexpr uintptr_t ShapeTableRva    = 0x20E9A8;
    static constexpr uintptr_t MaterialTableRva = 0x209820;
    static constexpr uintptr_t PhysicsGlobalRva = 0x25B5D8;

    // PxPhysics
    static constexpr size_t SlotGetNbScenes        = 19;
    static constexpr size_t SlotGetScenes          = 20;
    static constexpr size_t SlotCreateRigidDynamic = 22;
    static constexpr size_t SlotCreateShape        = 27;
    static constexpr size_t SlotCreateMaterial     = 32;

    // PxScene
    static constexpr size_t SlotAddActor           = 10;
    static constexpr size_t SlotRemoveActor        = 13;
    static constexpr size_t SlotGetNbActors        = 18;
    static constexpr size_t SlotGetActors          = 19;
    static constexpr size_t SlotGetNbAggregates    = 26;
    static constexpr size_t SlotGetAggregates      = 27;
    static constexpr size_t SlotAggregateGetActors = 11;
    static constexpr size_t SlotResetFiltering     = 55;
    static constexpr size_t SlotSimulate           = 56;
    static constexpr size_t SlotFetchResults       = 61;

    // PxActor / PxRigidActor / PxRigidBody / PxRigidDynamic
    static constexpr size_t SlotActorRelease        = 0;
    static constexpr size_t SlotActorGetType        = 5;
    static constexpr size_t SlotActorWorldBounds    = 9;
    static constexpr size_t SlotActorSetFlag        = 10;
    static constexpr size_t SlotRigidGetGlobalPose  = 20;
    static constexpr size_t SlotRigidSetGlobalPose  = 21;
    static constexpr size_t SlotRigidAttachShape    = 23;
    static constexpr size_t SlotRigidGetShapes      = 26;
    static constexpr size_t SlotBodySetCMassPose    = 29;
    static constexpr size_t SlotBodySetMass         = 31;
    static constexpr size_t SlotBodyGetMass         = 32;
    static constexpr size_t SlotBodySetInertia      = 34;
    static constexpr size_t SlotBodyGetLinVel       = 37;
    static constexpr size_t SlotBodySetLinVel       = 38;
    static constexpr size_t SlotBodyGetAngVel       = 39;
    static constexpr size_t SlotBodySetAngVel       = 40;
    static constexpr size_t SlotBodySetFlag         = 45;
    static constexpr size_t SlotBodyGetFlags        = 47;
    static constexpr size_t SlotBodySetMaxDepen     = 50;
    static constexpr size_t SlotDynSetLinDamp       = 56;
    static constexpr size_t SlotDynSetAngDamp       = 58;
    static constexpr size_t SlotDynSetMaxAngVel     = 60;
    static constexpr size_t SlotDynWakeUp           = 72;
    static constexpr size_t SlotDynSetSolverIter    = 74;

    // PxShape
    static constexpr size_t SlotShapeRelease        = 0;
    static constexpr size_t SlotShapeGetGeomType    = 7;
    static constexpr size_t SlotShapeSetGeom        = 8;
    static constexpr size_t SlotShapeGetCapsule     = 12;
    static constexpr size_t SlotShapeSetLocalPose   = 18;
    static constexpr size_t SlotShapeSetSimFilter   = 20;
    static constexpr size_t SlotShapeGetSimFilter   = 21;
    static constexpr size_t SlotShapeSetContactOff  = 28;

    // PxMaterial
    static constexpr size_t SlotMatSetFricCombine   = 16;
    static constexpr size_t SlotMatSetRestCombine   = 18;

    // RVAs vérifiées sur PhysX3_x64.dll 3.4.2.0
    static constexpr uintptr_t RvaGetNbScenes        = 0x47fc0;
    static constexpr uintptr_t RvaGetScenes          = 0x48000;
    static constexpr uintptr_t RvaCreateRigidDynamic = 0x48150;
    static constexpr uintptr_t RvaCreateShape        = 0x48270;
    static constexpr uintptr_t RvaCreateMaterial     = 0x48410;

    static constexpr uintptr_t RvaAddActor           = 0x520d0;
    static constexpr uintptr_t RvaRemoveActor        = 0x521e0;
    static constexpr uintptr_t RvaGetNbActors        = 0x52b60;
    static constexpr uintptr_t RvaGetActors          = 0x52cb0;
    static constexpr uintptr_t RvaGetNbAggregates    = 0x52790;
    static constexpr uintptr_t RvaGetAggregates      = 0x527a0;
    static constexpr uintptr_t RvaResetFiltering     = 0x53530;
    static constexpr uintptr_t RvaSimulate           = 0x53760;
    static constexpr uintptr_t RvaFetchResults       = 0x53980;

    static constexpr uintptr_t RvaActorRelease       = 0x4a800;
    static constexpr uintptr_t RvaActorGetType       = 0x4df20;
    static constexpr uintptr_t RvaActorWorldBounds   = 0x4df30;
    static constexpr uintptr_t RvaActorSetFlag       = 0x4e430;
    static constexpr uintptr_t RvaRigidGetGlobalPose = 0x4d990;
    static constexpr uintptr_t RvaRigidSetGlobalPose = 0x4a8e0;
    static constexpr uintptr_t RvaRigidAttachShape   = 0x4d400;
    static constexpr uintptr_t RvaRigidGetShapes     = 0x4df10;
    static constexpr uintptr_t RvaBodySetCMassPose   = 0x4b4d0;
    static constexpr uintptr_t RvaBodySetMass        = 0x4edc0;
    static constexpr uintptr_t RvaBodyGetMass        = 0x4dce0;
    static constexpr uintptr_t RvaBodySetInertia     = 0x4ee60;
    static constexpr uintptr_t RvaBodyGetLinVel      = 0x4dcc0;
    static constexpr uintptr_t RvaBodySetLinVel      = 0x4bd90;
    static constexpr uintptr_t RvaBodyGetAngVel      = 0x4d800;
    static constexpr uintptr_t RvaBodySetAngVel      = 0x4be10;
    static constexpr uintptr_t RvaBodySetFlag        = 0x4f1f0;
    static constexpr uintptr_t RvaBodyGetFlags       = 0x4ded0;
    static constexpr uintptr_t RvaBodySetMaxDepen    = 0x4eff0;
    static constexpr uintptr_t RvaDynSetLinDamp      = 0x4bc10;
    static constexpr uintptr_t RvaDynSetAngDamp      = 0x4bcd0;
    static constexpr uintptr_t RvaDynSetMaxAngVel    = 0x4be90;
    static constexpr uintptr_t RvaDynWakeUp          = 0x4c2d0;
    static constexpr uintptr_t RvaDynSetSolverIter   = 0x4c300;

    static constexpr uintptr_t RvaShapeRelease       = 0x661e0;
    static constexpr uintptr_t RvaShapeGetGeomType   = 0x66250;
    static constexpr uintptr_t RvaShapeSetGeom       = 0x66260;
    static constexpr uintptr_t RvaShapeGetCapsule    = 0x66500;
    static constexpr uintptr_t RvaShapeSetLocalPose  = 0x66700;
    static constexpr uintptr_t RvaShapeSetSimFilter  = 0x66960;
    static constexpr uintptr_t RvaShapeGetSimFilter  = 0x66a80;
    static constexpr uintptr_t RvaShapeSetContactOff = 0x66ed0;

    static constexpr uintptr_t RvaMatSetFricCombine  = 0x42da0;
    static constexpr uintptr_t RvaMatSetRestCombine  = 0x42dd0;

    // Constantes PhysX 3.4
    static constexpr int32_t ActorFlagDisableGravity    = 2;
    static constexpr int32_t ActorFlagDisableSimulation = 8;
    static constexpr int32_t BodyFlagKinematic          = 1;
    static constexpr int32_t BodyFlagEnableCcd          = 4;
    static constexpr int32_t BodyFlagEnableSpecCcd      = 32;
    static constexpr int32_t CombineModeMin             = 1;
    static constexpr int32_t GeomCapsule                = 2;
    static constexpr int32_t GeomBox                    = 3;

    // Offsets du propriétaire de la scène monde REDengine et userData acteur.
    static constexpr uintptr_t SceneUserDataOffset     = 0x08;
    static constexpr uintptr_t ActorUserDataOffset     = 0x10;
    static constexpr uintptr_t OwnerSceneBackPtrOffset = 0x18;
    static constexpr uintptr_t OwnerOriginOffset       = 0x134;

    // Shape flags (PxShape::getFlags slot 34, RVA 0x67200)
    static constexpr size_t SlotShapeGetFlags          = 34;
    static constexpr uintptr_t RvaShapeGetFlags        = 0x67200;
};

// physx::Ext::D6Joint (PhysX3Extensions lié statiquement dans Cyberpunk2077.exe). Les adresses propres à chaque build
// du jeu sont dans KnownGames (game_layout.hpp) ; les emplacements et constantes PhysX 3.4 ci-dessous ne changent pas.
struct D6JointLayout {
    static constexpr std::array<uint8_t, 10> CreateCallBytes = {
        0xFF, 0x90, 0xF0, 0x00, 0x00, 0x00, 0x48, 0x89, 0x43, 0x60
    };

    static constexpr size_t SlotRelease          = 0;
    static constexpr size_t SlotGetActors        = 6;
    static constexpr size_t SlotSetBreakForce    = 12;
    static constexpr size_t SlotSetFlag          = 15;
    static constexpr size_t SlotGetFlags         = 16;
    static constexpr size_t SlotSetInvMassScale0 = 17;
    static constexpr size_t SlotSetInvInerScale0 = 19;
    static constexpr size_t SlotGetScene         = 28;
    static constexpr size_t SlotSetMotion        = 29;
    static constexpr size_t SlotGetMotion        = 30;
    static constexpr size_t SlotSetLinearLimit   = 34;
    static constexpr size_t SlotGetLinearLimit   = 35;
    static constexpr size_t SlotSetProjLinTol    = 46;
    static constexpr size_t SlotSetProjAngTol    = 48;

    static constexpr int32_t MotionLocked  = 0;
    static constexpr int32_t MotionLimited = 1;
    static constexpr int32_t MotionFree    = 2;
    static constexpr uint16_t ConstraintFlagProjectToActor0 = 2;
    static constexpr uint16_t ConstraintFlagProjectToActor1 = 4;
};

struct SlotExpectation {
    uintptr_t tableRva;
    size_t slot;
    uintptr_t fnRva;
};

inline constexpr std::array<SlotExpectation, 49> CoreSlots = {{
    {PhysXLayout::PhysicsTableRva,  PhysXLayout::SlotGetNbScenes,        PhysXLayout::RvaGetNbScenes},
    {PhysXLayout::PhysicsTableRva,  PhysXLayout::SlotGetScenes,          PhysXLayout::RvaGetScenes},
    {PhysXLayout::PhysicsTableRva,  PhysXLayout::SlotCreateRigidDynamic, PhysXLayout::RvaCreateRigidDynamic},
    {PhysXLayout::PhysicsTableRva,  PhysXLayout::SlotCreateShape,        PhysXLayout::RvaCreateShape},
    {PhysXLayout::PhysicsTableRva,  PhysXLayout::SlotCreateMaterial,     PhysXLayout::RvaCreateMaterial},

    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotAddActor,           PhysXLayout::RvaAddActor},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotRemoveActor,        PhysXLayout::RvaRemoveActor},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotGetNbActors,        PhysXLayout::RvaGetNbActors},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotGetActors,          PhysXLayout::RvaGetActors},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotGetNbAggregates,    PhysXLayout::RvaGetNbAggregates},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotGetAggregates,      PhysXLayout::RvaGetAggregates},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotResetFiltering,     PhysXLayout::RvaResetFiltering},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotSimulate,           PhysXLayout::RvaSimulate},
    {PhysXLayout::SceneTableRva,    PhysXLayout::SlotFetchResults,       PhysXLayout::RvaFetchResults},

    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotActorRelease,       PhysXLayout::RvaActorRelease},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotActorGetType,       PhysXLayout::RvaActorGetType},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotActorWorldBounds,   PhysXLayout::RvaActorWorldBounds},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotActorSetFlag,       PhysXLayout::RvaActorSetFlag},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotRigidGetGlobalPose, PhysXLayout::RvaRigidGetGlobalPose},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotRigidSetGlobalPose, PhysXLayout::RvaRigidSetGlobalPose},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotRigidAttachShape,   PhysXLayout::RvaRigidAttachShape},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotRigidGetShapes,     PhysXLayout::RvaRigidGetShapes},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetCMassPose,   PhysXLayout::RvaBodySetCMassPose},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetMass,        PhysXLayout::RvaBodySetMass},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodyGetMass,        PhysXLayout::RvaBodyGetMass},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetInertia,     PhysXLayout::RvaBodySetInertia},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodyGetLinVel,      PhysXLayout::RvaBodyGetLinVel},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetLinVel,      PhysXLayout::RvaBodySetLinVel},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodyGetAngVel,      PhysXLayout::RvaBodyGetAngVel},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetAngVel,      PhysXLayout::RvaBodySetAngVel},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetFlag,        PhysXLayout::RvaBodySetFlag},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodyGetFlags,       PhysXLayout::RvaBodyGetFlags},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotBodySetMaxDepen,    PhysXLayout::RvaBodySetMaxDepen},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotDynSetLinDamp,      PhysXLayout::RvaDynSetLinDamp},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotDynSetAngDamp,      PhysXLayout::RvaDynSetAngDamp},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotDynSetMaxAngVel,    PhysXLayout::RvaDynSetMaxAngVel},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotDynWakeUp,          PhysXLayout::RvaDynWakeUp},
    {PhysXLayout::DynamicTableRva,  PhysXLayout::SlotDynSetSolverIter,   PhysXLayout::RvaDynSetSolverIter},

    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeRelease,       PhysXLayout::RvaShapeRelease},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeGetGeomType,   PhysXLayout::RvaShapeGetGeomType},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeSetGeom,       PhysXLayout::RvaShapeSetGeom},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeGetCapsule,    PhysXLayout::RvaShapeGetCapsule},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeSetLocalPose,  PhysXLayout::RvaShapeSetLocalPose},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeSetSimFilter,  PhysXLayout::RvaShapeSetSimFilter},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeGetSimFilter,  PhysXLayout::RvaShapeGetSimFilter},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeSetContactOff, PhysXLayout::RvaShapeSetContactOff},
    {PhysXLayout::ShapeTableRva,    PhysXLayout::SlotShapeGetFlags,      PhysXLayout::RvaShapeGetFlags},

    {PhysXLayout::MaterialTableRva, PhysXLayout::SlotMatSetFricCombine,  PhysXLayout::RvaMatSetFricCombine},
    {PhysXLayout::MaterialTableRva, PhysXLayout::SlotMatSetRestCombine,  PhysXLayout::RvaMatSetRestCombine},
}};

// Emplacements de physx::Ext::D6Joint contrôlés ; GameLayout::d6Slots donne la fonction attendue, dans cet ordre.
inline constexpr std::array<size_t, 14> D6JointSlotOrder = {
    D6JointLayout::SlotRelease, D6JointLayout::SlotGetActors, D6JointLayout::SlotSetBreakForce,
    D6JointLayout::SlotSetFlag, D6JointLayout::SlotGetFlags, D6JointLayout::SlotSetInvMassScale0,
    D6JointLayout::SlotSetInvInerScale0, D6JointLayout::SlotGetScene, D6JointLayout::SlotSetMotion,
    D6JointLayout::SlotGetMotion, D6JointLayout::SlotSetLinearLimit, D6JointLayout::SlotGetLinearLimit,
    D6JointLayout::SlotSetProjLinTol, D6JointLayout::SlotSetProjAngTol,
};

// Build connu dont l'appel interne et les 14 emplacements concordent, sinon nullptr.
inline const GameLayout* verifyD6JointLayout(uintptr_t exeBase, size_t imageSize, uint32_t timeDateStamp) {
    if (!exeBase || imageSize > UINT32_MAX) return nullptr;
    const auto* game = gameByHeader(timeDateStamp, static_cast<uint32_t>(imageSize));
    if (!game) return nullptr;
    if (game->d6CreateCall + D6JointLayout::CreateCallBytes.size() > imageSize) return nullptr;
    const auto* callBytes = reinterpret_cast<const uint8_t*>(exeBase + game->d6CreateCall);
    for (size_t i = 0; i < D6JointLayout::CreateCallBytes.size(); ++i) {
        if (callBytes[i] != D6JointLayout::CreateCallBytes[i]) return nullptr;
    }
    for (size_t i = 0; i < D6JointSlotOrder.size(); ++i) {
        const uintptr_t entryOffset = game->d6Table + D6JointSlotOrder[i] * sizeof(uintptr_t);
        if (entryOffset + sizeof(uintptr_t) > imageSize) return nullptr;
        const auto target = *reinterpret_cast<const uintptr_t*>(exeBase + entryOffset);
        if (target != exeBase + game->d6Slots[i]) return nullptr;
    }
    return game;
}

inline bool verifyVtableSlots(uintptr_t dllBase, size_t imageSize) {
    if (!dllBase || imageSize < PhysXLayout::MinImageSize) return false;
    for (const auto& check : CoreSlots) {
        const uintptr_t entryOffset = check.tableRva + check.slot * sizeof(uintptr_t);
        if (entryOffset + sizeof(uintptr_t) > imageSize) return false;
        const auto target = *reinterpret_cast<const uintptr_t*>(dllBase + entryOffset);
        if (target != dllBase + check.fnRva) return false;
    }
    return true;
}

struct ProbeSnapshot {
    uint64_t simSteps = 0;
    uint64_t fetchSteps = 0;
    uint32_t worldSceneChanges = 0;
    uint32_t activeActors = 0;
    uint32_t activeNpcCapsules = 0;
    uint32_t contactsL = 0;
    uint32_t contactsR = 0;
    uint32_t filterGroupBit = 0;
    uint32_t filterGroupBitR = 0;
    uint32_t censusPasses = 0;
    uint32_t worldMaskLow = 0;
    int32_t censusStatics = 0;
    bool censusReady = false;
    bool worldSceneValid = false;
    bool enabled = false;
    float originX = 0.f;
    float originY = 0.f;
    float originZ = 0.f;
    float lastDt = 0.f;
    float feedbackOffL = 0.f;
    float feedbackOffR = 0.f;
    float feedbackAngL = 0.f;
    float feedbackAngR = 0.f;
};

// État lock-free (atomiques + seqlock) partagé entre le job thread PhysX et le thread principal CET.
class ProbeState {
public:
    void setEnabled(bool on) { enabled.store(on, std::memory_order_release); }
    bool isEnabled() const { return enabled.load(std::memory_order_acquire); }

    void reset() {
        enabled.store(false, std::memory_order_release);
        simSteps.store(0, std::memory_order_relaxed);
        fetchSteps.store(0, std::memory_order_relaxed);
        worldSceneChanges.store(0, std::memory_order_relaxed);
        lastWorldScene.store(0, std::memory_order_relaxed);
        activeActors.store(0, std::memory_order_relaxed);
        activeNpcCapsules.store(0, std::memory_order_relaxed);
        contacts[0].store(0, std::memory_order_relaxed);
        contacts[1].store(0, std::memory_order_relaxed);
        filterGroupBit.store(0, std::memory_order_relaxed);
        filterGroupBitR.store(0, std::memory_order_relaxed);
        censusPasses.store(0, std::memory_order_relaxed);
        worldMaskLow.store(0, std::memory_order_relaxed);
        censusStatics.store(0, std::memory_order_relaxed);
        censusReady.store(false, std::memory_order_relaxed);
        for (int s = 0; s < 2; ++s) {
            feedbackOff[s].store(0.f, std::memory_order_relaxed);
            feedbackAng[s].store(0.f, std::memory_order_relaxed);
        }
        const uint32_t s = seq.load(std::memory_order_relaxed);
        seq.store(s + 1, std::memory_order_release);
        worldSceneValid = false;
        originX = originY = originZ = lastDt = 0.f;
        seq.store(s + 2, std::memory_order_release);
    }

    // Appelé exclusivement depuis le job thread PhysX (avant simulate) lorsque la sonde est active.
    void recordSimulate(const void* scene, float dt, bool isWorldScene, float ox, float oy, float oz) {
        if (!isEnabled()) return;
        simSteps.fetch_add(1, std::memory_order_relaxed);
        if (!isWorldScene) return;
        const auto ptr = reinterpret_cast<uintptr_t>(scene);
        if (ptr != 0 && lastWorldScene.exchange(ptr, std::memory_order_relaxed) != ptr) {
            worldSceneChanges.fetch_add(1, std::memory_order_relaxed);
        }
        const bool finiteOrigin = std::isfinite(ox) && std::isfinite(oy) && std::isfinite(oz);
        const float safeDt = (std::isfinite(dt) && dt >= 0.f) ? dt : 0.f;
        const uint32_t s = seq.load(std::memory_order_relaxed);
        seq.store(s + 1, std::memory_order_release);
        worldSceneValid = finiteOrigin;
        if (finiteOrigin) {
            originX = ox;
            originY = oy;
            originZ = oz;
        }
        lastDt = safeDt;
        seq.store(s + 2, std::memory_order_release);
    }

    // Appelé exclusivement depuis le job thread PhysX (après fetchResults == true).
    void recordFetch(bool completed) {
        if (!completed || !isEnabled()) return;
        fetchSteps.fetch_add(1, std::memory_order_relaxed);
    }

    void setEngineStats(bool ready, uint32_t actors, uint32_t npcCaps, uint32_t groupBitL, uint32_t groupBitR,
                        int32_t statics, uint32_t passes, uint32_t maskLow) {
        censusReady.store(ready, std::memory_order_relaxed);
        activeActors.store(actors, std::memory_order_relaxed);
        activeNpcCapsules.store(npcCaps, std::memory_order_relaxed);
        filterGroupBit.store(groupBitL, std::memory_order_relaxed);
        filterGroupBitR.store(groupBitR, std::memory_order_relaxed);
        censusStatics.store(statics, std::memory_order_relaxed);
        censusPasses.store(passes, std::memory_order_relaxed);
        worldMaskLow.store(maskLow, std::memory_order_relaxed);
    }

    void addContact(int32_t side) {
        if (side == 0 || side == 1) contacts[side].fetch_add(1, std::memory_order_relaxed);
    }

    void recordFeedback(int32_t side, float offsetM, float angleDeg) {
        if (side != 0 && side != 1) return;
        feedbackOff[side].store(std::isfinite(offsetM) ? offsetM : 0.f, std::memory_order_relaxed);
        feedbackAng[side].store(std::isfinite(angleDeg) ? angleDeg : 0.f, std::memory_order_relaxed);
    }

    ProbeSnapshot read() const {
        ProbeSnapshot out{};
        out.enabled = isEnabled();
        out.simSteps = simSteps.load(std::memory_order_relaxed);
        out.fetchSteps = fetchSteps.load(std::memory_order_relaxed);
        out.worldSceneChanges = worldSceneChanges.load(std::memory_order_relaxed);
        out.activeActors = activeActors.load(std::memory_order_relaxed);
        out.activeNpcCapsules = activeNpcCapsules.load(std::memory_order_relaxed);
        out.contactsL = contacts[0].load(std::memory_order_relaxed);
        out.contactsR = contacts[1].load(std::memory_order_relaxed);
        out.filterGroupBit = filterGroupBit.load(std::memory_order_relaxed);
        out.filterGroupBitR = filterGroupBitR.load(std::memory_order_relaxed);
        out.censusPasses = censusPasses.load(std::memory_order_relaxed);
        out.worldMaskLow = worldMaskLow.load(std::memory_order_relaxed);
        out.censusStatics = censusStatics.load(std::memory_order_relaxed);
        out.censusReady = censusReady.load(std::memory_order_relaxed);
        out.feedbackOffL = feedbackOff[0].load(std::memory_order_relaxed);
        out.feedbackOffR = feedbackOff[1].load(std::memory_order_relaxed);
        out.feedbackAngL = feedbackAng[0].load(std::memory_order_relaxed);
        out.feedbackAngR = feedbackAng[1].load(std::memory_order_relaxed);
        for (int attempt = 0; attempt < 8; ++attempt) {
            const uint32_t s1 = seq.load(std::memory_order_acquire);
            if (s1 & 1u) continue;
            const bool valid = worldSceneValid;
            const float ox = originX, oy = originY, oz = originZ, dt = lastDt;
            std::atomic_thread_fence(std::memory_order_acquire);
            if (seq.load(std::memory_order_relaxed) == s1) {
                out.worldSceneValid = valid;
                out.originX = ox;
                out.originY = oy;
                out.originZ = oz;
                out.lastDt = dt;
                break;
            }
        }
        return out;
    }

private:
    std::atomic<bool> enabled{false};
    std::atomic<uint64_t> simSteps{0};
    std::atomic<uint64_t> fetchSteps{0};
    std::atomic<uint32_t> worldSceneChanges{0};
    std::atomic<uintptr_t> lastWorldScene{0};
    std::atomic<uint32_t> activeActors{0};
    std::atomic<uint32_t> activeNpcCapsules{0};
    std::atomic<uint32_t> contacts[2]{};
    std::atomic<uint32_t> filterGroupBit{0};
    std::atomic<uint32_t> filterGroupBitR{0};
    std::atomic<uint32_t> censusPasses{0};
    std::atomic<uint32_t> worldMaskLow{0};
    std::atomic<int32_t> censusStatics{0};
    std::atomic<bool> censusReady{false};
    std::atomic<float> feedbackOff[2]{};
    std::atomic<float> feedbackAng[2]{};
    std::atomic<uint32_t> seq{0};
    bool worldSceneValid = false;
    float originX = 0.f;
    float originY = 0.f;
    float originZ = 0.f;
    float lastDt = 0.f;
};

#if __has_include(<RED4ext/RED4ext.hpp>)
bool connect(RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk);
bool disconnect();
bool registerNatives();
bool available();

// Ponts lock-free entre le thread animation VRIK (`climb_bridge.cpp`, `plugin.cpp`) et le moteur PhysX.
void publishForearmCalibration(int32_t side, const Vec3& shoulderModel, const Vec3& forearmModel,
                               const Vec3& blade2PosModel, const Vec3& blade3PosModel,
                               const Vec3& blade5PosModel, const Quat& blade3RotModel,
                               float deployScale, bool fullyOpen, uint64_t nowMs);
ArmSample readArmSample(int32_t side, uint64_t nowMs);
void publishArticulation(int32_t side, Articulation value, uint64_t nowMs);
float armExtension(int32_t side, const Vec3& rawWristModel, uint64_t nowMs);
void publishHandTargetModel(int32_t side, const Vec3& rawWristModel, const Quat& rawHandRotModel,
                            const Vec3& bodyOriginWorld, const Quat& bodyRotWorld,
                            bool freeOfPhysHands, uint64_t nowMs);
bool isFeedbackActive(int32_t side);
bool isImpaling(int32_t side);
bool readBodyPushWorld(uint64_t nowMs, Vec3& outVelWorld,
                       Vec3* outBlockNormals = nullptr, int* outBlockCount = nullptr);
bool applyHandFeedbackModel(int32_t side, const Vec3& rawWristModel, const Quat& rawHandRotModel,
                            const Vec3& bodyOriginWorld, const Quat& bodyRotWorld, uint64_t nowMs,
                            Vec3& outWristModel, Quat& outHandRotModel);
#endif

}
