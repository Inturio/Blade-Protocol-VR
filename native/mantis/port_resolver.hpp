#pragma once

#include "port_layout.hpp"

#include <Windows.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <map>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace pco {
namespace detail {

struct Range {
    size_t begin{};
    size_t end{};
};

template <class T>
bool readPod(std::span<const uint8_t> image, size_t offset, T& out) {
    if (offset > image.size() || image.size() - offset < sizeof(T)) return false;
    std::memcpy(&out, image.data() + offset, sizeof(T));
    return true;
}

inline int32_t readI32(std::span<const uint8_t> image, size_t offset) {
    int32_t v = 0;
    std::memcpy(&v, image.data() + offset, sizeof(v));
    return v;
}

inline uint32_t readU32(std::span<const uint8_t> image, size_t offset) {
    uint32_t v = 0;
    std::memcpy(&v, image.data() + offset, sizeof(v));
    return v;
}

inline std::optional<std::string_view> readCString(std::span<const uint8_t> image, size_t offset, size_t maxLen = 256) {
    if (offset >= image.size()) return std::nullopt;
    const size_t limit = std::min(image.size() - offset, maxLen);
    const auto* start = reinterpret_cast<const char*>(image.data() + offset);
    for (size_t i = 0; i < limit; ++i) {
        if (start[i] == '\0') return std::string_view(start, i);
    }
    return std::nullopt;
}

inline bool iequalsAscii(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i) {
        if (std::tolower(static_cast<unsigned char>(a[i])) != std::tolower(static_cast<unsigned char>(b[i]))) {
            return false;
        }
    }
    return true;
}

inline bool icontainsAscii(std::string_view haystack, std::string_view needle) {
    if (needle.empty() || needle.size() > haystack.size()) return false;
    for (size_t i = 0; i + needle.size() <= haystack.size(); ++i) {
        if (iequalsAscii(haystack.substr(i, needle.size()), needle)) return true;
    }
    return false;
}

inline bool bytesContain(std::span<const uint8_t> hay, std::span<const uint8_t> needle) {
    if (needle.empty() || needle.size() > hay.size()) return false;
    return std::search(hay.begin(), hay.end(), needle.begin(), needle.end()) != hay.end();
}

struct PeView {
    std::span<const uint8_t> image;
    Range text{};
    std::vector<Range> dataRanges;
    std::vector<Range> funcs;
    IMAGE_DATA_DIRECTORY exportDir{};
    IMAGE_DATA_DIRECTORY importDir{};

    bool isData(size_t rva) const {
        for (const auto& r : dataRanges) {
            if (rva >= r.begin && rva < r.end) return true;
        }
        return false;
    }

    bool isCode(size_t rva) const {
        return rva >= text.begin && rva < text.end;
    }

    std::optional<Range> findFunc(size_t rva) const {
        auto it = std::upper_bound(funcs.begin(), funcs.end(), rva,
                                   [](size_t addr, const Range& r) { return addr < r.begin; });
        if (it == funcs.begin()) return std::nullopt;
        --it;
        if (rva >= it->begin && rva < it->end) return *it;
        return std::nullopt;
    }

    std::optional<size_t> findExport(std::string_view wanted) const {
        if (exportDir.VirtualAddress == 0 || exportDir.Size < sizeof(IMAGE_EXPORT_DIRECTORY)) return std::nullopt;
        IMAGE_EXPORT_DIRECTORY dir{};
        if (!readPod(image, exportDir.VirtualAddress, dir)) return std::nullopt;
        if (dir.NumberOfNames == 0 || dir.NumberOfFunctions == 0) return std::nullopt;
        const size_t namesRva = dir.AddressOfNames;
        const size_t ordsRva = dir.AddressOfNameOrdinals;
        const size_t funcsRva = dir.AddressOfFunctions;
        if (namesRva + static_cast<size_t>(dir.NumberOfNames) * 4 > image.size()
            || ordsRva + static_cast<size_t>(dir.NumberOfNames) * 2 > image.size()
            || funcsRva + static_cast<size_t>(dir.NumberOfFunctions) * 4 > image.size()) {
            return std::nullopt;
        }
        for (uint32_t i = 0; i < dir.NumberOfNames; ++i) {
            const uint32_t nameRva = readU32(image, namesRva + static_cast<size_t>(i) * 4);
            const auto name = readCString(image, nameRva);
            if (!name || *name != wanted) continue;
            uint16_t ord = 0;
            if (!readPod(image, ordsRva + static_cast<size_t>(i) * 2, ord)) return std::nullopt;
            if (ord >= dir.NumberOfFunctions) return std::nullopt;
            const uint32_t symRva = readU32(image, funcsRva + static_cast<size_t>(ord) * 4);
            if (symRva >= exportDir.VirtualAddress && symRva < exportDir.VirtualAddress + exportDir.Size) {
                return std::nullopt; // forwarder
            }
            if (symRva < image.size()) return static_cast<size_t>(symRva);
        }
        return std::nullopt;
    }

