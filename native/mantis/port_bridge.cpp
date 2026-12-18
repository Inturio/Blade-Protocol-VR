#include "port_bridge.hpp"
#include "carried_hand.hpp"
#include "hold_guard.hpp"
#include "throw_grip.hpp"

#include <RED4ext/Scripting/Natives/Generated/Vector4.hpp>
#include <RED4ext/Scripting/Natives/Generated/ent/EntityID.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <mutex>
#include <span>
#include <string>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace pco::bridge {
namespace {
using RED4ext::Vector4;
using Rows = RED4ext::DynArray<Vector4>;
template<class Out>
using Handler = void (*)(RED4ext::IScriptable*, RED4ext::CStackFrame*, Out*, int64_t);

struct Entry {
    const char* name;
    void* hook;
    const char* owner{};
    std::atomic<void*> original{};
    void** slot{};
    template<class Out>
    void call(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Out* out, int64_t type) {
        reinterpret_cast<Handler<Out>>(original.load(std::memory_order_acquire))(self, stack, out, type);
    }
};

void throwFrame(RED4ext::IScriptable*, RED4ext::CStackFrame*, Rows*, int64_t);
void inputFrame(RED4ext::IScriptable*, RED4ext::CStackFrame*, Rows*, int64_t);
void bonePosition(RED4ext::IScriptable*, RED4ext::CStackFrame*, Vector4*, int64_t);
void boneRotation(RED4ext::IScriptable*, RED4ext::CStackFrame*, Vector4*, int64_t);
void worldPoint(RED4ext::IScriptable*, RED4ext::CStackFrame*, Vector4*, int64_t);
void worldDirection(RED4ext::IScriptable*, RED4ext::CStackFrame*, Vector4*, int64_t);
void rawHand(RED4ext::IScriptable*, RED4ext::CStackFrame*, Vector4*, int64_t);
void spawned(RED4ext::IScriptable*, RED4ext::CStackFrame*, uint64_t*, int64_t);

void slotDetach(RED4ext::IScriptable*, RED4ext::CStackFrame*, bool*, int64_t);
void slotAttach(RED4ext::IScriptable*, RED4ext::CStackFrame*, bool*, int64_t);
void despawned(RED4ext::IScriptable*, RED4ext::CStackFrame*, void*, int64_t);
void vehicleHand(RED4ext::IScriptable*, RED4ext::CStackFrame*, bool*, int64_t);

void weaponLeft(RED4ext::IScriptable*, RED4ext::CStackFrame*, bool*, int64_t);
void throwOn(RED4ext::IScriptable*, RED4ext::CStackFrame*, bool*, int64_t);

enum Index { Throw, Input, BonePosition, BoneRotation, Point, Direction, RawHand, Spawned, Detach, Attach, Despawned, VehicleHand,
    WeaponLeft, ThrowOn };
std::array<Entry, 14> entries{{
    {"VRMeleeThrowFrame", reinterpret_cast<void*>(&throwFrame)},
    {"VRMeleeInputFrame", reinterpret_cast<void*>(&inputFrame)},
    {"VRBoneModelPos", reinterpret_cast<void*>(&bonePosition)},
    {"VRBoneModelRot", reinterpret_cast<void*>(&boneRotation)},
    {"VRWorldToModel", reinterpret_cast<void*>(&worldPoint)},
    {"VRWorldDirToModel", reinterpret_cast<void*>(&worldDirection)},
    {"VRHandRawWorld", reinterpret_cast<void*>(&rawHand)},
    // Le port fait naître par là les copies d'armes pendues aux étuis.
    {"Spawn", reinterpret_cast<void*>(&spawned), "exEntitySpawner"},
    {"VRDetachFromSlot", reinterpret_cast<void*>(&slotDetach)},
    {"VRAttachToSlot", reinterpret_cast<void*>(&slotAttach)},
    {"Despawn", reinterpret_cast<void*>(&despawned), "exEntitySpawner"},
    {"VRVehicleHandBusy", reinterpret_cast<void*>(&vehicleHand)},
    {"VRWeaponInLeftHand", reinterpret_cast<void*>(&weaponLeft)},
    {"VRMeleeThrowEnabled", reinterpret_cast<void*>(&throwOn)},
}};

constexpr float BusyAway = 50.f;
std::mutex lock;
ThrowGrip grip;
CarriedHand carried;
std::atomic<bool> nativeLeft{};
std::atomic<uint64_t> emptyUntil{};
std::atomic<uint32_t> refusedHolds{};
std::array<std::atomic<uint64_t>, 2> busyUntil{};
std::array<uint64_t, 256> births{};
size_t birthCount{};
std::atomic<void*> keptCopy{};
std::atomic<uint64_t> keptUntil{};
std::atomic<bool> orphan{};
// Le port lit une prise d'un trait, sur un seul fil.
thread_local HoldGuard guard;

void throwFrame(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Rows* rows, int64_t type) {
    entries[Throw].call(self, stack, rows, type);
    if (!rows) return;
    std::scoped_lock hold(lock);
    if (rows->Size() < 4) {
        grip.lost();
        return;
    }
    auto& held = (*rows)[2].W;
    held = grip.filter(GetTickCount64(), held);
}

// Arme lâchée : elle reste équipée, mais la main vide ne doit ni siffler ni frapper. W nul : main non suivie.
void inputFrame(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Rows* rows, int64_t type) {
    entries[Input].call(self, stack, rows, type);
    if (rows && rows->Size() >= 5) {
        std::span<Vector4> hands{&(*rows)[0], rows->Size()};
        carried.order(GetTickCount64(), nativeLeft.load(std::memory_order_relaxed), hands);
    }
    if (!rows || rows->Size() < 3 || GetTickCount64() >= emptyUntil.load(std::memory_order_relaxed)) return;
    (*rows)[1].W = 0.f;
    (*rows)[2].W = 0.f;
}

// La main qui porte vraiment la lame, passée d'une main à l'autre par les scripts.
void weaponLeft(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    entries[WeaponLeft].call(self, stack, out, type);
    if (!out) return;
    nativeLeft.store(*out, std::memory_order_relaxed);
    *out = carried.left(GetTickCount64(), *out);
}

// Côté de l'emplacement d'origine, distinct de la main qui porte l'arme.
void nativeSide(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    if (entries[WeaponLeft].original.load(std::memory_order_acquire)) {
        entries[WeaponLeft].call(self, stack, out, type);
        if (out) nativeLeft.store(*out, std::memory_order_relaxed);
    } else {
        stack->code++;
        if (out) *out=nativeLeft.load(std::memory_order_relaxed);
    }
}

void throwOn(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    entries[ThrowOn].call(self, stack, out, type);
    if (out && *out) *out = carried.throws(GetTickCount64(), nativeLeft.load(std::memory_order_relaxed));
}

void bonePosition(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    entries[BonePosition].call(self, stack, out, type);
    guard.bonePosition();
}

void boneRotation(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    entries[BoneRotation].call(self, stack, out, type);
    guard.boneRotation();
}

void worldPoint(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    entries[Point].call(self, stack, out, type);
    if (!out) return;
    const auto before = guard.refused();
    guard.point({out->X, out->Y, out->Z, out->W});
    if (guard.refused() != before) refusedHolds.fetch_add(1, std::memory_order_relaxed);
}

void worldDirection(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    entries[Direction].call(self, stack, out, type);
    if (!out) return;
    HoldGuard::Row row{out->X, out->Y, out->Z, out->W};
    guard.direction(row);
    *out = {row[0], row[1], row[2], row[3]};
}

// Lire un paramètre sans le consommer : la fonction d'origine le relit ensuite.
struct Rewind {
    explicit Rewind(RED4ext::CStackFrame& aStack)
        : stack(aStack), code(aStack.code), data(aStack.data), dataType(aStack.dataType), param(aStack.currentParam) {}
    ~Rewind() {
        stack.code = code;
        stack.data = data;
        stack.dataType = dataType;
        stack.currentParam = param;
    }
    RED4ext::CStackFrame& stack;
    char* code;
    void* data;
    RED4ext::rtti::IType* dataType;
    uint8_t param;
};

// Vrai si l'appel vise la copie d'arme que nous laissons plantée.
bool onKeptCopy(RED4ext::CStackFrame* stack) {
    if (!stack || !keptCopy.load(std::memory_order_relaxed)
        || GetTickCount64() >= keptUntil.load(std::memory_order_relaxed)) return false;
    const Rewind back(*stack);
    RED4ext::Handle<RED4ext::IScriptable> entity;
    RED4ext::GetParameter(stack, &entity);
    return entity && entity.instance == keptCopy.load(std::memory_order_relaxed);
}

// Le port remet à l'étui toute copie qui s'en éloigne : pas celle-là.
void slotDetach(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    if (!onKeptCopy(stack)) return entries[Detach].call(self, stack, out, type);
    RED4ext::Handle<RED4ext::IScriptable> entity;
    RED4ext::GetParameter(stack, &entity);
    stack->code++;
    if (out) *out = false;
}

void slotAttach(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    if (!onKeptCopy(stack)) return entries[Attach].call(self, stack, out, type);
    RED4ext::Handle<RED4ext::IScriptable> entity, component;
    RED4ext::CName slot;
    RED4ext::GetParameter(stack, &entity);
    RED4ext::GetParameter(stack, &component);
    RED4ext::GetParameter(stack, &slot);
    stack->code++;
    if (out) *out = false;
}

// Le port supprime une copie dont l'arme n'est plus équipée. Attachée à un corps, elle l'emporterait avec elle.
void despawned(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, void* out, int64_t type) {
    if (!onKeptCopy(stack)) {
        entries[Despawned].call(self, stack, out, type);
        return;
    }
    RED4ext::Handle<RED4ext::IScriptable> entity;
    RED4ext::GetParameter(stack, &entity);
    stack->code++;
    orphan.store(true, std::memory_order_relaxed);
}

// Une main occupée par une lame plantée est donnée loin des étuis : le port ne range ni ne dégaine avec elle.
// « Non suivie » ne suffit pas : il la compterait à 0 m de l'étui. Nos scripts lisent PCOMantisHandRaw.
void rawHand(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    int32_t side = -1;
    if (stack) {
        const Rewind back(*stack);
        RED4ext::GetParameter(stack, &side);
    }
    entries[RawHand].call(self, stack, out, type);
    if (out && side >= 0 && side <= 1 && GetTickCount64() < busyUntil[side].load(std::memory_order_relaxed)) out->Z += BusyAway;
}

// Avant de ramasser un corps, le port demande si un véhicule tient cette main. Sur un manche planté, elle est prise
// aussi : sinon il soulèverait le cadavre avec la lame, qui n'en sortirait jamais.
void vehicleHand(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, bool* out, int64_t type) {
    int32_t side = -1;
    if (stack) {
        const Rewind back(*stack);
        RED4ext::GetParameter(stack, &side);
    }
    entries[VehicleHand].call(self, stack, out, type);
    if (out && side >= 0 && side <= 1 && GetTickCount64() < busyUntil[side].load(std::memory_order_relaxed)) *out = true;
}

// La vraie place de la main, même occupée.
void trueHand(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, Vector4* out, int64_t type) {
    if (entries[RawHand].original.load(std::memory_order_acquire)) {
        entries[RawHand].call(self, stack, out, type);
        return;
    }
    int32_t side{};
    RED4ext::GetParameter(stack, &side);
    stack->code++;
    if (out) *out = {};
}

void spawned(RED4ext::IScriptable* self, RED4ext::CStackFrame* stack, uint64_t* out, int64_t type) {
    entries[Spawned].call(self, stack, out, type);
    if (!out || !*out) return;
    std::scoped_lock hold(lock);
    births[birthCount++%births.size()] = *out;
}

// Vrai si l'adresse est du code du port, ou de Cyber Engine Tweaks pour la fonction qu'il fournit.
bool knownCode(const void* address, bool tweaks) {
    HMODULE module{};
    return address && GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                         static_cast<const wchar_t*>(address), &module)
        && module == GetModuleHandleW(tweaks ? L"cyber_engine_tweaks.asi" : L"cyberpunkvrport.dll");
}

