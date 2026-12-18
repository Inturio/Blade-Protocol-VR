#include "playback.hpp"
#include "port_layout.hpp"
#include "port_resolver.hpp"
#include "body_bridge.hpp"
#include "climb_bridge.hpp"
#include "port_bridge.hpp"
#include "physx_probe.hpp"
#include "game_layout.hpp"

#include <Windows.h>
#include <bcrypt.h>
#include <intrin.h>
#include <RED4ext/RED4ext.hpp>
#include <RED4ext/CNamePool.hpp>
#include <RED4ext/GameStates.hpp>
#include <RED4ext/Scripting/Natives/entSkinnedMeshComponent.hpp>
#include <RED4ext/Scripting/Natives/Generated/mesh/MeshAppearance.hpp>

#include <atomic>
#include <filesystem>
#include <fstream>
#include <limits>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace {
using RED4ext::v1::PluginHandle;
using RED4ext::v1::Sdk;
using FkHook = void (*)(pco::Bone*, int32_t);
using CopyHook = void* (*)(void*, const void*, size_t);
PluginHandle plugin;
const Sdk* services;
HMODULE portModule;
uintptr_t portBase;
FkHook originalFk;
CopyHook originalCopy;
std::atomic_bool installed = false;
std::atomic_bool poseReached = false;
std::atomic_bool poseRejected = false;
std::atomic_bool poseReported = false;
std::atomic_bool rejectionReported = false;
std::atomic<uint64_t> closedFrameTime = 0;
std::atomic<uint64_t> finisherContactMuteUntil = 0;
std::atomic<uint64_t> impaleContactMute = 0;
const RED4ext::CClass* skinnedMeshClass;
std::mutex commandLock;
std::optional<std::array<pco::Blade, 2>> command;
uint64_t commandTime;
std::array<pco::physx::BladeSpring, 2> bladeSprings{};
thread_local std::optional<std::array<pco::Blade, 2>> frameCommand;
thread_local bool wristCorrectionPassed;

struct CombatFrame {
    pco::FrameHeader header;
    struct Point { float x, y, z; };
    Point points[2][46];
    Point origin, wrists[2];
    float rotations[2][4];
    float extension[2];
    uint32_t epoch;
    uint64_t stamp;
};
static_assert(offsetof(CombatFrame, origin) == 1116 && offsetof(CombatFrame, stamp) == 1200);
static_assert(sizeof(CombatFrame) == pco::NativeFrameBytes);
std::optional<CombatFrame> finisherFrame;
uint64_t finisherFrameReceived{};
std::mutex finisherFrameLock;
struct BladeVisualPose {
    pco::physx::Vec3 position{};
    pco::physx::Quat rotation{};
    uint64_t stamp{};
};
std::mutex visualPoseLock;
std::array<BladeVisualPose, 2> visualPoses;
pco::PortLayout dynamicPort{};
std::string dynamicVersionLabel;
std::string portResolveDiag;

std::string shaPrefixHex(const std::array<uint8_t, 32>& digest) {
    static constexpr char hex[] = "0123456789abcdef";
    std::string out;
    out.reserve(16);
    for (size_t i = 0; i < 8; ++i) {
        out.push_back(hex[digest[i] >> 4]);
        out.push_back(hex[digest[i] & 0x0fu]);
    }
    return out;
}

std::span<const uint8_t> mappedModuleImage(HMODULE module) {
    const auto* base = reinterpret_cast<const uint8_t*>(module);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < 0 || dos->e_lfanew > 4096) return {};
    const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    if (pe->Signature != IMAGE_NT_SIGNATURE || pe->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64) return {};
    return std::span(base, pe->OptionalHeader.SizeOfImage);
}

bool matchesOfficialFile(HMODULE module) {
    portResolveDiag.clear();
    std::wstring path(32768, L'\0');
    const auto length = GetModuleFileNameW(module, path.data(), static_cast<DWORD>(path.size()));
    if (!length || length >= path.size()) return false;
    path.resize(length);
    const std::filesystem::path file(path);
    if (_wcsicmp(file.parent_path().filename().c_str(), L"cyberpunkvrport") != 0) {
        portResolveDiag = "port DLL is not in cyberpunkvrport directory";
        return false;
    }
    std::ifstream input(file, std::ios::binary | std::ios::ate);
    if (!input) return false;
    const auto size = input.tellg();
    if (size <= 0 || size > 100 * 1024 * 1024) return false;
    std::vector<uint8_t> bytes(static_cast<size_t>(size));
    input.seekg(0);
    if (!input.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()))) return false;
    std::array<uint8_t, 32> digest{};
    const auto status = BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes.data(),
                                   static_cast<ULONG>(bytes.size()), digest.data(), static_cast<ULONG>(digest.size()));
    if (!BCRYPT_SUCCESS(status)) return false;
    if (const auto* port = pco::portBySha(digest)) {
        pco::usePort(*port);
        return true;
    }
    // Repli multi-versions : si le port VR a été mis à jour, résoudre dynamiquement les 26 points d'accroche
    // à partir de l'image PE chargée, avec unicité stricte et vérification complète avant tout hook.
    const auto image = mappedModuleImage(module);
    if (image.empty()) {
        portResolveDiag = "invalid PE image for dynamic resolution (sha256=" + shaPrefixHex(digest) + ")";
        return false;
    }
    std::string diag;
    if (!pco::resolvePortDynamic(image, dynamicPort, diag)) {
        portResolveDiag = "dynamic resolution failed for sha256=" + shaPrefixHex(digest) + ": " + diag;
        return false;
    }
    dynamicPort.sha256 = digest;
    dynamicVersionLabel = "auto-resolved (sha256:" + shaPrefixHex(digest) + ")";
    dynamicPort.version = dynamicVersionLabel.c_str();
    pco::usePort(dynamicPort);
    return true;
}