    std::vector<size_t> findImportIatRvas(std::string_view dllSubstring, std::string_view funcName) const {
        std::vector<size_t> hits;
        if (importDir.VirtualAddress == 0 || importDir.Size < sizeof(IMAGE_IMPORT_DESCRIPTOR)) return hits;
        size_t off = importDir.VirtualAddress;
        while (off + sizeof(IMAGE_IMPORT_DESCRIPTOR) <= image.size()) {
            IMAGE_IMPORT_DESCRIPTOR desc{};
            if (!readPod(image, off, desc)) break;
            if (desc.Name == 0 && desc.FirstThunk == 0) break;
            off += sizeof(IMAGE_IMPORT_DESCRIPTOR);
            const auto dllName = readCString(image, desc.Name);
            if (!dllName || !icontainsAscii(*dllName, dllSubstring)) continue;
            const size_t lookupBase = desc.OriginalFirstThunk ? desc.OriginalFirstThunk : desc.FirstThunk;
            const size_t iatBase = desc.FirstThunk;
            if (lookupBase == 0 || iatBase == 0) continue;
            for (size_t idx = 0; ; ++idx) {
                uint64_t thunk = 0;
                if (!readPod(image, lookupBase + idx * 8, thunk) || thunk == 0) break;
                if ((thunk & IMAGE_ORDINAL_FLAG64) != 0) continue;
                const size_t ibnRva = static_cast<size_t>(thunk);
                const auto name = readCString(image, ibnRva + 2);
                if (name && *name == funcName) {
                    const size_t slotRva = iatBase + idx * 8;
                    if (slotRva + 8 <= image.size()) hits.push_back(slotRva);
                }
            }
        }
        return hits;
    }

    std::vector<size_t> findCallsTo(size_t target, size_t lo, size_t hi) const {
        std::vector<size_t> hits;
        if (hi <= lo || hi - lo < 5 || hi > image.size()) return hits;
        const uint8_t* data = image.data();
        for (size_t p = lo; p + 5 <= hi; ++p) {
            if (data[p] != 0xe8) continue;
            const int64_t dst = static_cast<int64_t>(p + 5) + readI32(image, p + 1);
            if (dst == static_cast<int64_t>(target)) hits.push_back(p);
        }
        return hits;
    }

    std::vector<size_t> findRipRefs(size_t target) const {
        std::vector<size_t> hits;
        if (text.end <= text.begin + 6) return hits;
        const uint8_t* data = image.data();
        for (size_t k = text.begin + 1; k + 5 <= text.end; ++k) {
            if ((data[k] & 0xc7u) != 0x05u) continue;
            const int64_t dst = static_cast<int64_t>(k + 5) + readI32(image, k + 1);
            if (dst == static_cast<int64_t>(target)) hits.push_back(k);
        }
        return hits;
    }
};

struct DecodedRip {
    size_t target{};
    size_t length{};
};

inline std::optional<DecodedRip> decodeRipLea(std::span<const uint8_t> image, size_t pos, size_t hi) {
    if (pos + 7 > hi || hi > image.size()) return std::nullopt;
    const uint8_t b0 = image[pos];
    if ((b0 != 0x48 && b0 != 0x4c) || image[pos + 1] != 0x8d || (image[pos + 2] & 0xc7u) != 0x05u) {
        return std::nullopt;
    }
    const int64_t dst = static_cast<int64_t>(pos + 7) + readI32(image, pos + 3);
    if (dst < 0 || static_cast<size_t>(dst) >= image.size()) return std::nullopt;
    return DecodedRip{static_cast<size_t>(dst), 7};
}

inline std::optional<DecodedRip> decodeRipMov32(std::span<const uint8_t> image, size_t pos, size_t hi) {
    if (hi > image.size()) return std::nullopt;
    if (pos + 6 <= hi && image[pos] == 0x8b && (image[pos + 1] & 0xc7u) == 0x05u) {
        const int64_t dst = static_cast<int64_t>(pos + 6) + readI32(image, pos + 2);
        if (dst >= 0 && static_cast<size_t>(dst) < image.size()) {
            return DecodedRip{static_cast<size_t>(dst), 6};
        }
    }
    if (pos + 7 <= hi && (image[pos] == 0x44 || image[pos] == 0x41) && image[pos + 1] == 0x8b
        && (image[pos + 2] & 0xc7u) == 0x05u) {
        const int64_t dst = static_cast<int64_t>(pos + 7) + readI32(image, pos + 3);
        if (dst >= 0 && static_cast<size_t>(dst) < image.size()) {
            return DecodedRip{static_cast<size_t>(dst), 7};
        }
    }
    return std::nullopt;
}