bool attach(Entry& entry) {
    if (entry.slot) return true;
    auto* rtti = RED4ext::CRTTISystem::Get();
    const RED4ext::CBaseFunction* function{};
    uint32_t index{};
    if (entry.owner) {
        auto* owner = rtti->GetClass(entry.owner);
        if (!owner) return false;
        for (auto* candidate : owner->staticFuncs)
            if (candidate->shortName == entry.name) function = candidate, index = candidate->regIndex;
    } else if (const auto* global = rtti->GetFunction(entry.name)) {
        function = global;
        index = global->regIndex;
    }
    if (!function || !function->flags.isNative || !function->returnType) return false;
    static const RED4ext::UniversalRelocPtr<void*> handlers(RED4ext::Detail::AddressHashes::OpcodeHandlers);
    auto* slot = handlers.GetAddr()+index;
    void* current = *slot;
    if (!knownCode(current, entry.owner != nullptr)) return false;
    entry.original.store(current, std::memory_order_release);
    if (InterlockedCompareExchangePointer(slot, entry.hook, current) != current) return false;
    entry.slot = slot;
    return true;
}

// La fonction d'origine reste appelée : un fil peut encore traverser la nôtre.
bool detach(Entry& entry) {
    if (!entry.slot) return true;
    if (InterlockedCompareExchangePointer(entry.slot, entry.original.load(), entry.hook) != entry.hook) return false;
    entry.slot = nullptr;
    return true;
}