std::span<const uint8_t> loadedCode(HMODULE module) {
    const auto image = mappedModuleImage(module);
    if (image.empty() || image.size() < pco::RigParents + pco::MaxRigBones * sizeof(int16_t)) return {};
    if (!pco::poseMatches(image)) return {};
    if (pco::RecomputeFk + sizeof(pco::RecomputeFkPrefix) + 7 > image.size()
        || pco::CopyFrame + pco::CopyEntry.size() > image.size()) return {};
    if (std::memcmp(image.data() + pco::RecomputeFk, pco::RecomputeFkPrefix, sizeof(pco::RecomputeFkPrefix)) != 0
        || !pco::hasSubRsp(image, pco::RecomputeFk + sizeof(pco::RecomputeFkPrefix))
        || std::memcmp(image.data() + pco::CopyFrame, pco::CopyEntry.data(), pco::CopyEntry.size()) != 0) return {};
    return image;
}

__declspec(noinline) void recompute(pco::Bone* pose, int32_t count) {
    const auto caller = reinterpret_cast<uintptr_t>(_ReturnAddress());
    if (caller == portBase + pco::MantisFkCall + pco::RelativeCallBytes) {
        frameCommand.reset();
        wristCorrectionPassed = false;
        if (installed.load(std::memory_order_acquire) && pose && count > 0
            && static_cast<size_t>(count) <= pco::MaxRigBones) {
            std::optional<std::array<pco::Blade, 2>> snapshot;
            {
                std::scoped_lock lock(commandLock);
                const auto age = GetTickCount64() - commandTime;
                if (age <= 300) snapshot = command;
                if (snapshot && age > 120) for (auto& blade : *snapshot) blade.motion = {};
            }
            if (snapshot) {
                const auto* indices = reinterpret_cast<const int32_t*>(portBase + pco::DeploymentIndices);
                const auto* parents = reinterpret_cast<const int16_t*>(portBase + pco::RigParents);
                const auto& scale = *reinterpret_cast<const std::array<float, 2>*>(portBase + pco::DeploymentScale);
                if (pco::applyPose({pose, static_cast<size_t>(count)},
                                   std::span<const int32_t, pco::BoneCount>(indices, pco::BoneCount),
                                   {parents, static_cast<size_t>(count)}, *snapshot, scale)) {
                    frameCommand = snapshot;
                } else {
                    poseRejected.store(true, std::memory_order_relaxed);
                }
            }
        }
    } else if (caller == portBase + pco::FinalMantisFkCall + pco::RelativeCallBytes) {
        wristCorrectionPassed = frameCommand.has_value();
        originalFk(pose, count);
        if (pco::physx::available() && pose && count > 0 && static_cast<size_t>(count) <= pco::MaxRigBones) {
            const auto* indices = reinterpret_cast<const int32_t*>(portBase + pco::DeploymentIndices);
            const auto* parents = reinterpret_cast<const int16_t*>(portBase + pco::RigParents);
            const auto* fkPos = reinterpret_cast<const float(*)[3]>(portBase + pco::FkPositions);
            const auto* fkRot = reinterpret_cast<const float(*)[4]>(portBase + pco::FkRotations);
            const auto& scale = *reinterpret_cast<const std::array<float, 2>*>(portBase + pco::DeploymentScale);
            const auto nowMs = GetTickCount64();
            std::array<BladeVisualPose, 2> samples{};
            for (int32_t side = 0; side < 2; ++side) {
                const size_t baseIdx = static_cast<size_t>(side) * pco::ArmJointCount;
                const int32_t suspIdx = indices[baseIdx + 0];
                const int32_t blade2Idx = indices[baseIdx + pco::EdgeBase];
                const int32_t blade3Idx = indices[baseIdx + pco::EdgeCarrier];
                const int32_t blade5Idx = indices[baseIdx + pco::EdgeTip];
                if (suspIdx < 0 || suspIdx >= count || blade2Idx < 0 || blade2Idx >= count
                    || blade3Idx < 0 || blade3Idx >= count || blade5Idx < 0 || blade5Idx >= count) continue;
                const int32_t foreArmIdx = parents[suspIdx];
                if (foreArmIdx < 0 || foreArmIdx >= count) continue;
                const pco::physx::Vec3 fa{fkPos[foreArmIdx][0], fkPos[foreArmIdx][1], fkPos[foreArmIdx][2]};
                // Remonte la chaîne des parents depuis LeftForeArm/RightForeArm en sautant les os intermédiaires
                // (twist/roll) jusqu'à atteindre la vraie épaule LeftArm/RightArm (>= 16 cm du coude).
                int32_t upperArmIdx = parents[foreArmIdx];
                for (int hop = 0; hop < 6 && upperArmIdx >= 0 && upperArmIdx < count; ++hop) {
                    const pco::physx::Vec3 cand{fkPos[upperArmIdx][0], fkPos[upperArmIdx][1], fkPos[upperArmIdx][2]};
                    if (pco::physx::len3(cand - fa) >= .16f) break;
                    upperArmIdx = parents[upperArmIdx];
                }
                const bool fullyOpen = !frameCommand || (*frameCommand)[side].extension == 1.f;
                const pco::physx::Vec3 sh = (upperArmIdx >= 0 && upperArmIdx < count)
                    ? pco::physx::Vec3{fkPos[upperArmIdx][0], fkPos[upperArmIdx][1], fkPos[upperArmIdx][2]}
                    : pco::physx::Vec3{std::numeric_limits<float>::quiet_NaN(), 0.f, 0.f};
                const pco::physx::Vec3 b2p{fkPos[blade2Idx][0], fkPos[blade2Idx][1], fkPos[blade2Idx][2]};
                const pco::physx::Vec3 b3p{fkPos[blade3Idx][0], fkPos[blade3Idx][1], fkPos[blade3Idx][2]};
                const pco::physx::Vec3 b5p{fkPos[blade5Idx][0], fkPos[blade5Idx][1], fkPos[blade5Idx][2]};
                const pco::physx::Quat b3q{fkRot[blade3Idx][0], fkRot[blade3Idx][1], fkRot[blade3Idx][2], fkRot[blade3Idx][3]};
                if (fullyOpen && pco::physx::finite3(b3p) && pco::physx::finiteQ(b3q)) samples[side] = {b3p, b3q, nowMs};
                // Keep the visual sample articulated, but never train wrist calibration on it.
                auto neutralP = b3p;
                auto neutralQ = b3q;
                if (frameCommand) (*frameCommand)[side].motion.transform(side,scale[side],neutralP,neutralQ,true);
                pco::physx::publishForearmCalibration(side, sh, fa, b2p, neutralP, b5p, neutralQ, scale[side], fullyOpen, nowMs);
            }
            std::scoped_lock lock(visualPoseLock);
            visualPoses = samples;
        }
        return;
    } else if (caller == portBase + pco::SyncLegShadowsFkCall + pco::RelativeCallBytes) {
        // Hybrid uses the player's leg pass without publishing a dual Mantis wrist pose.
        // feet() validates the current player, traversal command and leg hierarchy independently.
        originalFk(pose, count);
        if (installed.load(std::memory_order_acquire)) {
            const bool arms=pco::climb::support(pose,count);
            if (pco::climb::feet(pose,count) || arms) originalFk(pose,count);
        }
        return;
    }
    originalFk(pose, count);
}