inline std::optional<DecodedRip> decodeRipMov64(std::span<const uint8_t> image, size_t pos, size_t hi) {
    if (pos + 7 > hi || hi > image.size()) return std::nullopt;
    const uint8_t b0 = image[pos];
    if ((b0 != 0x48 && b0 != 0x4c) || image[pos + 1] != 0x8b || (image[pos + 2] & 0xc7u) != 0x05u) {
        return std::nullopt;
    }
    const int64_t dst = static_cast<int64_t>(pos + 7) + readI32(image, pos + 3);
    if (dst < 0 || static_cast<size_t>(dst) >= image.size()) return std::nullopt;
    return DecodedRip{static_cast<size_t>(dst), 7};
}

inline bool parsePe(std::span<const uint8_t> image, PeView& view, std::string& diag) {
    IMAGE_DOS_HEADER dos{};
    if (!readPod(image, 0, dos) || dos.e_magic != IMAGE_DOS_SIGNATURE || dos.e_lfanew < 0 || dos.e_lfanew > 4096) {
        diag = "invalid DOS header";
        return false;
    }
    IMAGE_NT_HEADERS64 nt{};
    const size_t ntOff = static_cast<size_t>(dos.e_lfanew);
    if (!readPod(image, ntOff, nt) || nt.Signature != IMAGE_NT_SIGNATURE
        || nt.FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64
        || nt.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) {
        diag = "invalid PE64 header";
        return false;
    }
    view.image = image;
    if (nt.OptionalHeader.NumberOfRvaAndSizes > IMAGE_DIRECTORY_ENTRY_EXPORT) {
        view.exportDir = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
    }
    if (nt.OptionalHeader.NumberOfRvaAndSizes > IMAGE_DIRECTORY_ENTRY_IMPORT) {
        view.importDir = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    }

    const size_t secBase = ntOff + offsetof(IMAGE_NT_HEADERS64, OptionalHeader) + nt.FileHeader.SizeOfOptionalHeader;
    Range pdata{};
    for (uint16_t i = 0; i < nt.FileHeader.NumberOfSections; ++i) {
        IMAGE_SECTION_HEADER sec{};
        if (!readPod(image, secBase + static_cast<size_t>(i) * sizeof(IMAGE_SECTION_HEADER), sec)) break;
        const size_t va = sec.VirtualAddress;
        const size_t span = std::max<size_t>(sec.Misc.VirtualSize, sec.SizeOfRawData);
        const size_t end = std::min(image.size(), va + span);
        if (va >= end) continue;
        const char* rawName = reinterpret_cast<const char*>(sec.Name);
        size_t nameLen = 0;
        while (nameLen < 8 && rawName[nameLen] != '\0') ++nameLen;
        const std::string_view name(rawName, nameLen);
        if (name == ".text") {
            view.text = {va, std::min(image.size(), va + static_cast<size_t>(sec.Misc.VirtualSize))};
        } else if (name == ".pdata") {
            pdata = {va, std::min(image.size(), va + static_cast<size_t>(sec.Misc.VirtualSize))};
        }
        if ((sec.Characteristics & IMAGE_SCN_MEM_WRITE) != 0 && (sec.Characteristics & IMAGE_SCN_MEM_EXECUTE) == 0) {
            view.dataRanges.push_back({va, end});
        }
    }
    if (view.text.begin >= view.text.end) {
        diag = "missing .text section";
        return false;
    }
    if (pdata.begin >= pdata.end) {
        diag = "missing .pdata section";
        return false;
    }
    for (size_t off = pdata.begin; off + sizeof(RUNTIME_FUNCTION) <= pdata.end; off += sizeof(RUNTIME_FUNCTION)) {
        RUNTIME_FUNCTION rf{};
        if (!readPod(image, off, rf)) break;
        if (rf.BeginAddress == 0 && rf.EndAddress == 0) break;
        if (rf.BeginAddress < rf.EndAddress && rf.EndAddress <= image.size()) {
            view.funcs.push_back({rf.BeginAddress, rf.EndAddress});
        }
    }
    std::sort(view.funcs.begin(), view.funcs.end(), [](const Range& a, const Range& b) { return a.begin < b.begin; });
    if (view.funcs.empty()) {
        diag = "empty .pdata function table";
        return false;
    }
    return true;
}

} // namespace detail

