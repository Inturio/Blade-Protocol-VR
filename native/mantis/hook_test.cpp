#include "port_layout.hpp"
#include "port_resolver.hpp"

#include <Windows.h>
#include <MinHook.h>

#include <cstdio>
#include <string>

namespace {
void unexpectedCall() {
    std::abort();
}

bool checkHook(uint8_t* entry) {
    uint8_t before[16];
    std::memcpy(before, entry, sizeof(before));
    void* original = nullptr;
    for (const auto status : {
             MH_CreateHook(entry, reinterpret_cast<void*>(&unexpectedCall), &original), MH_EnableHook(entry)}) {
        if (status != MH_OK) {
            std::fprintf(stderr, "%s\n", MH_StatusToString(status));
            return false;
        }
    }
    if (!original || std::memcmp(before, entry, sizeof(before)) == 0) return false;
    return MH_DisableHook(entry) == MH_OK && MH_RemoveHook(entry) == MH_OK
        && std::memcmp(before, entry, sizeof(before)) == 0;
}
}

int wmain(int argc, wchar_t** argv) {
    if (argc < 2 || argc > 3) return 1;
    const bool dumpLayout = argc == 3 && std::wcscmp(argv[2], L"--dump") == 0;
    // Neither the game nor the port code executes in this test. Only map the copied image.
    const auto image = LoadLibraryExW(argv[1], nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!image) return 2;
    auto* base = reinterpret_cast<uint8_t*>(image);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    const auto mapped = std::span(base, pe->OptionalHeader.SizeOfImage);

    // 1. Vérifier le résolveur dynamique multi-versions (sans utiliser SHA-256 ni table fixe).
    pco::PortLayout resolved{};
    std::string diag;
    if (!pco::resolvePortDynamic(mapped, resolved, diag)) {
        std::fprintf(stderr, "resolvePortDynamic failed: %s\n", diag.c_str());
        FreeLibrary(image);
        return 3;
    }
    if (dumpLayout) {
        std::printf("0x%zx, 0x%zx, 0x%zx, 0x%zx, {0x%zx, 0x%zx},\n",
                    resolved.recomputeFk, resolved.copyFrame, resolved.mantisFkCall, resolved.finalMantisFkCall,
                    resolved.publishCalls[0], resolved.publishCalls[1]);
        std::printf("0x%zx, 0x%zx, 0x%zx,\n",
                    resolved.deploymentIndices, resolved.deploymentScale, resolved.rigParents);
        std::printf("0x%zx, 0x%zx, {", resolved.roomscaleRegistration, resolved.roomscaleMove);
        for (size_t i = 0; i < resolved.roomscaleRegistrationBytes.size(); ++i) {
            std::printf("%s0x%02x", i ? "," : "", resolved.roomscaleRegistrationBytes[i]);
        }
        std::printf("},\n");
        std::printf("0x%zx, 0x%zx, {0x%zx, 0x%zx},\n",
                    resolved.roomscalePlayer, resolved.applyHandStop,
                    resolved.handStopCalls[0], resolved.handStopCalls[1]);
        std::printf("0x%zx, 0x%zx, 0x%zx, 0x%zx, 0x%zx, 0x%zx,\n",
                    resolved.readBodyWorld, resolved.readBodyWorldCall, resolved.syncLegShadowsFkCall,
                    resolved.fkPositions, resolved.fkRotations, resolved.legOwned);
        std::printf("{{{0x%zx, 0x%zx, 0x%zx}, {0x%zx, 0x%zx, 0x%zx}}},\n",
                    resolved.legIndices[0][0], resolved.legIndices[0][1], resolved.legIndices[0][2],
                    resolved.legIndices[1][0], resolved.legIndices[1][1], resolved.legIndices[1][2]);
        std::printf("{");
        for (size_t i = 0; i < resolved.copyEntry.size(); ++i) {
            std::printf("%s0x%02x", i ? "," : "", resolved.copyEntry[i]);
        }
        std::printf("}\n");
    }

    // 2. Si cette DLL appartient aux versions connues, exiger une égalité bit à bit sur les 26 champs.
    const pco::PortLayout* known = nullptr;
    for (const auto& port : pco::KnownPorts) {
        pco::usePort(port);
        if (pco::poseMatches(mapped) && pco::traversalMatches(mapped)) {
            known = &port;
            break;
        }
    }
    if (known && !pco::portLayoutsEqual(resolved, *known)) {
        std::fprintf(stderr, "Dynamic layout diverged from KnownPorts[%s]!\n", known->version);
        FreeLibrary(image);
        return 5;
    }

    // 3. Utiliser la mise en page résolue dynamiquement et valider les 4 hooks MinHook.
    pco::usePort(resolved);
    if (!pco::poseMatches(mapped) || !pco::traversalMatches(mapped) || MH_Initialize() != MH_OK) {
        FreeLibrary(image);
        return 3;
    }
    const bool restored = checkHook(base + pco::RecomputeFk) && checkHook(base + pco::CopyFrame)
        && checkHook(base + pco::RoomscaleMove) && checkHook(base + pco::ApplyHandStop);
    const bool shutdown = MH_Uninitialize() == MH_OK && FreeLibrary(image);
    if (!restored || !shutdown) return 4;
    std::printf("Mantis pose and roomscale hooks attach and restore cleanly (dynamic 26/26 verified%s%s).\n",
                known ? ", matches KnownPorts " : "", known ? known->version : "");
}