// Profil de repos du port installé, lu une fois et jamais modifié.
// L'ordre publié est fixe même si les lignes du profil ont été déplacées.
constexpr std::array<const char*,19> restNames{"InHandThumb","InHandIndex","InHandMiddle","InHandRing","InHandPinky","HandThumb1","HandIndex1","HandMiddle1","HandRing1","HandPinky1","HandThumb2","HandIndex2","HandMiddle2","HandRing2","HandPinky2","HandIndex3","HandMiddle3","HandRing3","HandPinky3"};
using Rest = std::array<Vector4,restNames.size()>;
Rest loadRest(int side) {
    Rest result{};
    wchar_t exe[32768]{};
    const auto n=GetModuleFileNameW(nullptr,exe,32768);
    if (!n || n>=32768) return {};
    const auto game=std::filesystem::path(exe).parent_path().parent_path().parent_path();
    const std::string prefix=side ? "Right" : "Left";
    std::ifstream file(game/"cyberpunkvrport"/"grips"/("CyberpunkVR_RestGrip_"+prefix+".ini"));
    std::string line;
    for (int i=0;i<100 && std::getline(file,line);++i) {
        std::istringstream row(line);
        row.imbue(std::locale::classic());
        std::string kind,name;
        float x{},y{},z{},w{};
        if (!(row>>kind>>name>>x>>y>>z>>w) || kind!="F") continue;
        const float len=std::sqrt(x*x+y*y+z*z+w*w);
        if (!(len>.90f && len<1.10f)) continue;
        for (size_t j=0;j<restNames.size();++j)
            if (name==prefix+restNames[j]) result[j]={x/len,y/len,z/len,w/len};
    }
    return result;
}