inline bool resolvePortDynamic(std::span<const uint8_t> image, PortLayout& out, std::string& diag) {
    out = {};
    diag.clear();
    detail::PeView pe;
    if (!detail::parsePe(image, pe, diag)) return false;

    // 1. CopyFrame via IAT vcruntime*.dll!memcpy + unique FF 25 <disp32> thunk in .text
    const auto iatSlots = pe.findImportIatRvas("vcruntime", "memcpy");
    if (iatSlots.size() != 1) {
        diag = "memcpy IAT slot count != 1 (" + std::to_string(iatSlots.size()) + ")";
        return false;
    }
    std::vector<size_t> copyHits;
    for (size_t p = pe.text.begin; p + 6 <= pe.text.end; ++p) {
        if (image[p] != 0xff || image[p + 1] != 0x25) continue;
        const int64_t dst = static_cast<int64_t>(p + 6) + detail::readI32(image, p + 2);
        if (dst == static_cast<int64_t>(iatSlots[0])) copyHits.push_back(p);
    }
    if (copyHits.size() != 1) {
        diag = "CopyFrame thunk count != 1 (" + std::to_string(copyHits.size()) + ")";
        return false;
    }
    out.copyFrame = copyHits[0];
    std::memcpy(out.copyEntry.data(), image.data() + out.copyFrame, out.copyEntry.size());

    // 2. RecomputeFk + FkPositions + FkRotations + RigParents
    struct FkCandidate {
        size_t fn{};
        size_t fkPos{};
        size_t fkRot{};
        size_t rigParents{};
    };
    std::vector<FkCandidate> fkCands;
    constexpr std::array<uint8_t, 12> fkLimitSig = {0x81,0xfa,0x00,0x08,0x00,0x00, 0x41,0xb8,0x00,0x08,0x00,0x00};
    for (size_t p = pe.text.begin; p + fkLimitSig.size() <= pe.text.end; ++p) {
        if (std::memcmp(image.data() + p, fkLimitSig.data(), fkLimitSig.size()) != 0) continue;
        const auto fn = pe.findFunc(p);
        if (!fn || p - fn->begin >= 0x80) continue;
        if (fn->begin + sizeof(RecomputeFkPrefix) + 7 > fn->end) continue;
        if (std::memcmp(image.data() + fn->begin, RecomputeFkPrefix, sizeof(RecomputeFkPrefix)) != 0
            || !hasSubRsp(image, fn->begin + sizeof(RecomputeFkPrefix))) {
            continue;
        }
        // Chaque tableau se reconnaît au registre que charge son `lea` : rdx (rotations, pas de 16 o.), r9 (parents,
        // int16) et r11 (positions, pas de 12 o.). Jusqu'en 0.2.8.5 les positions précédaient les rotations, accolées ;
        // en 0.2.9 l'éditeur de liens les range ailleurs, l'adjacence ne peut donc plus servir d'indice.
        std::vector<std::pair<unsigned, size_t>> leas;
        const size_t scanHi = std::min(fn->end, p + 0x80);
        for (size_t q = p; q < scanHi; ++q) {
            if (const auto d = detail::decodeRipLea(image, q, fn->end); d && pe.isData(d->target)) {
                const unsigned reg = ((image[q + 2] >> 3) & 7u) + (image[q] == 0x4c ? 8u : 0u);
                leas.push_back({reg, d->target});
            }
        }
        size_t fkPos = 0, fkRot = 0, parents = 0;
        unsigned seen = 0;
        for (const auto& [reg, target] : leas) {
            if (reg == 2) { fkRot = target; seen |= 1u; }
            else if (reg == 9) { parents = target; seen |= 2u; }
            else if (reg == 11) { fkPos = target; seen |= 4u; }
        }
        if (leas.size() != 3 || seen != 7u) continue;
        const bool disjoint = fkPos + MaxRigBones * 12 <= fkRot || fkRot + MaxRigBones * 16 <= fkPos;
        if (disjoint) {
            fkCands.push_back({fn->begin, fkPos, fkRot, parents});
        }
    }
    if (fkCands.size() != 1) {
        diag = "RecomputeFk candidate count != 1 (" + std::to_string(fkCands.size()) + ")";
        return false;
    }
    out.recomputeFk = fkCands[0].fn;
    out.fkPositions = fkCands[0].fkPos;
    out.fkRotations = fkCands[0].fkRot;
    out.rigParents = fkCands[0].rigParents;

    // 3. VRIK_ApplyCyberwarePose -> PublishCalls, FinalMantisFkCall, ReadBodyWorldCall/Target, MantisFkCall, DeploymentScale, DeploymentIndices
    constexpr std::array<uint8_t, 6> movR8d4b8 = {0x41,0xb8,0xb8,0x04,0x00,0x00};
    std::map<size_t, std::pair<detail::Range, std::vector<size_t>>> publishByFn;
    for (const size_t c : pe.findCallsTo(out.copyFrame, pe.text.begin, pe.text.end)) {
        const size_t winLo = c > pe.text.begin + 40 ? c - 40 : pe.text.begin;
        if (!detail::bytesContain(image.subspan(winLo, c - winLo), movR8d4b8)) continue;
        const auto fn = pe.findFunc(c);
        if (!fn) continue;
        auto& entry = publishByFn[fn->begin];
        entry.first = *fn;
        entry.second.push_back(c);
    }
    struct CybCandidate {
        detail::Range fn{};
        std::array<size_t, 2> publishCalls{};
        std::vector<size_t> fkCalls;
    };
    std::vector<CybCandidate> cybCands;
    for (auto& [_, pair] : publishByFn) {
        if (pair.second.size() != 2) continue;
        auto fkIn = pe.findCallsTo(out.recomputeFk, pair.first.begin, pair.first.end);
        if (fkIn.size() < 4) continue;
        std::sort(pair.second.begin(), pair.second.end());
        cybCands.push_back({pair.first, {pair.second[0], pair.second[1]}, std::move(fkIn)});
    }
    if (cybCands.size() != 1) {
        diag = "ApplyCyberwarePose candidate count != 1 (" + std::to_string(cybCands.size()) + ")";
        return false;
    }
    const auto& cybFn = cybCands[0].fn;
    out.publishCalls = cybCands[0].publishCalls;
    const auto& cybFkCalls = cybCands[0].fkCalls;

    // 3a. FinalMantisFkCall + ReadBodyWorldCall + ReadBodyWorld
    struct FinalCand {
        size_t fkCall{};
        size_t readCall{};
        size_t readTarget{};
    };
    std::vector<FinalCand> finalCands;
    for (const size_t c : cybFkCalls) {
        const size_t preLo = c > cybFn.begin + 0x40 ? c - 0x40 : cybFn.begin;
        bool hasCmp2 = false;
        for (size_t k = preLo; k + 7 <= c; ++k) {
            if (image[k] == 0x83 && image[k + 1] == 0x3d && image[k + 6] == 2) {
                hasCmp2 = true;
                break;
            }
        }
        if (!hasCmp2) continue;
        const size_t scanHi = std::min(cybFn.end, c + 0x70);
        for (size_t p = c + 5; p + 9 <= scanHi; ++p) {
            if (image[p] == 0xe8 && image[p + 5] == 0x84 && image[p + 6] == 0xc0
                && image[p + 7] == 0x0f && image[p + 8] == 0x84) {
                const int64_t tgt = static_cast<int64_t>(p + 5) + detail::readI32(image, p + 1);
                if (tgt >= 0 && pe.isCode(static_cast<size_t>(tgt))) {
                    finalCands.push_back({c, p, static_cast<size_t>(tgt)});
                }
                break;
            }
        }
    }
    if (finalCands.size() != 1) {
        diag = "FinalMantisFkCall candidate count != 1 (" + std::to_string(finalCands.size()) + ")";
        return false;
    }
    out.finalMantisFkCall = finalCands[0].fkCall;
    out.readBodyWorldCall = finalCands[0].readCall;
    out.readBodyWorld = finalCands[0].readTarget;

    // 3b. MantisFkCall + DeploymentScale
    struct MantisCand {
        size_t fkCall{};
        size_t sidesRva{};
        size_t scaleRva{};
    };
    std::vector<MantisCand> mantisCands;
    for (const size_t c : cybFkCalls) {
        if (c >= out.finalMantisFkCall || c + 12 > cybFn.end) continue;
        if (image[c + 5] != 0x80 || image[c + 6] != 0xbd || image[c + 11] != 1) continue;
        bool hasRig = false;
        size_t sidesRva = 0;
        const size_t scanHi = std::min(cybFn.end, c + 0x70);
        for (size_t p = c + 12; p < scanHi; ++p) {
            if (const auto d = detail::decodeRipLea(image, p, cybFn.end); d && d->target == out.rigParents) {
                hasRig = true;
            }
            if (sidesRva == 0) {
                if (const auto m = detail::decodeRipMov32(image, p, cybFn.end); m && pe.isData(m->target)) {
                    sidesRva = m->target;
                }
            }
        }
        if (!hasRig || sidesRva < 8) continue;
        const size_t scaleRva = sidesRva - 8;
        if (!pe.isData(scaleRva)) continue;
        float scales[2]{};
        if (!detail::readPod(image, scaleRva, scales)) continue;
        if (!(std::isfinite(scales[0]) && std::isfinite(scales[1])
              && scales[0] >= 0.5f && scales[0] <= 2.0f && scales[1] >= 0.5f && scales[1] <= 2.0f)) {
            continue;
        }
        bool scaleRef = false;
        for (size_t p = cybFn.begin; p < c; ++p) {
            if (const auto d = detail::decodeRipLea(image, p, c); d && d->target == scaleRva) {
                scaleRef = true;
                break;
            }
        }
        if (scaleRef) mantisCands.push_back({c, sidesRva, scaleRva});
    }
    if (mantisCands.size() != 1) {
        diag = "MantisFkCall candidate count != 1 (" + std::to_string(mantisCands.size()) + ")";
        return false;
    }
    out.mantisFkCall = mantisCands[0].fkCall;
    out.deploymentScale = mantisCands[0].scaleRva;
    const size_t sidesRva = mantisCands[0].sidesRva;

    // 3c. DeploymentIndices inside [MantisFkCall - 0x700 .. MantisFkCall]
    std::vector<size_t> depIdxCands;
    const size_t depLo = out.mantisFkCall > cybFn.begin + 0x700 ? out.mantisFkCall - 0x700 : cybFn.begin;
    for (size_t p = depLo; p < out.mantisFkCall; ++p) {
        const auto d = detail::decodeRipLea(image, p, out.mantisFkCall);
        if (!d || !pe.isData(d->target)) continue;
        if (d->target == out.rigParents || d->target == out.fkPositions || d->target == out.fkRotations
            || d->target == out.deploymentScale || d->target == sidesRva) {
            continue;
        }
        if (std::find(depIdxCands.begin(), depIdxCands.end(), d->target) == depIdxCands.end()) {
            depIdxCands.push_back(d->target);
        }
    }
    if (depIdxCands.size() != 1) {
        diag = "DeploymentIndices candidate count != 1 (" + std::to_string(depIdxCands.size()) + ")";
        return false;
    }
    out.deploymentIndices = depIdxCands[0];

    // 4. RoomscaleRegistration + RoomscaleMove + RoomscalePlayer
    // Descripteur d'accroche du port : {nom, 7, adresse dans le jeu, détour, ...}. L'adresse dans le jeu change avec le
    // build de Cyberpunk (0x1c75b4 jusqu'au port 0.2.8.5, 0x6cdde0 en 0.2.9 pour 2.51) : elle est masquée, et le détour
    // doit porter le prologue de RoomscaleMove.
    constexpr std::array<uint8_t, 12> rsLenField = {0x48,0xc7,0x45,0xb8,0x07,0x00,0x00,0x00, 0x48,0xc7,0x45,0xc0};
    constexpr std::array<uint8_t, 3> leaRax = {0x48,0x8d,0x05};
    std::vector<size_t> rsHits;
    for (size_t p = pe.text.begin + rsLenField.size() - 4; p + 15 <= pe.text.end; ++p) {
        const size_t lenField = p - 8;
        if (std::memcmp(image.data() + lenField, rsLenField.data(), rsLenField.size()) != 0) continue;
        if (std::memcmp(image.data() + p + 8, leaRax.data(), leaRax.size()) != 0) continue;
        const int64_t detour = static_cast<int64_t>(p + 15) + detail::readI32(image, p + 11);
        if (detour < 0 || !pe.isCode(static_cast<size_t>(detour))
            || static_cast<size_t>(detour) + sizeof(RoomscaleMoveEntry) + 7 > pe.text.end
            || std::memcmp(image.data() + detour, RoomscaleMoveEntry, sizeof(RoomscaleMoveEntry)) != 0
            || !hasSubRsp(image, static_cast<size_t>(detour) + sizeof(RoomscaleMoveEntry))) {
            continue;
        }
        rsHits.push_back(p);
    }
    if (rsHits.size() != 1) {
        diag = "RoomscaleRegistration hit count != 1 (" + std::to_string(rsHits.size()) + ")";
        return false;
    }
    out.roomscaleRegistration = rsHits[0];
    std::memcpy(out.roomscaleRegistrationBytes.data(), image.data() + out.roomscaleRegistration,
                out.roomscaleRegistrationBytes.size());
    const int64_t rsMove = static_cast<int64_t>(out.roomscaleRegistration + 8 + 7)
        + detail::readI32(image, out.roomscaleRegistration + 11);
    if (rsMove < 0 || !pe.isCode(static_cast<size_t>(rsMove))) {
        diag = "RoomscaleMove target outside .text";
        return false;
    }
    out.roomscaleMove = static_cast<size_t>(rsMove);
    if (out.roomscaleMove + sizeof(RoomscaleMoveEntry) + 7 > pe.text.end
        || std::memcmp(image.data() + out.roomscaleMove, RoomscaleMoveEntry, sizeof(RoomscaleMoveEntry)) != 0
        || !hasSubRsp(image, out.roomscaleMove + sizeof(RoomscaleMoveEntry))) {
        diag = "RoomscaleMove prologue mismatch";
        return false;
    }
    std::vector<size_t> m64;
    const size_t rsScanHi = std::min(pe.text.end, out.roomscaleMove + 0xc0);
    for (size_t p = out.roomscaleMove; p < rsScanHi && m64.size() < 2; ++p) {
        if (const auto d = detail::decodeRipMov64(image, p, pe.text.end); d && pe.isData(d->target)) {
            m64.push_back(d->target);
        }
    }
    if (m64.size() != 2 || m64[0] < m64[1] || m64[0] - m64[1] != 0x10) {
        diag = "RoomscalePlayer pair mismatch";
        return false;
    }
    out.roomscalePlayer = m64[1];

    // 5. ApplyHandStop + HandStopCalls[0..1] via export CyberpunkVR_DebugHandStop
    const auto dhs = pe.findExport("CyberpunkVR_DebugHandStop");
    if (!dhs) {
        diag = "missing export CyberpunkVR_DebugHandStop";
        return false;
    }
    std::map<size_t, size_t> ahsCounts;
    for (const size_t r : pe.findRipRefs(*dhs)) {
        const auto fn = pe.findFunc(r);
        if (!fn || fn->begin + sizeof(ApplyHandStopEntry) + 7 > fn->end) continue;
        if (std::memcmp(image.data() + fn->begin, ApplyHandStopEntry, sizeof(ApplyHandStopEntry)) == 0
            && hasSubRsp(image, fn->begin + sizeof(ApplyHandStopEntry))) {
            ++ahsCounts[fn->begin];
        }
    }
    std::vector<size_t> ahsCands;
    for (const auto& [fnBegin, cnt] : ahsCounts) {
        if (cnt >= 2) ahsCands.push_back(fnBegin);
    }
    if (ahsCands.size() != 1) {
        diag = "ApplyHandStop candidate count != 1 (" + std::to_string(ahsCands.size()) + ")";
        return false;
    }
    out.applyHandStop = ahsCands[0];

    constexpr std::array<uint8_t, 2> xorEcxEcx = {0x31, 0xc9};
    constexpr std::array<uint8_t, 5> movEcx1 = {0xb9, 0x01, 0x00, 0x00, 0x00};
    auto findLast = [](std::span<const uint8_t> hay, std::span<const uint8_t> needle) -> std::optional<size_t> {
        if (needle.empty() || needle.size() > hay.size()) return std::nullopt;
        for (size_t i = hay.size() - needle.size(); ; --i) {
            if (std::memcmp(hay.data() + i, needle.data(), needle.size()) == 0) return i;
            if (i == 0) break;
        }
        return std::nullopt;
    };
    std::vector<size_t> hs0, hs1;
    for (const size_t c : pe.findCallsTo(out.applyHandStop, pe.text.begin, pe.text.end)) {
        if (c < pe.text.begin + 32 || c + 7 > pe.text.end) continue;
        if (image[c + 5] != 0x80 || image[c + 6] != 0x3d) continue;
        const auto pre = image.subspan(c - 32, 32);
        const auto pos0 = findLast(pre, xorEcxEcx);
        const auto pos1 = findLast(pre, movEcx1);
        if (pos0 && (!pos1 || *pos0 > *pos1)) hs0.push_back(c);
        else if (pos1 && (!pos0 || *pos1 > *pos0)) hs1.push_back(c);
    }
    if (hs0.size() != 1 || hs1.size() != 1) {
        diag = "HandStopCalls counts != (1,1) (" + std::to_string(hs0.size()) + "," + std::to_string(hs1.size()) + ")";
        return false;
    }
    out.handStopCalls = {hs0[0], hs1[0]};

    // 6. SyncLegShadowsFkCall + LegOwned
    std::map<size_t, std::pair<detail::Range, std::vector<size_t>>> fkByFn;
    for (const size_t c : pe.findCallsTo(out.recomputeFk, pe.text.begin, pe.text.end)) {
        const auto fn = pe.findFunc(c);
        if (!fn) continue;
        auto& entry = fkByFn[fn->begin];
        entry.first = *fn;
        entry.second.push_back(c);
    }
    constexpr std::array<uint8_t, 6> cmpEcx7ff = {0x81,0xf9,0xff,0x07,0x00,0x00};
    std::vector<std::pair<size_t, size_t>> syncCands;
    for (auto& [_, pair] : fkByFn) {
        if (pair.second.size() != 2) continue;
        const auto& fn = pair.first;
        std::vector<size_t> legTargets;
        for (size_t p = fn.begin; p + cmpEcx7ff.size() <= fn.end; ++p) {
            if (std::memcmp(image.data() + p, cmpEcx7ff.data(), cmpEcx7ff.size()) != 0) continue;
            const size_t scanHi = std::min(fn.end, p + 32);
            for (size_t q = p + cmpEcx7ff.size(); q + 7 <= scanHi; ++q) {
                const auto d = detail::decodeRipLea(image, q, fn.end);
                if (!d || !pe.isData(d->target)) continue;
                const size_t nxt = q + 7;
                const bool cmpByte0 =
                    (nxt + 5 <= fn.end && (image[nxt] & 0xf0u) == 0x40u
                     && image[nxt + 1] == 0x80 && image[nxt + 2] == 0x3c && image[nxt + 4] == 0x00)
                    || (nxt + 4 <= fn.end && image[nxt] == 0x80 && image[nxt + 1] == 0x3c && image[nxt + 3] == 0x00);
                if (cmpByte0 && std::find(legTargets.begin(), legTargets.end(), d->target) == legTargets.end()) {
                    legTargets.push_back(d->target);
                }
            }
        }
        if (legTargets.size() == 1) {
            std::sort(pair.second.begin(), pair.second.end());
            syncCands.push_back({pair.second[0], legTargets[0]});
        }
    }
    if (syncCands.size() != 1) {
        diag = "SyncLegShadows candidate count != 1 (" + std::to_string(syncCands.size()) + ")";
        return false;
    }
    out.syncLegShadowsFkCall = syncCands[0].first;
    out.legOwned = syncCands[0].second;

    // 7. LegIndices[2][3] via export CyberpunkVR_DebugToes -> VRIK_PublishBodyBones
    const auto toes = pe.findExport("CyberpunkVR_DebugToes");
    if (!toes) {
        diag = "missing export CyberpunkVR_DebugToes";
        return false;
    }
    std::map<size_t, detail::Range> toesFns;
    for (const size_t r : pe.findRipRefs(*toes)) {
        if (const auto fn = pe.findFunc(r)) toesFns[fn->begin] = *fn;
    }
    if (toesFns.size() != 1) {
        diag = "DebugToes function count != 1 (" + std::to_string(toesFns.size()) + ")";
        return false;
    }
    const auto toesFn = toesFns.begin()->second;
    std::vector<std::array<size_t, 6>> legRuns;
    for (size_t cur = toesFn.begin; cur + 48 <= toesFn.end; ) {
        const auto d0 = detail::decodeRipMov32(image, cur, toesFn.end);
        if (!d0 || !pe.isData(d0->target)) {
            ++cur;
            continue;
        }
        size_t p = cur;
        std::vector<size_t> addrs;
        while (p < toesFn.end) {
            const auto dm = detail::decodeRipMov32(image, p, toesFn.end);
            if (!dm || !pe.isData(dm->target)) break;
            addrs.push_back(dm->target);
            p += dm->length;
        }
        if (addrs.size() >= 8) {
            std::array<size_t, 6> last6{};
            bool validVals = true;
            for (size_t i = 0; i < 6; ++i) {
                const size_t addr = addrs[addrs.size() - 6 + i];
                last6[i] = addr;
                int32_t v = 0;
                if (!detail::readPod(image, addr, v) || v < -1 || v >= static_cast<int32_t>(MaxRigBones)) {
                    validVals = false;
                    break;
                }
            }
            if (validVals) legRuns.push_back(last6);
            cur = p;
        } else {
            ++cur;
        }
    }
    if (legRuns.size() != 1) {
        diag = "LegIndices run count != 1 (" + std::to_string(legRuns.size()) + ")";
        return false;
    }
    const auto& lr = legRuns[0];
    out.legIndices = {{{lr[0], lr[1], lr[2]}, {lr[3], lr[4], lr[5]}}};

    // 8. Final bounds and layout integrity verification
    if (image.size() < out.rigParents + MaxRigBones * sizeof(int16_t)
        || image.size() < out.fkPositions + MaxRigBones * 3 * sizeof(float)
        || image.size() < out.fkRotations + MaxRigBones * 4 * sizeof(float)
        || image.size() < out.legOwned + MaxRigBones) {
        diag = "resolved data target exceeds image bounds";
        return false;
    }
    if (!callMatches(image, out.mantisFkCall, out.recomputeFk)
        || !callMatches(image, out.finalMantisFkCall, out.recomputeFk)
        || !callMatches(image, out.publishCalls[0], out.copyFrame)
        || !callMatches(image, out.publishCalls[1], out.copyFrame)
        || !callMatches(image, out.handStopCalls[0], out.applyHandStop)
        || !callMatches(image, out.handStopCalls[1], out.applyHandStop)
        || !callMatches(image, out.readBodyWorldCall, out.readBodyWorld)
        || !callMatches(image, out.syncLegShadowsFkCall, out.recomputeFk)) {
        diag = "call target cross-check failed";
        return false;
    }
    out.version = "dynamic";
    return true;
}