__declspec(noinline) void* publish(void* dst, const void* src, size_t size) {
    const auto caller = reinterpret_cast<uintptr_t>(_ReturnAddress());
    if (size == pco::NativeFrameBytes && pco::publishReturn(caller - portBase)) {
        const auto* hdr = static_cast<const pco::FrameHeader*>(src);
        if (wristCorrectionPassed && frameCommand && hdr->family == 2) {
            // The port owns this stack frame and holds its publication lock across the copy.
            pco::filterContacts(*const_cast<pco::FrameHeader*>(static_cast<const pco::FrameHeader*>(src)), *frameCommand);
            const auto now = GetTickCount64();
            const auto impaleMute = impaleContactMute.load(std::memory_order_relaxed);
            const auto muted = now < finisherContactMuteUntil.load(std::memory_order_relaxed) ? 3u
                : (now < (impaleMute >> 2) ? static_cast<unsigned>(impaleMute & 3u) : 0u);
            if (muted != 0) {
                std::scoped_lock lock(finisherFrameLock);
                auto& sample = finisherFrame.emplace();
                std::memcpy(&sample, src, sizeof(sample));
                finisherFrameReceived = now;
                // Copie complète pour Mantis, même si le port doit ignorer le bras qui retient un PNJ.
                auto* header = const_cast<pco::FrameHeader*>(static_cast<const pco::FrameHeader*>(src));
                for (unsigned side = 0; side < 2; ++side) {
                    if ((muted & (1u << side)) != 0) header->count[side] = 0;
                }
            }
            const auto& blades = *frameCommand;
            closedFrameTime.store(blades[0].extension == 0.0f && blades[1].extension == 0.0f
                                      ? GetTickCount64() : 0, std::memory_order_relaxed);
            poseReached.store(true, std::memory_order_relaxed);
        }
        frameCommand.reset();
        wristCorrectionPassed = false;
    }
    return originalCopy(dst, src, size);
}

void finisherContacts(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    bool claimed{};
    RED4ext::GetParameter(frame, &claimed);
    frame->code++;
    const auto available = installed.load(std::memory_order_acquire);
    if (available) finisherContactMuteUntil.store(GetTickCount64()+(claimed ? 280 : 230), std::memory_order_relaxed);
    if (out) *out = available;
}