void restGrip(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, Rows* out, int64_t) {
    int32_t side{};
    RED4ext::GetParameter(frame,&side);
    frame->code++;
    if (!out || side<0 || side>1) return;
    static const std::array<Rest,2> rest{loadRest(0),loadRest(1)};
    for (const auto& q:rest[side]) {
        if (q.X==0 && q.Y==0 && q.Z==0 && q.W==0) return;
    }
    for (const auto& q:rest[side]) out->PushBack(q);
}

// Main vide pendant `seconds` : à redire tant que l'arme est hors de la main.
void handEmpty(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    float seconds{};
    RED4ext::GetParameter(frame, &seconds);
    frame->code++;
    const bool valid = std::isfinite(seconds) && seconds >= 0.f && seconds <= 1.f;
    if (valid) emptyUntil.store(seconds > 0.f ? GetTickCount64()+uint64_t(seconds*1000.f) : 0, std::memory_order_relaxed);
    if (out) *out = valid && entries[Input].slot;
}

// Main prise par une lame plantée pendant `seconds` : le port ne range ni ne dégaine avec elle.
void handBusy(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side{};
    float seconds{};
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &seconds);
    frame->code++;
    const bool valid = side >= 0 && side <= 1 && std::isfinite(seconds) && seconds >= 0.f && seconds <= 1.f;
    if (valid) busyUntil[side].store(seconds > 0.f ? GetTickCount64()+uint64_t(seconds*1000.f) : 0, std::memory_order_relaxed);
    if (out) *out = valid && entries[RawHand].slot;
}

