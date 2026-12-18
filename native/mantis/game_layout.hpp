#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <span>

namespace pco {
// Builds de Cyberpunk2077.exe pris en charge. Le port VR n'active la VR que sur le build pour lequel il a été compilé
// (horodatage de l'en-tête PE) ; la même clé choisit ici les adresses du jeu. Un build inconnu laisse les fonctions
// concernées inactives, sans plantage.
//
// Provenance des adresses 2.51 (10 décembre 2026, analyse statique, aucun lancement) :
// - table du contrôleur et site du plan : constantes du port 0.2.9 aux mêmes instructions que dans le 0.2.8.5
//   (0x31eb5e8 et 0x4a0983 en 2.50), chacune unique dans le binaire ;
// - joint D6 : fabrique et table relevées dans le port 0.2.9, les 14 emplacements relus dans l'exécutable 2.51 ;
//   les écarts entre fonctions sont identiques à ceux de 2.50 (PhysX3Extensions inchangé, décalé de 0x21c0970).
// - appel final de pose (17 décembre 2026) : adresses lues dans le port 0.3.0 installé, puis l'appel, sa cible et les
//   registres relus dans l'exécutable 2.51 (objet +0x08 squelette, +0x18 pose).
struct GameLayout {
    const char* version;
    uint32_t timeDateStamp;
    uint32_t sizeOfImage;
    // Table virtuelle du contrôleur de personnage, que le port compare lui aussi avant d'appliquer le déplacement.
    size_t characterControllerVtable;
    // Lecture du plan de rendu (IRenderProxy+0x9d) que le port remplace pour WeaponPlane : instruction d'origine,
    // variante « scène » écrite en place, et aiguillage du relais (avant le jmp de retour et son déplacement).
    size_t planeSite;
    std::span<const uint8_t> planeOriginal;
    std::span<const uint8_t> planeScene;
    std::span<const uint8_t> planeSelector;
    // PhysX3Extensions lié statiquement : PxD6JointCreate, appel interne contrôlé, table de physx::Ext::D6Joint et
    // fonctions attendues aux 14 emplacements de D6JointSlotOrder (physx_probe.hpp), dans cet ordre.
    size_t d6Factory, d6CreateCall, d6Table;
    std::array<size_t, 14> d6Slots;
    // Mise à jour d'un objet animé : dernier appel, après tous les contrôleurs, de la conversion locale vers modèle
    // (descripteur, squelette). 0 : non vérifié sur ce build, le bassin des ennemis reste immobile.
    size_t poseCall{}, poseConversion{};
};

namespace game_bytes {
// 2.50 : mov sil, [rsi+0x9d] ; relais pushfq / cmp sil, 2 / jne / mov sil, 0 / popfq / jmp.
inline constexpr uint8_t Plane250[] = {0x40,0x8a,0xb6,0x9d,0x00,0x00,0x00};
inline constexpr uint8_t Scene250[] = {0x40,0xb6,0x00,0x90,0x90,0x90,0x90};
inline constexpr uint8_t Selector250[] = {0x9c,0x40,0x80,0xfe,0x02,0x75,0x03,0x40,0xb6,0x00,0x9d,0xe9};
// 2.51 : movzx r15d, byte [r9+0x9d] ; relais pushfq / cmp r15b, 2 / jne / mov r15d, 0 / popfq / jmp.
inline constexpr uint8_t Plane251[] = {0x45,0x0f,0xb6,0xb9,0x9d,0x00,0x00,0x00};
inline constexpr uint8_t Scene251[] = {0x41,0xbf,0x00,0x00,0x00,0x00,0x66,0x90};
inline constexpr uint8_t Selector251[] = {0x9c,0x41,0x80,0xff,0x02,0x75,0x06,0x41,0xbf,0x00,0x00,0x00,0x00,0x9d,0xe9};
}

inline constexpr std::array<GameLayout, 2> KnownGames = {{
    {"2.50", 0x6AD55DAF, 0x0581B000,
     0x31eb5e8,
     0x4a0983, game_bytes::Plane250, game_bytes::Scene250, game_bytes::Selector250,
     0x1A112B0, 0x1A1138C, 0x3423198,
     {0x1A15C20, 0x1A14040, 0x1A16040, 0x1A16050, 0x1A142E0, 0x1A160C0, 0x1A16080,
      0x1A15160, 0x1A11A50, 0x1A11A30, 0x1A11B30, 0x1A11B10, 0x1A11E50, 0x1A11E10}},
    {"2.51", 0x6B0DCF48, 0x06BBF000,
     0x448ed40,
     0x35cf748, game_bytes::Plane251, game_bytes::Scene251, game_bytes::Selector251,
     0x3BD1C20, 0x3BD1CFC, 0x42C4B58,
     {0x3BD6590, 0x3BD49B0, 0x3BD69B0, 0x3BD69C0, 0x3BD4C50, 0x3BD6A30, 0x3BD69F0,
      0x3BD5AD0, 0x3BD23C0, 0x3BD23A0, 0x3BD24A0, 0x3BD2480, 0x3BD27C0, 0x3BD2780},
     0x38a714a, 0x38b5130},
}};

inline const GameLayout* gameByHeader(uint32_t timeDateStamp, uint32_t sizeOfImage) {
    for (const auto& game : KnownGames) {
        if (game.timeDateStamp == timeDateStamp && game.sizeOfImage == sizeOfImage) return &game;
    }
    return nullptr;
}

// Build d'une image PE x64 chargée (Cyberpunk2077.exe : GetModuleHandleW(nullptr)), d'après son en-tête. Lecture
// directe des champs, sans <Windows.h>, pour que les tests hors jeu puissent inclure cet en-tête.
inline const GameLayout* gameAt(const void* module) {
    const auto* base = static_cast<const uint8_t*>(module);
    if (!base || base[0] != 'M' || base[1] != 'Z') return nullptr;
    int32_t lfanew{};
    std::memcpy(&lfanew, base + 0x3c, sizeof(lfanew));
    if (lfanew < 0 || lfanew > 4096) return nullptr;
    const auto* nt = base + lfanew;
    uint16_t machine{};
    uint32_t stamp{}, imageSize{};
    std::memcpy(&machine, nt + 4, sizeof(machine));
    std::memcpy(&stamp, nt + 8, sizeof(stamp));
    std::memcpy(&imageSize, nt + 24 + 56, sizeof(imageSize));
    if (std::memcmp(nt, "PE\0\0", 4) != 0 || machine != 0x8664) return nullptr;
    return gameByHeader(stamp, imageSize);
}
}