void impaleContacts(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    int32_t mask = 0;
    RED4ext::GetParameter(frame, &mask);
    frame->code++;
    const bool ready = installed.load(std::memory_order_acquire);
    if (ready) {
        const auto sides = static_cast<uint64_t>(mask) & 3u;
        impaleContactMute.store(sides ? ((GetTickCount64() + 180) << 2) | sides : 0u, std::memory_order_relaxed);
    }
    if (out) *out = ready;
}

void readFinisherFrame(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::DynArray<RED4ext::Vector4>* out, int64_t) {
    frame->code++;
    if (!out) return;
    out->Clear();
    const auto now = GetTickCount64();
    std::scoped_lock lock(finisherFrameLock);
    if (!finisherFrame || now-finisherFrameReceived > 150
        || (now >= finisherContactMuteUntil.load(std::memory_order_relaxed)
            && now >= (impaleContactMute.load(std::memory_order_relaxed) >> 2))) return;
    const auto& sample = *finisherFrame;
    const auto push = [&](CombatFrame::Point p, float w) { out->PushBack({p.x,p.y,p.z,w}); };
    const auto& count = sample.header.count;
    out->PushBack({2.f, static_cast<float>(count[0]), static_cast<float>(count[1]), static_cast<float>(sample.epoch)});
    push(sample.origin, static_cast<float>(sample.stamp & 0xFFFFFF));
    for (const auto wrist : sample.wrists) push(wrist, 1.f);
    for (const auto& q : sample.rotations) out->PushBack({q[0],q[1],q[2],q[3]});
    for (size_t side = 0; side < 2; ++side) {
        if (count[side] == 2) for (size_t point = 0; point < 2; ++point) push(sample.points[side][point], 1.f);
    }
}

void readBladeVisualPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::DynArray<RED4ext::Vector4>* out, int64_t) {
    frame->code++;
    if (!out) return;
    out->Clear();
    float origin[3]{}, rotation[4]{};
    if (!pco::climb::readBodyFrame(origin, rotation)) return;
    const pco::physx::Vec3 body{origin[0], origin[1], origin[2]};
    const pco::physx::Quat orient{rotation[0], rotation[1], rotation[2], rotation[3]};
    const auto now = GetTickCount64();
    std::scoped_lock lock(visualPoseLock);
    for (const auto& pose : visualPoses) {
        if (pose.stamp == 0 || now - pose.stamp > 120) {
            out->PushBack({0.f, 0.f, 0.f, 0.f});
            out->PushBack({0.f, 0.f, 0.f, 1.f});
            continue;
        }
        const auto pos = body + pco::physx::qrot(orient, pose.position);
        auto rot = pco::physx::qmul(orient, pose.rotation);
        const bool valid = pco::physx::qnorm(rot);
        out->PushBack({pos.x, pos.y, pos.z, valid ? 1.f : 0.f});
        out->PushBack({rot.x, rot.y, rot.z, rot.w});
    }
}

void readReady(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    frame->code++;
    if (out) *out = installed.load(std::memory_order_acquire);
}

RED4ext::Handle<RED4ext::ent::IComponent> readSkinComponent(RED4ext::CStackFrame* frame) {
    RED4ext::Handle<RED4ext::ent::IComponent> component;
    RED4ext::GetParameter(frame, &component);
    frame->code++;
    if (!component || !component->owner || !skinnedMeshClass) return {};
    const auto* type = component->GetNativeType();
    if (!type || !type->IsA(skinnedMeshClass)) return {};
    const auto* mesh = static_cast<const RED4ext::ent::SkinnedMeshComponent*>(component.instance);
    if (!mesh->meshHandle || mesh->meshHandle->path != mesh->mesh.path) return {};
    return component;
}

void readMeshReady(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    const auto component = readSkinComponent(frame);
    if (out) *out = static_cast<bool>(component);
}

// Contrôle des groupes demandés sur le maillage effectivement chargé.
// Une valeur positive mesure les groupes exploitables, jamais les pixels visibles.
void hybridGroups(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    const auto component = readSkinComponent(frame);
    if (!out) return;
    *out = -1;
    if (!component) return;
    const auto* mesh = static_cast<const RED4ext::ent::SkinnedMeshComponent*>(component.instance);
    const auto resource = mesh->meshHandle;
    const auto look = mesh->appearanceHandle;
    if (!resource || !resource->renderResource || !mesh->renderProxy) return;
    if (!look) { *out = -2; return; }
    const auto& chunks = resource->renderResource->chunks;
    auto mask = mesh->chunkMask;
    int32_t count = 0;
    for (uint32_t i = 0; mask; ++i, mask >>= 1) {
        if (!(mask & 1)) continue;
        if (i >= chunks.size() || i >= look->chunkMaterials.size() || chunks[i].numIndices < 3) {
            *out = -3;
            return;
        }
        ++count;
    }
    *out = look->name == mesh->meshAppearance ? count : -4;
}

void canRevealSleeve(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    const auto component = readSkinComponent(frame);
    if (!out) return;
    // CP2077 2.50 IVisualComponent dissolve path (0x3D1CD8), non revérifié en 2.51. Leave the engine's visibility reasons alone.
    const auto* bytes = reinterpret_cast<const uint8_t*>(component.instance);
    *out = bytes && (bytes[0x88] & 2) != 0 && bytes[0x12c] == 0 && bytes[0x134] == 0;
}