inline bool portLayoutsEqual(const PortLayout& a, const PortLayout& b) {
    return a.recomputeFk == b.recomputeFk
        && a.copyFrame == b.copyFrame
        && a.mantisFkCall == b.mantisFkCall
        && a.finalMantisFkCall == b.finalMantisFkCall
        && a.publishCalls == b.publishCalls
        && a.deploymentIndices == b.deploymentIndices
        && a.deploymentScale == b.deploymentScale
        && a.rigParents == b.rigParents
        && a.roomscaleRegistration == b.roomscaleRegistration
        && a.roomscaleMove == b.roomscaleMove
        && a.roomscaleRegistrationBytes == b.roomscaleRegistrationBytes
        && a.roomscalePlayer == b.roomscalePlayer
        && a.applyHandStop == b.applyHandStop
        && a.handStopCalls == b.handStopCalls
        && a.readBodyWorld == b.readBodyWorld
        && a.readBodyWorldCall == b.readBodyWorldCall
        && a.syncLegShadowsFkCall == b.syncLegShadowsFkCall
        && a.fkPositions == b.fkPositions
        && a.fkRotations == b.fkRotations
        && a.legOwned == b.legOwned
        && a.legIndices == b.legIndices
        && a.copyEntry == b.copyEntry;
}

} // namespace pco
