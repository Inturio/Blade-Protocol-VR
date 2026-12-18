#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <span>

namespace pco {
// Points de raccordement par version officielle du port. L'empreinte du fichier choisit la version ; les cibles
// d'appel et les octets d'entrée doivent ensuite concorder avant toute accroche. Pour une nouvelle version, retrouver
// ces points avec tools/port-map (signatures de l'ancienne version, déplacements relatifs masqués).
struct PortLayout {
    const char* version;
    std::array<uint8_t, 32> sha256;
    size_t recomputeFk, copyFrame, mantisFkCall, finalMantisFkCall;
    std::array<size_t, 2> publishCalls;
    size_t deploymentIndices, deploymentScale, rigParents;
    size_t roomscaleRegistration, roomscaleMove;
    std::array<uint8_t, 15> roomscaleRegistrationBytes;
    size_t roomscalePlayer, applyHandStop;
    std::array<size_t, 2> handStopCalls;
    size_t readBodyWorld, readBodyWorldCall, syncLegShadowsFkCall, fkPositions, fkRotations, legOwned;
    std::array<std::array<size_t, 3>, 2> legIndices;
    // Relais vers memcpy (jmp [rip+x]) : son déplacement change avec chaque compilation.
    std::array<uint8_t, 6> copyEntry;
};

inline constexpr std::array<PortLayout, 5> KnownPorts = {{
    // CyberpunkVRPort 0.2.5.9, commit e1fffa87cbc85d599ffacbf996c2304b62457ece.
    {"0.2.5.9",
     {0xe2,0xc1,0xfd,0xb4,0x1c,0x4f,0xb7,0x7b,0x4e,0x7a,0x25,0x49,0x69,0x53,0x8d,0xb0,
      0x8b,0xe2,0x3b,0x38,0x46,0x2d,0xb1,0x11,0x33,0xc5,0x57,0x8b,0x87,0x0a,0xae,0xa1},
     0x3755d0, 0x173cb74, 0x36e230, 0x36eb2e, {0x371091, 0x371250},
     0x2b7eec4, 0x24bc728, 0x4e9b308,
     0x409a39, 0x411110, {0x48,0xc7,0x45,0xc0,0xb4,0x75,0x1c,0x00, 0x48,0x8d,0x05,0xc8,0x76,0x00,0x00},
     0x2af3b38, 0x3716e0, {0x3eb7f6, 0x3eabf5},
     0x1be880, 0x36eb71, 0x393047, 0x2ba4198, 0x2baa198, 0x52310a0,
     {{{0x259d71c, 0x259d718, 0x259d710}, {0x259d760, 0x259d75c, 0x259d754}}},
     {0xff,0x25,0x1e,0xdb,0x07,0x00}},
    // CyberpunkVRPort 0.2.7, commit 6347b27. Sources des fonctions accrochées inchangées depuis la 0.2.5.9
    // (cyberware.rs, arm.rs, cache.rs, roomscale_move.rs, body_yaw_follow.rs) ; adresses retrouvées par signature.
    {"0.2.7",
     {0xc1,0x4a,0xc4,0x7a,0xd2,0xf1,0x4e,0x43,0xe0,0x75,0x42,0x83,0xa2,0x9f,0x65,0x9b,
      0x94,0xc6,0x79,0xd1,0x89,0x90,0x9f,0xcd,0x92,0x6b,0xb7,0xa5,0x74,0x3b,0xef,0x32},
     0x3b5fb0, 0x17b6a24, 0x3aec10, 0x3af50e, {0x3b1a71, 0x3b1c30},
     0x470a0a4, 0x255c7f8, 0x4d078c8,
     0x44c3c9, 0x453560, {0x48,0xc7,0x45,0xc0,0xb4,0x75,0x1c,0x00, 0x48,0x8d,0x05,0x88,0x71,0x00,0x00},
     0x467eb38, 0x3b20c0, {0x42618d, 0x426e70},
     0x1043cd0, 0x3af551, 0x3d3a47, 0x540d50c, 0x541350c, 0x5423602,
     {{{0x2578470, 0x257846c, 0x2578464}, {0x25784b0, 0x25784ac, 0x25784a4}}},
     {0xff,0x25,0x86,0x0c,0x08,0x00}},
    // CyberpunkVRPort 0.2.8. CombatFrame (1208 o., origin +1116, stamp +1200) et ABI des 4 hooks vérifiés par désassemblage.
    {"0.2.8",
     {0x16,0x6a,0x02,0x11,0xaa,0x29,0x2d,0x3b,0xd5,0xeb,0x81,0xc8,0xf8,0x26,0x3f,0x89,
      0x65,0x2d,0xca,0xb6,0x91,0x41,0x0c,0x95,0x98,0xbf,0x80,0xfb,0x52,0x88,0x87,0x7b},
     0x1a7070, 0x17c3f04, 0xcd8779, 0xcd9061, {0xcdb6a6, 0xcdb6f8},
     0x2c3a164, 0x26fc398, 0x27fd938,
     0x61c2f9, 0x61da50, {0x48,0xc7,0x45,0xc0,0xb4,0x75,0x1c,0x00, 0x48,0x8d,0x05,0x48,0x17,0x00,0x00},
     0x2adbb68, 0x5fddb0, {0xcf4302, 0xcf32ba},
     0x154180, 0xcd90a4, 0x9489f7, 0x2b0febc, 0x2b15ebc, 0x55cd9e0,
     {{{0x261ed18, 0x261ed14, 0x261ed0c}, {0x261ed50, 0x261ed4c, 0x261ed44}}},
     {0xff,0x25,0xd6,0x57,0x08,0x00}},
    // CyberpunkVRPort 0.2.8.5. ABI identique à 0.2.8 (vérifiée par désassemblage et résolveur dynamique 26/26).
    {"0.2.8.5",
     {0xdc,0x53,0xe6,0xc7,0x89,0xc7,0x2c,0x90,0x80,0x6f,0xd4,0xf1,0x98,0x1c,0x64,0x73,
      0x79,0xd5,0x31,0xb2,0x30,0x17,0xe8,0x85,0x2e,0xef,0xae,0x8f,0xfb,0x19,0x92,0x5a},
     0x36ac80, 0x17c4034, 0x11e77f9, 0x11e80e1, {0x11ea729, 0x11ea77b},
     0x55756d4, 0x27d9d08, 0x27fd5c8,
     0xdf66f9, 0xdf7d10, {0x48,0xc7,0x45,0xc0,0xb4,0x75,0x1c,0x00, 0x48,0x8d,0x05,0x08,0x16,0x00,0x00},
     0x2de1568, 0xba9d90, {0x1200d25, 0x11ffcd9},
     0x312c20, 0x11e8124, 0xe7be57, 0x2e06748, 0x2e0c748, 0x2bac2f4,
     {{{0x26228d8, 0x26228d4, 0x26228cc}, {0x2622918, 0x2622914, 0x262290c}}},
     {0xff,0x25,0xbe,0x46,0x08,0x00}},
    // CyberpunkVRPort 0.2.9, pour Cyberpunk 2077 2.51. Positions et rotations FK ne sont plus accolées ; la table
    // d'accroche porte la nouvelle adresse du jeu. Résolveur dynamique 26/26, identique à cette entrée.
    {"0.2.9",
     {0xab,0x1c,0x41,0x02,0x4e,0x61,0xdf,0x7b,0x40,0x9a,0xcc,0xdb,0x7a,0x91,0x75,0x7a,
      0xb0,0x0c,0x9c,0x70,0x7f,0x2a,0x92,0x5b,0x97,0x87,0xc5,0xe2,0xd6,0x62,0xec,0xf1},
     0x34e790, 0x17f9024, 0xc63319, 0xc63c01, {0xc66246, 0xc66298},
     0x4c0c64c, 0x273d2c8, 0x2839b88,
     0xd9fa69, 0xda12a0, {0x48,0xc7,0x45,0xc0,0xe0,0xdd,0x6c,0x00, 0x48,0x8d,0x05,0x28,0x18,0x00,0x00},
     0x4d47998, 0xd81b70, {0xc7b9ec, 0xc7a9bc},
     0x2fe140, 0xc63c44, 0x12b25d7, 0x4c43cb8, 0x4c2b3e0, 0x514afe0,
     {{{0x265b658, 0x265b654, 0x265b64c}, {0x265b690, 0x265b68c, 0x265b684}}},
     {0xff,0x25,0x9e,0x46,0x08,0x00}},
}};

inline constexpr size_t MaxRigBones = 2048;
inline constexpr size_t NativeFrameBytes = 1208;
inline constexpr size_t RelativeCallBytes = 5;
inline constexpr uint8_t RecomputeFkPrefix[] = {0x55,0x56,0x57,0x53};
inline constexpr uint8_t RoomscaleMoveEntry[] = {0x55,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x56,0x57,0x53};
// Prologue commun de VRIK_ApplyHandStop (le sub rsp peut varier selon la version du port : 0x78 en 0.2.5/0.2.7, 0x198 en 0.2.8).
inline constexpr uint8_t ApplyHandStopEntry[] = {0x55,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x56,0x57,0x53};

inline bool hasSubRsp(std::span<const uint8_t> image, size_t offset) {
    if (offset + 4 <= image.size() && image[offset] == 0x48 && image[offset + 1] == 0x83 && image[offset + 2] == 0xec) {
        return true;
    }
    if (offset + 7 <= image.size() && image[offset] == 0x48 && image[offset + 1] == 0x81 && image[offset + 2] == 0xec) {
        return true;
    }
    return false;
}

// Version active, choisie avant toute accroche par usePort ; les noms restent ceux qu'utilisent les raccordements.
inline const PortLayout* ActivePort = nullptr;
inline size_t RecomputeFk{}, CopyFrame{}, MantisFkCall{}, FinalMantisFkCall{};
inline std::array<size_t, 2> PublishCalls{};
inline size_t DeploymentIndices{}, DeploymentScale{}, RigParents{};
inline size_t RoomscaleRegistration{}, RoomscaleMove{};
inline std::array<uint8_t, 15> RoomscaleRegistrationBytes{};
inline size_t RoomscalePlayer{}, ApplyHandStop{};
inline std::array<size_t, 2> HandStopCalls{};
inline size_t ReadBodyWorld{}, ReadBodyWorldCall{}, SyncLegShadowsFkCall{}, FkPositions{}, FkRotations{}, LegOwned{};
inline std::array<std::array<size_t, 3>, 2> LegIndices{};
inline std::array<uint8_t, 6> CopyEntry{};

inline void usePort(const PortLayout& port) {
    ActivePort = &port;
    RecomputeFk = port.recomputeFk; CopyFrame = port.copyFrame;
    MantisFkCall = port.mantisFkCall; FinalMantisFkCall = port.finalMantisFkCall;
    PublishCalls = port.publishCalls;
    DeploymentIndices = port.deploymentIndices; DeploymentScale = port.deploymentScale; RigParents = port.rigParents;
    RoomscaleRegistration = port.roomscaleRegistration; RoomscaleMove = port.roomscaleMove;
    RoomscaleRegistrationBytes = port.roomscaleRegistrationBytes;
    RoomscalePlayer = port.roomscalePlayer; ApplyHandStop = port.applyHandStop; HandStopCalls = port.handStopCalls;
    ReadBodyWorld = port.readBodyWorld; ReadBodyWorldCall = port.readBodyWorldCall;
    SyncLegShadowsFkCall = port.syncLegShadowsFkCall;
    FkPositions = port.fkPositions; FkRotations = port.fkRotations; LegOwned = port.legOwned;
    LegIndices = port.legIndices; CopyEntry = port.copyEntry;
}

inline const PortLayout* portBySha(const std::array<uint8_t, 32>& digest) {
    for (const auto& port : KnownPorts) {
        if (port.sha256 == digest) return &port;
    }
    return nullptr;
}

inline bool callMatches(std::span<const uint8_t> image, size_t site, size_t target) {
    if (site > image.size() || image.size() - site < RelativeCallBytes || image[site] != 0xe8) return false;
    int32_t displacement = 0;
    std::memcpy(&displacement, image.data() + site + 1, sizeof(displacement));
    return static_cast<int64_t>(site + RelativeCallBytes) + displacement == static_cast<int64_t>(target);
}

inline bool publishReturn(size_t offset) {
    return offset == PublishCalls[0] + RelativeCallBytes || offset == PublishCalls[1] + RelativeCallBytes;
}

// Les quatre appels de la pose Mantis et de la publication de trame visent bien leurs fonctions.
inline bool poseMatches(std::span<const uint8_t> image) {
    return callMatches(image, MantisFkCall, RecomputeFk)
        && callMatches(image, FinalMantisFkCall, RecomputeFk)
        && callMatches(image, PublishCalls[0], CopyFrame)
        && callMatches(image, PublishCalls[1], CopyFrame);
}

inline bool traversalMatches(std::span<const uint8_t> image) {
    return image.size() >= LegOwned + MaxRigBones
        && image.size() >= RoomscaleRegistration + RoomscaleRegistrationBytes.size()
        && image.size() >= RoomscaleMove + sizeof(RoomscaleMoveEntry) + 7
        && image.size() >= ApplyHandStop + sizeof(ApplyHandStopEntry) + 7
        && callMatches(image, HandStopCalls[0], ApplyHandStop)
        && callMatches(image, HandStopCalls[1], ApplyHandStop)
        && callMatches(image, ReadBodyWorldCall, ReadBodyWorld)
        && callMatches(image, SyncLegShadowsFkCall, RecomputeFk)
        && std::memcmp(image.data()+RoomscaleRegistration, RoomscaleRegistrationBytes.data(), RoomscaleRegistrationBytes.size()) == 0
        && std::memcmp(image.data()+RoomscaleMove, RoomscaleMoveEntry, sizeof(RoomscaleMoveEntry)) == 0
        && hasSubRsp(image, RoomscaleMove + sizeof(RoomscaleMoveEntry))
        && std::memcmp(image.data()+ApplyHandStop, ApplyHandStopEntry, sizeof(ApplyHandStopEntry)) == 0
        && hasSubRsp(image, ApplyHandStop + sizeof(ApplyHandStopEntry));
}
}