// Le port remplace la lecture IRenderProxy+0x9d par un saut vers son relais (WeaponPlane), ou par la variante « scène ».
// Le décalage 0x9d n'est lu que si le site du build en cours est dans l'un des trois états connus.
bool verifiedPlaneLayout() {
    const auto* game = pco::gameAt(GetModuleHandleW(nullptr));
    const auto* image = reinterpret_cast<const uint8_t*>(GetModuleHandleW(nullptr));
    if (!game || !image) return false;
    const auto original = game->planeOriginal;
    const auto scene = game->planeScene;
    const auto selector = game->planeSelector;
    const auto* site = image+game->planeSite;
    if (std::memcmp(site, original.data(), original.size()) == 0 || std::memcmp(site, scene.data(), scene.size()) == 0) {
        return true;
    }
    if (site[0] != 0xe9) return false;
    for (size_t i = 5; i < original.size(); ++i) {
        if (site[i] != 0x90) return false;
    }
    int32_t jump{};
    std::memcpy(&jump, site+1, sizeof(jump));
    const auto address = reinterpret_cast<uintptr_t>(site+5)+jump;
    const auto* stub = reinterpret_cast<const uint8_t*>(address);
    MEMORY_BASIC_INFORMATION region{};
    if (!VirtualQuery(stub, &region, sizeof(region)) || region.State != MEM_COMMIT || (region.Protect & PAGE_GUARD)
        || !(region.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY))) return false;
    const auto stubSize = original.size()+selector.size()+sizeof(int32_t);
    const auto regionEnd = reinterpret_cast<uintptr_t>(region.BaseAddress)+region.RegionSize;
    if (address > regionEnd || regionEnd-address < stubSize
        || std::memcmp(stub, original.data(), original.size()) != 0
        || std::memcmp(stub+original.size(), selector.data(), selector.size()) != 0) return false;
    std::memcpy(&jump, stub+stubSize-sizeof(jump), sizeof(jump));
    return address+stubSize+jump == reinterpret_cast<uintptr_t>(site+original.size());
}

void readSleevePlane(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    const auto component = readSkinComponent(frame);
    if (!out) return;
    *out = -1;
    if (!component || (reinterpret_cast<const uint8_t*>(component.instance)[0x88] & 2) == 0) return;
    if (!verifiedPlaneLayout()) { *out = -2; return; }
    const auto* mesh = static_cast<const RED4ext::ent::SkinnedMeshComponent*>(component.instance);
    const auto proxy = mesh->renderProxy;
    if (!proxy) return;
    // CP2077 2.50 IRenderProxy plane, verified by the port's WeaponPlane diagnostics.
    const auto plane = reinterpret_cast<const uint8_t*>(proxy.GetPtr())[0x9d];
    if (plane == 0 || plane == 2) *out = plane;
}

void readClosed(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    frame->code++;
    const uint64_t stamp = closedFrameTime.load(std::memory_order_relaxed);
    if (out) *out = stamp && GetTickCount64() - stamp <= 150;
}

int32_t commitPose(float left, bool closeLeft, float right, bool closeRight,
                   float amount, float response, int32_t modeL, int32_t modeR) {
    if (!installed.load(std::memory_order_acquire)) return -1;
    if (poseReached.load(std::memory_order_relaxed) && !poseReported.exchange(true)) {
        services->logger->Info(plugin, "Mantis animated pose and contact mask published in the same frame");
    }
    if (poseRejected.load(std::memory_order_relaxed) && !rejectionReported.exchange(true)) {
        services->logger->Warn(plugin, "Mantis animation skipped a rig with unresolved or invalid joints");
    }
    using namespace pco::physx;
    const bool release = left == -1.f && right == -1.f;
    if (!release && !(left >= 0.f && left <= 1.f && right >= 0.f && right <= 1.f)) return -1;
    if (!(amount >= 0.f && amount <= 1.f && response >= 0.f && response <= 1.f)
        || modeL < 0 || modeL > 3 || modeR < 0 || modeR > 3) return -1;
    std::scoped_lock lock(commandLock);
    const auto now = GetTickCount64();
    auto blades = std::array{pco::Blade{left,closeLeft}, pco::Blade{right,closeRight}};
    int32_t status = 0;
    for (int32_t side = 0; side < 2; ++side) {
        auto mode = static_cast<MotionMode>(side == 0 ? modeL : modeR);
        auto& spring = bladeSprings[side];
        const float extension = blades[side].extension;
        if (blades[side].closingClip && extension > .72f && extension < 1.f
            && amount > 0.f && now-spring.last <= 120 && spring.pose.active()) {
            // Blend into the existing retract clip without jumping to full reach on its first frame.
            const float f = pco::ease((extension-.72f)/.28f);
            const auto pose = spring.pose;
            blades[side].motion = {pose.pitch*f,pose.yaw*f,pose.travel*f};
            publishArticulation(side,{},now); // the port already masks the closing blade
            continue;
        }
        if (extension != 1.f || amount == 0.f) mode = MotionMode::Off;
        if (mode != MotionMode::Off && isImpaling(side)) mode = MotionMode::Hold;
        const auto sample = mode == MotionMode::Off || mode == MotionMode::Hold
            ? ArmSample{} : readArmSample(side,now);
        if (spring.step(side,mode,sample,amount,response,now)) status |= 1 << side;
        blades[side].motion = spring.pose;
        if (spring.pose.active()) status |= 4 << side;
        publishArticulation(side,spring.pose,now);
    }
    if (release) {
        command.reset();
        closedFrameTime.store(0, std::memory_order_relaxed);
    } else {
        command = blades;
        commandTime = now;
    }
    return status;
}

void setPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, bool* out, int64_t) {
    float left{}, right{};
    bool closeLeft{}, closeRight{};
    RED4ext::GetParameter(frame, &left);
    RED4ext::GetParameter(frame, &closeLeft);
    RED4ext::GetParameter(frame, &right);
    RED4ext::GetParameter(frame, &closeRight);
    frame->code++;
    const auto result = commitPose(left,closeLeft,right,closeRight,0.f,0.f,0,0);
    if (out) *out = result >= 0;
}

// The free arm has a separate, baked blade mesh and no Mantis VRIK calibration.
// Consume its live shoulder/wrist slots without publishing a normal arm command.
void hybridMotion(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    using namespace pco::physx;
    int32_t side{}, mode{};
    RED4ext::Vector4 wrist{}, mount{}, tuning{};
    RED4ext::GetParameter(frame,&side);
    RED4ext::GetParameter(frame,&mode);
    RED4ext::GetParameter(frame,&wrist);
    RED4ext::GetParameter(frame,&mount);
    RED4ext::GetParameter(frame,&tuning);
    frame->code++;
    if (!out) return;
    *out = {0.f,0.f,0.f,0.f};
    if (!installed.load(std::memory_order_acquire) || side<0 || side>1 || mode<0 || mode>3) return;
    static std::array<BladeSpring,2> springs{};
    std::scoped_lock lock(commandLock);
    auto& spring = springs[side];
    const auto now = GetTickCount64();
    ArmSample sample{{wrist.X,wrist.Y,wrist.Z},{mount.X,mount.Y,mount.Z,mount.W},wrist.W,tuning.Z,1.f,now};
    if (mode == 0 || !finite3(sample.displacement) || !qnorm(sample.mount)
        || !(sample.reach>=.08f && sample.reach<1.8f && std::abs(sample.bend)<=1.01f
             && tuning.X>=0.f && tuning.X<=1.f && tuning.Y>=0.f && tuning.Y<=1.f)) {
        spring = {};
        return;
    }
    const auto state = isImpaling(side) ? MotionMode::Hold : static_cast<MotionMode>(mode);
    const bool click = spring.step(side,state,sample,tuning.X,tuning.Y,now);
    // The rigid hybrid mesh cannot slide independently of its hinge. Fold around it instead.
    const auto& p = spring.pose;
    *out = {std::clamp(p.pitch + .35f*p.travel,BladeSpring::ExtensionLimit,.16f),0.f,click ? 1.f : 0.f,1.f};
}

void setDynamicPose(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, int32_t* out, int64_t) {
    float left{}, right{}, amount{}, response{};
    bool closeLeft{}, closeRight{};
    int32_t modeL{}, modeR{};
    RED4ext::GetParameter(frame, &left);
    RED4ext::GetParameter(frame, &closeLeft);
    RED4ext::GetParameter(frame, &right);
    RED4ext::GetParameter(frame, &closeRight);
    RED4ext::GetParameter(frame, &amount);
    RED4ext::GetParameter(frame, &response);
    RED4ext::GetParameter(frame, &modeL);
    RED4ext::GetParameter(frame, &modeR);
    frame->code++;
    const auto result = commitPose(left,closeLeft,right,closeRight,amount,response,modeL,modeR);
    if (out) *out = result;
}

bool registerMeshReady() {
    if (skinnedMeshClass) return true;
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti) return false;
    const auto handleType = RED4ext::CNamePool::Add("handle:entIComponent");
    const auto* meshClass = rtti->GetClass(RED4ext::CNamePool::Add("entSkinnedMeshComponent"));
    if (!meshClass || !rtti->GetType(handleType)) return false;
    const auto add = [&](const char* name, auto handler, const char* result) {
        if (rtti->GetFunction(RED4ext::CNamePool::Add(name))) return true;
        auto* fn = RED4ext::CGlobalFunction::Create(name, name, handler);
        if (!fn || !fn->SetReturnType(result) || !fn->AddParam(handleType, "component")) return false;
        fn->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(fn);
        return rtti->GetFunction(fn->fullName) == fn;
    };
    if (!add("PCOMantisMeshReady", &readMeshReady, "Bool")
        || !add("PCOMantisHybridGroups", &hybridGroups, "Int32")
        || !add("PCOMantisSleeveCanReveal", &canRevealSleeve, "Bool")
        || !add("PCOMantisSleevePlane", &readSleevePlane, "Int32")) return false;
    skinnedMeshClass = meshClass;
    services->logger->Info(plugin, "Mantis mesh readiness registered for handle:entIComponent");
    return true;
}