// Lame portée par la main `side` (0 gauche, 1 droite) pendant `seconds`, quelle que soit celle que le jeu croit.
void carrySide(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t side{};
    float seconds{};
    RED4ext::GetParameter(frame, &side);
    RED4ext::GetParameter(frame, &seconds);
    frame->code++;
    const bool valid = std::isfinite(seconds) && seconds >= 0.f && seconds <= 1.f;
    const bool ready = entries[WeaponLeft].slot && entries[Input].slot && entries[ThrowOn].slot;
    if (valid && ready) carried.take(side, seconds > 0.f ? GetTickCount64()+uint64_t(seconds*1000.f) : 0);
    else carried.take(-1,0);
    if (out) *out = valid && ready;
}

// Entités nées par exEntitySpawner, les dernières d'abord.
void portCopies(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::DynArray<RED4ext::ent::EntityID>* out, int64_t) {
    frame->code++;
    if (!out) return;
    out->Clear();
    std::scoped_lock hold(lock);
    for (size_t i = 0; i < std::min(birthCount, births.size()); ++i)
        out->PushBack(RED4ext::ent::EntityID{births[(birthCount-1-i)%births.size()]});
}

// Vrai une fois si le port a voulu supprimer la copie réservée : à nous de le faire.
void copyOrphan(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    frame->code++;
    const bool was = orphan.exchange(false, std::memory_order_relaxed);
    if (out) *out = was;
}

// Réserve la copie d'étui `entity` pendant `seconds` : le port ne la remet plus à sa place.
void keepCopy(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    RED4ext::Handle<RED4ext::IScriptable> entity;
    float seconds{};
    RED4ext::GetParameter(frame, &entity);
    RED4ext::GetParameter(frame, &seconds);
    frame->code++;
    const bool valid = entity && std::isfinite(seconds) && seconds >= 0.f && seconds <= 1.f
        && entries[Detach].slot && entries[Attach].slot;
    if (valid) {
        keptCopy.store(seconds > 0.f ? entity.instance : nullptr, std::memory_order_relaxed);
        keptUntil.store(GetTickCount64()+uint64_t(seconds*1000.f), std::memory_order_relaxed);
    }
    if (out) *out = valid;
}

// Lectures de prise refusées depuis le lancement, -1 si la garde n'est pas en place.
void holdsRefused(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    frame->code++;
    const bool ready = entries[BonePosition].slot && entries[BoneRotation].slot && entries[Point].slot && entries[Direction].slot;
    if (out) *out = ready ? int32_t(refusedHolds.load(std::memory_order_relaxed)) : -1;
}
}

bool connect(RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk) {
    bool all = true;
    for (auto& entry : entries) {
        if (entry.slot) continue;
        const bool ok = attach(entry);
        all = all && ok;
        const auto line = std::string("Port call ")+entry.name+(ok ? " followed" : " left alone: not found where expected");
        ok ? sdk->logger->Info(plugin, line.c_str()) : sdk->logger->Warn(plugin, line.c_str());
    }
    return all;
}

