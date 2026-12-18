#include "finisher_victim.hpp"
#include <Windows.h>
#include <RED4ext/Scripting/Natives/animMetaRig.hpp>
#include <RED4ext/Scripting/Natives/entEntity.hpp>
#include <RED4ext/Scripting/Natives/Generated/ent/AnimatedComponent.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <mutex>
#include <optional>

namespace pco::victim {
struct JointPose {
    std::array<float, 3> position;
    std::array<float, 4> rotation;
};
}

#if __has_include(<Anim/PcoVictimTracks.generated.hpp>)
#include <Anim/PcoVictimTracks.generated.hpp>

namespace pco::victim {
namespace {
using RED4ext::CName;
using RED4ext::ResourcePath;
using RED4ext::anim::MetaRig;
using RED4ext::QsTransform;
using tracks::Frame;

// The pinned official port passes the original game's return address to its own pose helper.
constexpr size_t PortStub = 0x3607FC, PortHelper = 0x3BDA00;
constexpr size_t GameCall = 0x1B4278, GameConversion = 0x582B3C;
constexpr size_t ObjectRig = 0x08, ObjectPose = 0x18, ComponentObject = 0x178;
constexpr int CountStages = 6;
constexpr std::array<int, CountStages> ImpactFrames{9, 18, 28, 38, 47, 53};
constexpr uint64_t HeartbeatMs = 220;

struct PoseBuffer {
    QsTransform* bones;
    uint32_t capacity;
    uint32_t count;
};
static_assert(sizeof(PoseBuffer) == 16);
using Convert = size_t (*)(PoseBuffer*, MetaRig*, uintptr_t);
Convert original;
void* hookSite;
const RED4ext::v1::Sdk* services;
RED4ext::v1::PluginHandle plugin;
const RED4ext::CClass* npcClass;
const RED4ext::CClass* animatedClass;
uintptr_t completedReturn;
std::atomic<PoseBuffer*> active;

struct Clip {
    std::span<const Frame> hit, fall;
};

std::optional<Clip> clipFor(ResourcePath rig) {
    if (rig == ResourcePath("base/characters/base_entities/man_base/man_base.rig"))
        return Clip{tracks::MAHit, tracks::MAFall};
    if (rig == ResourcePath("base/characters/base_entities/man_big/man_big.rig"))
        return Clip{tracks::MBHit, tracks::MBFall};
    if (rig == ResourcePath("base/characters/base_entities/woman_base/woman_base.rig"))
        return Clip{tracks::WAHit, tracks::WAFall};
    return std::nullopt;
}

struct Playback {
    uintptr_t owner{};
    PoseBuffer* descriptor{};
    MetaRig* meta{};
    Clip clip{};
    std::array<uint16_t, tracks::JointCount> indices{};
    Frame source{}, visible{};
    int step{}, writtenStep{};
    uint64_t requested{}, heartbeat{}, written{};
    bool blending{};
};
std::mutex lock;
std::optional<Playback> playback;

template<typename T>
T field(const void* ptr, size_t offset) {
    T value{};
    std::memcpy(&value, static_cast<const uint8_t*>(ptr)+offset, sizeof(T));
    return value;
}

bool readable(const void* ptr, size_t size) {
    if (!ptr) return false;
    MEMORY_BASIC_INFORMATION region{};
    if (!VirtualQuery(ptr, &region, sizeof(region)) || region.State != MEM_COMMIT
        || region.Protect & (PAGE_GUARD | PAGE_NOACCESS)) return false;
    const auto offset = reinterpret_cast<uintptr_t>(ptr)-reinterpret_cast<uintptr_t>(region.BaseAddress);
    return offset <= region.RegionSize && size <= region.RegionSize-offset;
}

std::optional<Playback> attach(const RED4ext::ent::Entity& entity) {
    if (entity.status != RED4ext::EntityStatus::Attached) return std::nullopt;
    for (const auto& component : entity.components) {
        if (!component || component->name != CName("root")
            || !component->GetNativeType()->IsA(animatedClass)) continue;
        const auto* animated = static_cast<const RED4ext::ent::AnimatedComponent*>(component.instance);
        const auto clip = clipFor(animated->rig.path);
        if (!clip) return std::nullopt;
        const auto* object = field<void*>(animated, ComponentObject);
        if (!readable(object, ObjectPose+sizeof(void*))) return std::nullopt;
        auto* meta = field<MetaRig*>(object, ObjectRig);
        auto* descriptor = field<PoseBuffer*>(object, ObjectPose);
        if (!readable(meta, sizeof(MetaRig)) || !readable(descriptor, sizeof(PoseBuffer))) return std::nullopt;
        if (meta->boneNames.size < tracks::JointCount || meta->boneNames.size > 2048
            || meta->parentIndeces.size != meta->boneNames.size
            || !readable(meta->boneNames.entries, meta->boneNames.size*sizeof(CName))
            || !readable(meta->parentIndeces.entries, meta->parentIndeces.size*sizeof(int16_t))) return std::nullopt;

        Playback result{};
        result.owner = reinterpret_cast<uintptr_t>(&entity);
        result.descriptor = descriptor;
        result.meta = meta;
        result.clip = *clip;
        for (size_t joint = 0; joint < result.indices.size(); ++joint) {
            const auto found = std::find(meta->boneNames.begin(), meta->boneNames.end(), CName(tracks::Joints[joint]));
            if (found == meta->boneNames.end()) return std::nullopt;
            const auto index = static_cast<uint16_t>(found-meta->boneNames.begin());
            const auto parent = meta->parentIndeces[index];
            if (parent < 0 || static_cast<uint32_t>(parent) >= meta->boneNames.size
                || meta->boneNames[parent] != CName(tracks::Parents[joint])) return std::nullopt;
            result.indices[joint] = index;
        }
        return result;
    }
    return std::nullopt;
}

JointPose mix(const JointPose& a, const JointPose& b, float weight) {
    JointPose result{};
    float dot = 0, length = 0;
    for (size_t k = 0; k < a.position.size(); ++k) result.position[k] = std::lerp(a.position[k], b.position[k], weight);
    for (size_t k = 0; k < a.rotation.size(); ++k) dot += a.rotation[k]*b.rotation[k];
    for (size_t k = 0; k < a.rotation.size(); ++k) {
        const float q = std::lerp(a.rotation[k], dot < 0 ? -b.rotation[k] : b.rotation[k], weight);
        result.rotation[k] = q;
        length += q*q;
    }
    if (length < .01f || !std::isfinite(length)) return b;
    const float reciprocal = 1.f/std::sqrt(length);
    for (auto& q : result.rotation) q *= reciprocal;
    return result;
}

JointPose sample(std::span<const Frame> clip, size_t joint, float frame) {
    const size_t start = std::min(static_cast<size_t>(frame), clip.size()-1);
    const size_t end = std::min(start+1, clip.size()-1);
    return mix(clip[start][joint], clip[end][joint], frame-static_cast<float>(std::floor(frame)));
}

struct Movement { CName bone; uint8_t axis; float amplitude; float phase; };
constexpr Movement Breath[] = {
    {CName("Spine2"), 0, .060f, .0f}, {CName("Spine3"), 0, .115f, .56f},
    {CName("Neck"), 0, -.080f, .70f}, {CName("Neck1"), 2, .055f, 1.33f},
    {CName("Head"), 2, .150f, 1.75f}, {CName("LeftShoulder"), 2, .085f, .0f},
    {CName("RightShoulder"), 2, -.085f, .91f}, {CName("LeftForeArm"), 2, .125f, .0f},
    {CName("RightForeArm"), 2, -.125f, 1.12f}
};

JointPose breathe(JointPose pose, const Movement& movement, float time, int stage) {
    constexpr float tau = 6.283185307f;
    const float phase = movement.phase+static_cast<float>(stage)*.31f;
    const float t = time*tau/2.4f;
    const float offset = .62f*(std::sin(t+phase)-std::sin(phase)) + .14f*(std::sin(2*t-phase)+std::sin(phase));
    const float angle = movement.amplitude*offset*.5f;
    std::array<float, 3> axis{};
    axis[movement.axis] = std::sin(angle);
    const auto [x,y,z,w] = pose.rotation;
    const auto [a,b,c] = axis;
    const float d = std::cos(angle);
    pose.rotation = {w*a+x*d+y*c-z*b, w*b-x*c+y*d+z*a, w*c+x*b-y*a+z*d, w*d-x*a-y*b-z*c};
    return pose;
}

void apply(Playback& state, PoseBuffer& buffer, uint64_t now) {
    if (!buffer.bones || buffer.count > buffer.capacity || buffer.capacity > 2048
        || *std::max_element(state.indices.begin(), state.indices.end()) >= buffer.count) return;
    const bool newStage = state.writtenStep != state.step;
    if (newStage) {
        for (size_t i = 0; i < state.indices.size(); ++i) {
            const auto& joint = buffer.bones[state.indices[i]];
            state.source[i] = state.written ? state.visible[i] : JointPose{
                {joint.Translation.X, joint.Translation.Y, joint.Translation.Z},
                {joint.Rotation.i, joint.Rotation.j, joint.Rotation.k, joint.Rotation.r}};
        }
        state.blending = true;
    }
    const float seconds = static_cast<float>(now-state.requested)*.001f;
    const float weight = std::min(seconds/(state.step == 1 ? .11f : .14f), 1.f);
    const float ease = weight*weight*(3.f-2.f*weight);
    const bool falling = state.step == CountStages;
    const auto index = static_cast<size_t>(state.step-1);
    const int first = ImpactFrames[index]-ImpactFrames.front();
    const int end = falling ? first : ImpactFrames[index+1]-ImpactFrames.front();
    const float frame = falling ? seconds*30.f : std::min(static_cast<float>(end), static_cast<float>(first)+seconds*30.f);
    const float recovery = falling ? 0.f : std::max(0.f, seconds-static_cast<float>(end-first)/30.f);
    for (size_t i = 0; i < state.indices.size(); ++i) {
        auto pose = sample(falling ? state.clip.fall : state.clip.hit, i, frame);
        if (recovery > 0) {
            const CName bone(tracks::Joints[i]);
            const auto movement = std::find_if(std::begin(Breath), std::end(Breath),
                [bone](const Movement& m) { return m.bone == bone; });
            if (movement != std::end(Breath)) pose = breathe(pose, *movement, recovery, state.step);
        }
        if (state.blending) pose = mix(state.source[i], pose, ease);
        auto& native = buffer.bones[state.indices[i]];
        native.Translation.X = pose.position[0];
        native.Translation.Y = pose.position[1];
        native.Translation.Z = pose.position[2];
        native.Rotation = {pose.rotation[0], pose.rotation[1], pose.rotation[2], pose.rotation[3]};
        state.visible[i] = pose;
    }
    state.blending = weight < 1;
    state.written = now;
    state.writtenStep = state.step;
}

size_t beforeConvert(PoseBuffer* descriptor, MetaRig* meta, uintptr_t returnsTo) {
    if (descriptor && descriptor == active.load(std::memory_order_acquire) && returnsTo == completedReturn) {
        std::scoped_lock guard(lock);
        const auto now = GetTickCount64();
        if (playback && playback->descriptor == descriptor && playback->meta == meta
            && now-playback->heartbeat <= HeartbeatMs) apply(*playback, *descriptor, now);
    }
    return original(descriptor, meta, returnsTo);
}

void stop() {
    active.store(nullptr, std::memory_order_release);
    playback.reset();
}

void control(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    RED4ext::Handle<RED4ext::IScriptable> target;
    int32_t phase{};
    RED4ext::GetParameter(frame, &target);
    RED4ext::GetParameter(frame, &phase);
    frame->code++;
    if (!out) return;
    *out = 0;
    if (!hookSite || phase < 0 || phase > CountStages) return;
    std::scoped_lock guard(lock);
    if (phase == 0) { stop(); *out = 2; return; }
    if (!target || !target->GetNativeType()->IsA(npcClass)) return;
    const auto& entity = static_cast<const RED4ext::ent::Entity&>(*target.instance);
    if (entity.status != RED4ext::EntityStatus::Attached) return;
    const auto owner = reinterpret_cast<uintptr_t>(&entity);
    const auto now = GetTickCount64();
    if (playback && (owner != playback->owner || now-playback->heartbeat > HeartbeatMs)) stop();
    if (!playback) {
        if (phase != 1) return;
        playback = attach(entity);
        if (!playback) return;
        active.store(playback->descriptor, std::memory_order_release);
    }
    auto& state = *playback;
    if (phase != state.step && phase != state.step+1) return;
    state.heartbeat = now;
    if (phase != state.step) {
        state.step = phase;
        state.requested = now;
    }
    *out = state.writtenStep == phase && now-state.written < 120 ? 2 : 1;
}
}

bool connect(std::span<const uint8_t> port, RED4ext::v1::PluginHandle owner, const RED4ext::v1::Sdk* sdk) {
    constexpr uint8_t stub[]{0x4c,0x8b,0x04,0x24,0xe9,0xfb,0xd1,0x05,0x00};
    constexpr uint8_t helper[]{0x55,0x41,0x57,0x41,0x56,0x41,0x54,0x56,0x57,0x53,0x48,0x83,0xec,0x30};
    constexpr uint8_t call[]{0xe8,0xbf,0xe8,0x3c,0x00};
    static_assert(GameCall+sizeof(call)+0x3CE8BF == GameConversion);
    const auto* game = reinterpret_cast<const uint8_t*>(GetModuleHandleW(nullptr));
    if (!game || port.size() < PortHelper+sizeof(helper) || !readable(game+GameCall, sizeof(call))
        || std::memcmp(game+GameCall, call, sizeof(call)) != 0
        || std::memcmp(port.data()+PortStub, stub, sizeof(stub)) != 0
        || std::memcmp(port.data()+PortHelper, helper, sizeof(helper)) != 0) return false;
    completedReturn = reinterpret_cast<uintptr_t>(game)+GameCall+sizeof(call);
    services = sdk;
    plugin = owner;
    auto* entry = const_cast<uint8_t*>(port.data()+PortHelper);
    if (!sdk->hooking->Attach(owner, entry, reinterpret_cast<void*>(&beforeConvert), reinterpret_cast<void**>(&original))) return false;
    hookSite = entry;
    return true;
}

bool disconnect() {
    {
        std::scoped_lock guard(lock);
        stop();
    }
    return !hookSite || services->hooking->Detach(plugin, hookSite);
}

bool registerNatives() {
    if (!hookSite) return false;
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti) return false;
    npcClass = rtti->GetClass("gameNPCPuppet");
    animatedClass = rtti->GetClass("entAnimatedComponent");
    if (!npcClass || !animatedClass || !rtti->GetType("handle:IScriptable")) return false;
    constexpr auto name = "PCOMantisVictimPose";
    if (rtti->GetFunction(name)) return true;
    auto* function = RED4ext::CGlobalFunction::Create(name, name, &control);
    if (!function || !function->SetReturnType("Int32") || !function->AddParam("handle:IScriptable", "target")
        || !function->AddParam("Int32", "phase")) return false;
    function->flags = {.isNative=true, .isStatic=true};
    rtti->RegisterFunction(function);
    return rtti->GetFunction(name) == function;
}
}
#else
namespace pco::victim {
bool connect(std::span<const uint8_t>, RED4ext::v1::PluginHandle, const RED4ext::v1::Sdk*) { return false; }
bool disconnect() { return true; }
bool registerNatives() { return false; }
}
#endif