// Compteurs agrégés du port 0.2.8.5 vérifié, lus sans toucher aux profils.
// L'absence de cet export sur un autre build ne bloque aucune vibration.
void readHapticStats(RED4ext::IScriptable*, RED4ext::CStackFrame* frame, RED4ext::Vector4* out, int64_t) {
    ++frame->code;
    if (!out) return;
    *out = {-1.f, -1.f, 0.f, 0.f};
    if (!installed.load(std::memory_order_acquire) || !portModule || !pco::ActivePort
        || std::string_view(pco::ActivePort->version) != "0.2.8.5") return;
    static const auto* counters = reinterpret_cast<const volatile int32_t*>(
        GetProcAddress(portModule, "CyberpunkVR_HapticStats"));
    if (!counters) return;
    *out = {static_cast<float>(counters[1]), static_cast<float>(counters[2]),
            static_cast<float>(counters[3]), static_cast<float>(counters[5])};
}

void registerNatives() {
    auto* rtti = RED4ext::CRTTISystem::Get();
    auto* ready = RED4ext::CGlobalFunction::Create("PCOMantisAnimationReady", "PCOMantisAnimationReady", &readReady);
    auto* closed = RED4ext::CGlobalFunction::Create("PCOMantisBothClosed", "PCOMantisBothClosed", &readClosed);
    auto* pose = RED4ext::CGlobalFunction::Create("PCOMantisPose", "PCOMantisPose", &setPose);
    if (!ready || !closed || !pose) {
        services->logger->Error(plugin, "Mantis control could not allocate RTTI functions");
        return;
    }
    ready->flags = {.isNative=true, .isStatic=true};
    closed->flags = {.isNative=true, .isStatic=true};
    pose->flags = {.isNative=true, .isStatic=true};
    if (!ready->SetReturnType("Bool") || !closed->SetReturnType("Bool") || !pose->SetReturnType("Bool")
        || !pose->AddParam("Float", "left") || !pose->AddParam("Bool", "closeLeft")
        || !pose->AddParam("Float", "right") || !pose->AddParam("Bool", "closeRight")) {
        services->logger->Error(plugin, "Mantis control could not bind to RTTI");
        return;
    }
    auto* haptics = RED4ext::CGlobalFunction::Create("PCOMantisHapticStats", "PCOMantisHapticStats", &readHapticStats);
    if (haptics && haptics->SetReturnType("Vector4")) {
        haptics->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(haptics);
    }
    rtti->RegisterFunction(ready);
    rtti->RegisterFunction(closed);
    rtti->RegisterFunction(pose);
    auto* hybrid = RED4ext::CGlobalFunction::Create("PCOMantisHybridMotion","PCOMantisHybridMotion",&hybridMotion);
    if (hybrid && hybrid->SetReturnType("Vector4")
        && hybrid->AddParam("Int32","side") && hybrid->AddParam("Int32","mode")
        && hybrid->AddParam("Vector4","wrist") && hybrid->AddParam("Vector4","mount")
        && hybrid->AddParam("Vector4","tuning")) {
        hybrid->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(hybrid);
    }
    auto* dynamicPose = RED4ext::CGlobalFunction::Create("PCOMantisPoseDynamic", "PCOMantisPoseDynamic", &setDynamicPose);
    if (dynamicPose && dynamicPose->SetReturnType("Int32")
        && dynamicPose->AddParam("Float","left") && dynamicPose->AddParam("Bool","closeLeft")
        && dynamicPose->AddParam("Float","right") && dynamicPose->AddParam("Bool","closeRight")
        && dynamicPose->AddParam("Float","amount") && dynamicPose->AddParam("Float","response")
        && dynamicPose->AddParam("Int32","modeL") && dynamicPose->AddParam("Int32","modeR")) {
        dynamicPose->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(dynamicPose);
    }
    auto* contacts = RED4ext::CGlobalFunction::Create("PCOMantisFinisherContacts", "PCOMantisFinisherContacts", &finisherContacts);
    auto* geometry = RED4ext::CGlobalFunction::Create("PCOMantisFinisherFrame", "PCOMantisFinisherFrame", &readFinisherFrame);
    auto* visual = RED4ext::CGlobalFunction::Create("PCOMantisBladeVisualPose", "PCOMantisBladeVisualPose", &readBladeVisualPose);
    auto* impale = RED4ext::CGlobalFunction::Create("PCOMantisImpaleContacts", "PCOMantisImpaleContacts", &impaleContacts);
    if (contacts && geometry && contacts->AddParam("Bool", "claimed")
        && contacts->SetReturnType("Bool") && geometry->SetReturnType("array:Vector4")) {
        contacts->flags = {.isNative=true, .isStatic=true};
        geometry->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(contacts);
        rtti->RegisterFunction(geometry);
    }
    if (impale && impale->AddParam("Int32", "mask") && impale->SetReturnType("Bool")) {
        impale->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(impale);
    }
    if (visual && visual->SetReturnType("array:Vector4")) {
        visual->flags = {.isNative=true, .isStatic=true};
        rtti->RegisterFunction(visual);
    }
    registerMeshReady();
    pco::climb::registerNatives();
    pco::physx::registerNatives();
    if (!pco::body::connect(plugin, services)) services->logger->Warn(plugin, "Enemy hips stay still: the pose call of this game build is not the verified one");
    pco::body::registerNatives();
    pco::bridge::registerNatives();
    services->logger->Info(plugin, "Mantis native registration callback completed");
}

