#include "body_bridge.hpp"
#include "wall_pose.hpp"
#include "call_relay.hpp"
#include "game_layout.hpp"

#include <Windows.h>
#include <RED4ext/CNamePool.hpp>
#include <RED4ext/Containers/StaticArray.hpp>
#include <RED4ext/GameEngine.hpp>
#include <RED4ext/Scripting/Natives/Generated/ent/AnimatedComponent.hpp>
#include <RED4ext/Scripting/Natives/animMetaRig.hpp>
#include <RED4ext/Scripting/Natives/entEntity.hpp>
#include <RED4ext/Scripting/Natives/Vector4.hpp>
#include <RED4ext/Scripting/Natives/worldAnimationSystem.hpp>
#include <RED4ext/Scripting/Natives/worldAnimationSystemScriptInterface.hpp>

#include <atomic>
#include <optional>

namespace pco::body {
namespace {
using RED4ext::CName;
using RED4ext::anim::MetaRig;

// Objet animé : +0x08 squelette, +0x18 descripteur de pose. Relus dans l'exécutable 2.51 (game_layout.hpp).
constexpr size_t ObjectRig = 0x08, ObjectPose = 0x18;
// Composant « root » : emplacement de l'objet animé connu en 2.50, toujours contrôlé avant usage.
constexpr size_t ComponentObject = 0x178;
constexpr uint32_t MaxBones = 2048;

struct PoseBuffer {
    Bone* bones;
    uint32_t capacity;
    uint32_t count;
};
static_assert(sizeof(PoseBuffer) == 16);

enum Status : int32_t {
    Released = 0, Waiting = 1, Applied = 2,
    NoHook = -1, NotAttached = -2, NoSkeleton = -3, Busy = -5, Broken = -6, Refused = -7,
};

struct Hold {
    uintptr_t entity{};
    const PoseBuffer* descriptor{};
    const MetaRig* meta{};
    Skeleton rig;
    Command command{};
    uint64_t asked{}, released{}, applied{}, checked{};
    uint32_t passes{}, refused{};
    float drop{};
    Retained retained;
    WallRig wallRig;
    WallMemory wallMemory;
    WallCommand wall{};
    uint64_t wallAsked{},wallReleased{},wallApplied{};
    uint32_t wallPasses{};
    std::array<float,2> gaps{-1,-1};
};

CallRelay relay;
const RED4ext::CClass* animatedClass{};
const RED4ext::v1::Sdk* services{};
RED4ext::v1::PluginHandle pluginHandle{};
std::atomic<bool> broken{false};
SRWLOCK holdLock = SRWLOCK_INIT;
std::array<std::optional<Hold>, 2> holds;
std::array<std::atomic<const void*>, 2> active{};

bool readable(const void* ptr, size_t size) {
    if (!ptr || reinterpret_cast<uintptr_t>(ptr) & 7) return false;
    const auto begin = reinterpret_cast<uintptr_t>(ptr);
    for (uintptr_t at = begin; at < begin+size;) {
        MEMORY_BASIC_INFORMATION region{};
        if (!VirtualQuery(reinterpret_cast<void*>(at), &region, sizeof(region)) || region.State != MEM_COMMIT
            || region.Protect & (PAGE_GUARD | PAGE_NOACCESS)) return false;
        at = reinterpret_cast<uintptr_t>(region.BaseAddress)+region.RegionSize;
    }
    return true;
}

template<typename T>
T field(const void* ptr, size_t offset) {
    T value{};
    std::memcpy(&value, static_cast<const uint8_t*>(ptr)+offset, sizeof(T));
    return value;
}

// Un objet animé humain : squelette et pose de même taille, avec bassin et deux jambes complètes.
std::optional<Hold> humanoid(const void* object) {
    if (!readable(object, ObjectPose+sizeof(void*))) return {};
    const auto* meta = field<const MetaRig*>(object, ObjectRig);
    const auto* descriptor = field<const PoseBuffer*>(object, ObjectPose);
    if (!readable(meta, sizeof(MetaRig)) || !readable(descriptor, sizeof(PoseBuffer))) return {};
    const auto count = meta->boneNames.Size();
    const auto* names = meta->boneNames.Data();
    if (count < 20 || count > MaxBones || meta->parentIndeces.Size() != count
        || descriptor->capacity < count || descriptor->capacity > MaxBones*2
        || !readable(names, count*sizeof(CName))) return {};
    const auto* parents = meta->parentIndeces.Data();
    if (!parents || !readable(reinterpret_cast<const void*>(reinterpret_cast<uintptr_t>(parents) & ~uintptr_t{7}),
                              count*sizeof(int16_t)+8)) return {};
    Hold hold{};
    hold.descriptor = descriptor;
    hold.meta = meta;
    hold.rig.parents.assign(parents, parents+count);
    constexpr CName wanted[TouchedBones] = {"Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"};
    for (size_t i = 0; i < TouchedBones; ++i) {
        const auto* found = std::find(names, names+count, wanted[i]);
        if (found == names+count) return {};
        hold.rig.touched[i] = static_cast<int>(found-names);
    }
    if (!hold.rig.valid()) return {};
    hold.wallRig.find([&](const char* name) {
        const auto* found=std::find(names,names+count,CName(name));
        return found==names+count ? -1 : static_cast<int>(found-names);
    });
    return hold;
}

// Listes de mise à jour du système d'animation : le chemin du port 0.3.0, plus long mais déjà éprouvé en 2.51.
const void* listedObject(const RED4ext::world::AnimationSystem* system, const void* entity) {
    __try {
        for (const auto& bucket : system->entitityBuckets) {
            const uint32_t count = std::min<uint32_t>(bucket.entities.Size(), bucket.MaxEntries);
            for (uint32_t i = 0; i < count; ++i) {
                if (bucket.entities[i].instance != entity || !bucket.animatedComponents[i]) continue;
                if (bucket.animatedComponents[i]->name == CName("root")) return bucket.animatedObjects[i];
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return nullptr;
}

const RED4ext::world::AnimationSystem* animationSystem() {
    auto* engine = RED4ext::CGameEngine::Get();
    auto* framework = engine ? engine->framework : nullptr;
    auto* instance = framework ? framework->gameInstance : nullptr;
    auto* type = RED4ext::CRTTISystem::Get()->GetClass("worldAnimationSystemScriptInterface");
    if (!instance || !type) return nullptr;
    const auto* access = reinterpret_cast<const RED4ext::world::AnimationSystemScriptInterface*>(instance->GetSystem(type));
    return access ? access->animationSystem : nullptr;
}

void logRoute(const char* route) {
    static std::atomic<bool> told{false};
    if (services && !told.exchange(true)) services->logger->InfoF(pluginHandle, "Enemy skeleton found through %s", route);
}

std::optional<Hold> attach(const RED4ext::ent::Entity& entity) {
    for (const auto& component : entity.components) {
        if (!component || component->name != CName("root") || !component->GetNativeType()->IsA(animatedClass)) continue;
        const auto* bytes = reinterpret_cast<const uint8_t*>(component.instance);
        if (auto hold = humanoid(field<const void*>(bytes, ComponentObject))) {
            logRoute("its root component");
            return hold;
        }
    }
    if (const auto* system = animationSystem())
        if (auto hold = humanoid(listedObject(system, &entity))) {
            logRoute("the animation system");
            return hold;
        }
    return {};
}

void drop(size_t slot) {
    active[slot].store(nullptr, std::memory_order_release);
    holds[slot].reset();
}

void solvePass(const PoseBuffer* descriptor, const void* meta) {
    const auto now = GetTickCount64();
    for (size_t slot = 0; slot < holds.size(); ++slot) {
        auto& hold = holds[slot];
        if (!hold || hold->descriptor != descriptor) continue;
        // Un niveau de détail réduit a moins d'os : le laisser tel quel, comme le port.
        if (hold->meta != meta || descriptor->count < hold->rig.parents.size() || descriptor->count > descriptor->capacity
            || !readable(descriptor->bones, descriptor->count*sizeof(Bone))) continue;
        const float weight = hold->asked ? fade(now, hold->asked, hold->released) : 0.f;
        const float upper = hold->wallAsked ? fade(now,hold->wallAsked,hold->wallReleased) : 0.f;
        if(hold->wallAsked && upper<=0.f) {
            hold->wallMemory.restore(hold->wallRig,descriptor->bones);
            hold->wallMemory={};
            hold->wallAsked=hold->wallApplied=0;
        }
        if (weight <= 0.f) {
            hold->retained.restore(hold->rig, descriptor->bones);
            if(upper<=0.f) { drop(slot); continue; }
            hold->asked=0;
        } else if (const auto lowered = hold->retained.apply(hold->rig, descriptor->bones, scaled(hold->command, weight))) {
            hold->drop = *lowered;
            hold->applied = now;
            ++hold->passes;
        } else {
            ++hold->refused;
        }
        if(upper>0.f) {
            hold->gaps=hold->wallMemory.apply(hold->rig,hold->wallRig,descriptor->bones,hold->wall,upper);
            hold->wallApplied=now;
            ++hold->wallPasses;
        }
    }
}

// Sans objet C++ à détruire : une faute mémoire arrête le déplacement du bassin, jamais le jeu.
bool guarded(const PoseBuffer* descriptor, const void* meta) {
    __try {
        solvePass(descriptor, meta);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

void beforeConversion(void* descriptor, void* meta) {
    if (!descriptor || (active[0].load(std::memory_order_acquire) != descriptor
                        && active[1].load(std::memory_order_acquire) != descriptor)) return;
    AcquireSRWLockExclusive(&holdLock);
    if (!broken.load(std::memory_order_relaxed) && !guarded(static_cast<const PoseBuffer*>(descriptor), meta)) {
        broken.store(true, std::memory_order_relaxed);
        active[0].store(nullptr, std::memory_order_release);
        active[1].store(nullptr, std::memory_order_release);
    }
    ReleaseSRWLockExclusive(&holdLock);
}

struct Locked {
    Locked() { AcquireSRWLockExclusive(&holdLock); }
    ~Locked() { ReleaseSRWLockExclusive(&holdLock); }
    Locked(const Locked&) = delete;
    Locked& operator=(const Locked&) = delete;
};

Status command(const RED4ext::Handle<RED4ext::ent::Entity>& target, const RED4ext::Vector4& hips,
               const RED4ext::Vector4& left, const RED4ext::Vector4& right, RED4ext::Vector4& out, bool upper=false) {
    if (!relay.installed() || !animatedClass) return NoHook;
    if (broken.load(std::memory_order_relaxed)) return Broken;
    if (!target || target->status != RED4ext::EntityStatus::Attached) return NotAttached;
    const auto id = reinterpret_cast<uintptr_t>(target.instance);
    const auto now = GetTickCount64();
    const bool on = hips.W >= .5f;
    // W : 0 rend le corps au jeu, 1 tient les pieds, jusqu'à 2 laisse pendre les jambes.
    const Command asked{{hips.X, hips.Y, hips.Z}, {{{left.X, left.Y, left.Z}, {right.X, right.Y, right.Z}}},
                        hips.W-1.f};
    const WallCommand pose{{hips.X,hips.Y,hips.Z},{left.X,left.Y,left.Z},{right.X,right.Y},right.Z,right.W};
    if (on && (upper ? !pose.valid() : !finite(asked))) return Refused;

    Locked guard;
    size_t slot = holds.size();
    for (size_t i = 0; i < holds.size(); ++i) {
        // Plus aucune pose depuis une seconde : ennemi disparu ou hors de vue.
        if (holds[i] && now-std::max({holds[i]->asked, holds[i]->applied, holds[i]->wallAsked}) > 1000) drop(i);
        if (holds[i] && holds[i]->entity == id) slot = i;
    }
    if (!on) {
        if (slot < holds.size()) {
            auto& stamp=upper ? holds[slot]->wallReleased : holds[slot]->released;
            if(!stamp) stamp=now;
        }
        return Released;
    }
    if (slot == holds.size()) {
        for (slot = 0; slot < holds.size() && holds[slot]; ++slot) {}
        if (slot == holds.size()) return Busy;
        auto found = attach(*target.instance);
        if (!found) return NoSkeleton;
        found->entity = id;
        found->checked = now;
        holds[slot] = std::move(found);
        active[slot].store(holds[slot]->descriptor, std::memory_order_release);
    }
    auto& hold = *holds[slot];
    // Le jeu peut changer de pose ou de squelette (niveau de détail, rechargement) : suivre, jamais un autre ennemi.
    if (now-hold.checked > 250) {
        auto again = attach(*target.instance);
        if (!again) {
            drop(slot);
            return NoSkeleton;
        }
        hold.checked = now;
        if (again->descriptor != hold.descriptor || again->meta != hold.meta) {
            hold.descriptor = again->descriptor;
            hold.meta = again->meta;
            hold.rig = std::move(again->rig);
            hold.retained = {};
            hold.wallRig=again->wallRig;
            hold.wallMemory={};
            hold.wallPasses=0;
            hold.wallAsked=hold.wallApplied=0;
            active[slot].store(hold.descriptor, std::memory_order_release);
        }
    }
    if(upper) {
        if(!hold.wallRig.valid(hold.rig)) return NoSkeleton;
        hold.wall=pose;
        hold.wallReleased=0;
        hold.wallAsked=now;
        out={static_cast<float>(hold.wallPasses),hold.gaps[0],hold.gaps[1],0.f};
        return hold.wallApplied && now-hold.wallApplied<=250 ? Applied : Waiting;
    }
    hold.released = 0;
    hold.command = asked;
    hold.asked = now;
    out = {static_cast<float>(hold.passes), hold.drop, static_cast<float>(hold.refused), 0.f};
    return hold.applied && now-hold.applied <= 250 ? Applied : Waiting;
}

template<bool Upper>
void bodyPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    RED4ext::Handle<RED4ext::ent::Entity> target;
    RED4ext::Vector4 hips{}, left{}, right{};
    RED4ext::GetParameter(frame, &target);
    RED4ext::GetParameter(frame, &hips);
    RED4ext::GetParameter(frame, &left);
    RED4ext::GetParameter(frame, &right);
    frame->code++;
    if (!out) return;
    *out = {0.f, 0.f, 0.f, 0.f};
    const auto status = command(target, hips, left, right, *out, Upper);
    out->W = static_cast<float>(status);
}
}

bool connect(RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk) {
    if (relay.installed()) return true;
    services = sdk;
    pluginHandle = plugin;
    auto* base = reinterpret_cast<uint8_t*>(GetModuleHandleW(nullptr));
    const auto* game = gameAt(base);
    if (!game || !game->poseCall) return false;
    // mov rdx, r15 ; mov rcx, r13 ; call ; cmp byte ptr [rsi+98h], 0
    constexpr uint8_t before[] = {0x49,0x8b,0xd7,0x49,0x8b,0xcd}, after[] = {0x80,0xbe,0x98,0x00,0x00,0x00,0x00};
    auto* site = base+game->poseCall;
    if (std::memcmp(site-sizeof(before), before, sizeof(before)) != 0
        || std::memcmp(site+5, after, sizeof(after)) != 0) return false;
    if (!relay.install(site, base+game->poseConversion, &beforeConversion)) return false;
    sdk->logger->Info(plugin, "Enemy hips and legs attached to the verified final pose call");
    return true;
}

bool disconnect() {
    AcquireSRWLockExclusive(&holdLock);
    drop(0);
    drop(1);
    ReleaseSRWLockExclusive(&holdLock);
    return relay.remove();
}

bool registerNatives() {
    if (!relay.installed()) return false;
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti) return false;
    animatedClass = rtti->GetClass("entAnimatedComponent");
    const auto entity = RED4ext::CNamePool::Add("handle:entEntity");
    if (!animatedClass || !rtti->GetType(entity)) return false;
    constexpr auto wallName="PCOMantisWallPose";
    if(!rtti->GetFunction(wallName)) {
        auto* wall=RED4ext::CGlobalFunction::Create(wallName,wallName,&bodyPose<true>);
        if(!wall || !wall->SetReturnType("Vector4") || !wall->AddParam(entity,"target")
            || !wall->AddParam("Vector4","contact") || !wall->AddParam("Vector4","outward")
            || !wall->AddParam("Vector4","weights")) return false;
        wall->flags={.isNative=true,.isStatic=true};
        rtti->RegisterFunction(wall);
        if(rtti->GetFunction(wallName)!=wall) return false;
    }
    constexpr auto name = "PCOMantisBodyPose";
    if (rtti->GetFunction(name)) return true;
    auto* function = RED4ext::CGlobalFunction::Create(name, name, &bodyPose<false>);
    if (!function || !function->SetReturnType("Vector4") || !function->AddParam(entity, "target")
        || !function->AddParam("Vector4", "hips") || !function->AddParam("Vector4", "leftFoot")
        || !function->AddParam("Vector4", "rightFoot")) return false;
    function->flags = {.isNative=true, .isStatic=true};
    rtti->RegisterFunction(function);
    return rtti->GetFunction(name) == function;
}
}
