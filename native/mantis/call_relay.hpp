#pragma once

#include <Windows.h>

#include <algorithm>
#include <cstdint>
#include <cstring>

// Détourne un seul appel relatif du jeu vers un relais : notre travail d'abord, puis un SAUT vers la cible d'origine.
// L'adresse de retour et les arguments restent ceux du jeu : un autre mod accroché à la cible ne voit aucune différence.
namespace pco {
class CallRelay {
public:
    using Work = void (*)(void* first, void* second);

    // `site` : l'instruction e8, dont la cible doit être exactement `target`.
    bool install(uint8_t* site, const void* target, Work work) {
        if (patched || !site || !target || !work || site[0] != 0xe8) return false;
        int32_t current{};
        std::memcpy(&current, site+1, sizeof(current));
        if (site+5+current != target) return false;
        // Les quatre octets changent en une seule écriture : ils doivent tenir dans un mot aligné.
        const auto word = reinterpret_cast<uintptr_t>(site+1) & ~uintptr_t{7};
        if (reinterpret_cast<uintptr_t>(site+5) > word+8) return false;
        auto* code = near64(site);
        if (!code) return false;
        uint8_t stub[] = {
            0x51, 0x52, 0x48,0x83,0xec,0x28,                 // push rcx ; push rdx ; sub rsp, 28h
            0x48,0xb8, 0,0,0,0,0,0,0,0, 0xff,0xd0,           // mov rax, work ; call rax
            0x48,0x83,0xc4,0x28, 0x5a, 0x59,                 // add rsp, 28h ; pop rdx ; pop rcx
            0xff,0x25, 0,0,0,0, 0,0,0,0,0,0,0,0              // jmp [rip] ; cible
        };
        std::memcpy(stub+8, &work, sizeof(work));
        std::memcpy(stub+30, &target, sizeof(target));
        std::memcpy(code, stub, sizeof(stub));
        DWORD old{};
        if (!VirtualProtect(code, 4096, PAGE_EXECUTE_READ, &old)) return false;
        FlushInstructionCache(GetCurrentProcess(), code, sizeof(stub));
        original = current;
        replacement = static_cast<int32_t>(code-(site+5));
        callSite = site;
        patched = write(replacement);
        return patched;
    }

    // Le relais reste en mémoire : un fil peut encore le traverser.
    bool remove() {
        if (!patched) return true;
        int32_t current{};
        std::memcpy(&current, callSite+1, sizeof(current));
        if (current != replacement || !write(original)) return false;
        patched = false;
        return true;
    }

    bool installed() const { return patched; }

private:
    uint8_t* callSite{};
    int32_t original{}, replacement{};
    bool patched{};

    bool write(int32_t displacement) const {
        auto* word = reinterpret_cast<volatile LONG64*>(reinterpret_cast<uintptr_t>(callSite+1) & ~uintptr_t{7});
        const auto shift = reinterpret_cast<uintptr_t>(callSite+1)-reinterpret_cast<uintptr_t>(word);
        DWORD old{}, ignored{};
        if (!VirtualProtect(callSite, 5, PAGE_EXECUTE_READWRITE, &old)) return false;
        LONG64 before = *word, after{};
        do {
            after = before;
            std::memcpy(reinterpret_cast<uint8_t*>(&after)+shift, &displacement, sizeof(displacement));
            const LONG64 seen = InterlockedCompareExchange64(word, after, before);
            if (seen == before) break;
            before = seen;
        } while (true);
        VirtualProtect(callSite, 5, old, &ignored);
        FlushInstructionCache(GetCurrentProcess(), callSite, 5);
        return true;
    }

    static uint8_t* near64(const uint8_t* site) {
        SYSTEM_INFO info{};
        GetSystemInfo(&info);
        const auto step = static_cast<uintptr_t>(info.dwAllocationGranularity);
        const auto center = reinterpret_cast<uintptr_t>(site);
        constexpr uintptr_t Range = 0x7ff00000;
        const uintptr_t low = std::max(reinterpret_cast<uintptr_t>(info.lpMinimumApplicationAddress), center > Range ? center-Range : 0);
        const uintptr_t high = std::min(reinterpret_cast<uintptr_t>(info.lpMaximumApplicationAddress), center+Range);
        MEMORY_BASIC_INFORMATION region{};
        for (uintptr_t at = center; at > low;) {
            if (!VirtualQuery(reinterpret_cast<void*>(at), &region, sizeof(region))) break;
            const auto start = reinterpret_cast<uintptr_t>(region.BaseAddress);
            if (region.State == MEM_FREE) {
                const uintptr_t slot = (start+region.RegionSize-step) & ~(step-1);
                if (region.RegionSize >= step && slot >= start && slot >= low)
                    if (auto* page = VirtualAlloc(reinterpret_cast<void*>(slot), 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE))
                        return static_cast<uint8_t*>(page);
            }
            if (start <= low) break;
            at = start-1;
        }
        for (uintptr_t at = center; at < high;) {
            if (!VirtualQuery(reinterpret_cast<void*>(at), &region, sizeof(region))) break;
            const auto start = reinterpret_cast<uintptr_t>(region.BaseAddress), end = start+region.RegionSize;
            const uintptr_t slot = (start+step-1) & ~(step-1);
            if (region.State == MEM_FREE && slot+step <= end && slot+step <= high)
                if (auto* page = VirtualAlloc(reinterpret_cast<void*>(slot), 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE))
                    return static_cast<uint8_t*>(page);
            at = end;
        }
        return nullptr;
    }
};
}