RED4ext::v1::GameState completeMeshReady{[](RED4ext::CGameApplication*) {
    registerMeshReady();
    pco::climb::registerNatives();
    pco::physx::registerNatives();
    return true;
}, nullptr, nullptr};
RED4ext::v1::GameState verifyMeshReady{[](RED4ext::CGameApplication*) {
    if (!registerMeshReady()) services->logger->Warn(plugin, "Mantis mesh readiness unavailable: component RTTI binding failed");
    if (!pco::climb::registerNatives()) services->logger->Warn(plugin, "Mantis traversal unavailable: verified hooks or RTTI binding missing");
    pco::body::registerNatives();
    pco::bridge::connect(plugin, services);
    pco::bridge::registerNatives();
    // Installation vtable PhysX uniquement à l'état Running, après que cyberpunkvrport.dll a posé son MinHook PhysXStep.
    if (!pco::physx::available()) pco::physx::connect(plugin, services);
    pco::physx::registerNatives();
    return true;
}, nullptr, nullptr};

bool connect() {
    const HMODULE port = GetModuleHandleW(L"cyberpunkvrport.dll");
    if (!port || !matchesOfficialFile(port)) return false;
    const auto image = loadedCode(port);
    if (image.empty()) return false;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
                            reinterpret_cast<const wchar_t*>(port), &portModule)) return false;
    portBase = reinterpret_cast<uintptr_t>(port);
    void* copy = reinterpret_cast<void*>(portBase + pco::CopyFrame);
    void* fk = reinterpret_cast<void*>(portBase + pco::RecomputeFk);
    if (!services->hooking->Attach(plugin, copy, reinterpret_cast<void*>(&publish), reinterpret_cast<void**>(&originalCopy))) {
        FreeLibrary(portModule);
        return false;
    }
    if (!services->hooking->Attach(plugin, fk, reinterpret_cast<void*>(&recompute), reinterpret_cast<void**>(&originalFk))) {
        if (services->hooking->Detach(plugin, copy)) FreeLibrary(portModule);
        return false;
    }
    if (pco::climb::connect(image, plugin, services)) services->logger->Info(plugin, "Mantis traversal hooks attached to the verified port");
    installed.store(true, std::memory_order_release);
    return true;
}
}

RED4EXT_C_EXPORT bool RED4EXT_CALL Main(PluginHandle handle, RED4ext::v1::EMainReason reason, const Sdk* sdk) {
    if (reason == RED4ext::v1::EMainReason::Load) {
        plugin = handle;
        services = sdk;
        // Vérifier aussi l'en-tête du jeu avant le premier appel au SDK.
        const auto* game = pco::gameAt(GetModuleHandleW(nullptr));
        if (!game || std::string_view(game->version) != MANTIS_GAME_VERSION) {
            sdk->logger->Warn(handle, "Mantis inactive: expected Cyberpunk " MANTIS_GAME_VERSION);
            return true;
        }
        try {
            if (connect()) {
                RED4ext::CRTTISystem::Get()->AddPostRegisterCallback(registerNatives);
                sdk->gameStates->Add(handle, RED4ext::EGameStateType::Initialization, &completeMeshReady);
                sdk->gameStates->Add(handle, RED4ext::EGameStateType::Running, &verifyMeshReady);
                const std::string connected = std::string("Mantis animation bridge connected to the official port ")
                    + pco::ActivePort->version + " (game " + game->version + ")";
                sdk->logger->Info(handle, connected.c_str());
            } else {
                const std::string msg = portResolveDiag.empty()
                    ? "Mantis animation unavailable: verified port or hook target not found"
                    : ("Mantis animation unavailable: " + portResolveDiag);
                sdk->logger->Info(handle, msg.c_str());
            }
        } catch (const std::exception&) {
            sdk->logger->Error(handle, "Mantis animation could not verify the installed port");
        }
    } else if (reason == RED4ext::v1::EMainReason::Unload && installed.exchange(false)) {
        const bool restoredBridge = pco::bridge::disconnect();
        const bool restoredBody = pco::body::disconnect();
        const bool restoredPhysx = pco::physx::disconnect();
        const bool restoredClimb = pco::climb::disconnect();
        const bool restoredFk = sdk->hooking->Detach(handle, reinterpret_cast<void*>(portBase + pco::RecomputeFk));
        const bool restoredCopy = sdk->hooking->Detach(handle, reinterpret_cast<void*>(portBase + pco::CopyFrame));
        if (restoredBridge && restoredBody && restoredPhysx && restoredClimb && restoredFk && restoredCopy) FreeLibrary(portModule);
    }
    return true;
}

RED4EXT_C_EXPORT void RED4EXT_CALL Query(RED4ext::v1::PluginInfo* info) {
    info->name = L"Physical Combat Overhaul VR - Mantis Animation";
    info->author = L"Physical Combat Overhaul VR";
    info->version = RED4EXT_V1_SEMVER(0, 9, 21);
    info->runtime = MANTIS_RUNTIME;
    info->sdk = RED4EXT_V1_SDK_VERSION_CURRENT;
}

RED4EXT_C_EXPORT uint32_t RED4EXT_CALL Supports() {
    return RED4EXT_API_VERSION_1;
}