bool disconnect() {
    bool all = true;
    for (auto& entry : entries) all = detach(entry) && all;
    return all;
}

bool registerNatives() {
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti) return false;
    if (!rtti->GetFunction("PCOMantisRestGrip")) {
        auto* rest = RED4ext::CGlobalFunction::Create("PCOMantisRestGrip", "PCOMantisRestGrip", &restGrip);
        if (!rest || !rest->SetReturnType("array:Vector4") || !rest->AddParam("Int32", "side")) return false;
        rest->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(rest);
    }
    if (!rtti->GetFunction("PCOMantisHandEmpty")) {
        auto* empty = RED4ext::CGlobalFunction::Create("PCOMantisHandEmpty", "PCOMantisHandEmpty", &handEmpty);
        if (!empty || !empty->SetReturnType("Bool") || !empty->AddParam("Float", "seconds")) return false;
        empty->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(empty);
    }
    if (!rtti->GetFunction("PCOMantisHandRaw")) {
        auto* raw = RED4ext::CGlobalFunction::Create("PCOMantisHandRaw", "PCOMantisHandRaw", &trueHand);
        if (!raw || !raw->SetReturnType("Vector4") || !raw->AddParam("Int32", "right")) return false;
        raw->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(raw);
    }
    if (!rtti->GetFunction("PCOMantisHandBusy")) {
        auto* busy = RED4ext::CGlobalFunction::Create("PCOMantisHandBusy", "PCOMantisHandBusy", &handBusy);
        if (!busy || !busy->SetReturnType("Bool") || !busy->AddParam("Int32", "side") || !busy->AddParam("Float", "seconds")) return false;
        busy->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(busy);
    }
    if (!rtti->GetFunction("PCOMantisNativeLeft")) {
        auto* native = RED4ext::CGlobalFunction::Create("PCOMantisNativeLeft", "PCOMantisNativeLeft", &nativeSide);
        if (!native || !native->SetReturnType("Bool")) return false;
        native->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(native);
    }
    if (!rtti->GetFunction("PCOMantisCarrySide")) {
        auto* carry = RED4ext::CGlobalFunction::Create("PCOMantisCarrySide", "PCOMantisCarrySide", &carrySide);
        if (!carry || !carry->SetReturnType("Bool") || !carry->AddParam("Int32", "side") || !carry->AddParam("Float", "seconds")) return false;
        carry->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(carry);
    }
    if (!rtti->GetFunction("PCOMantisKeepCopy")) {
        auto* keep = RED4ext::CGlobalFunction::Create("PCOMantisKeepCopy", "PCOMantisKeepCopy", &keepCopy);
        if (!keep || !keep->SetReturnType("Bool") || !keep->AddParam("handle:entEntity", "entity") || !keep->AddParam("Float", "seconds")) return false;
        keep->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(keep);
    }
    if (!rtti->GetFunction("PCOMantisCopyOrphan")) {
        auto* lost = RED4ext::CGlobalFunction::Create("PCOMantisCopyOrphan", "PCOMantisCopyOrphan", &copyOrphan);
        if (!lost || !lost->SetReturnType("Bool")) return false;
        lost->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(lost);
    }
    if (!rtti->GetFunction("PCOMantisPortCopies")) {
        auto* copies = RED4ext::CGlobalFunction::Create("PCOMantisPortCopies", "PCOMantisPortCopies", &portCopies);
        if (!copies || !copies->SetReturnType("array:entEntityID")) return false;
        copies->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(copies);
    }
    if (!rtti->GetFunction("PCOMantisHoldsRefused")) {
        auto* refused = RED4ext::CGlobalFunction::Create("PCOMantisHoldsRefused", "PCOMantisHoldsRefused", &holdsRefused);
        if (!refused || !refused->SetReturnType("Int32")) return false;
        refused->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(refused);
    }
    return true;
}
}
