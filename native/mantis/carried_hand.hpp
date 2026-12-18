#pragma once

#include <atomic>
#include <cstdint>
#include <utility>

// Le jeu garde la lame dans l'emplacement de sa main habituelle, même quand les scripts l'ont passée à l'autre main.
// Le port croit alors qu'elle frappe encore de la première : ses lectures sont remises dans l'ordre de la vraie main.
namespace pco {
class CarriedHand {
public:
    // side : 0 gauche, 1 droite, autre chose pour rendre la main au port.
    void take(int side, uint64_t until) {
        // Publier la main et son échéance ensemble. Un changement de main et
        // l'échantillonnage de la pose peuvent tomber sur deux fils différents.
        const bool active = until && (side == 0 || side == 1);
        claim.store(active ? (until << 1) | uint64_t(side) : 0, std::memory_order_release);
    }
    // `native` : le port tient l'arme pour gauchère.
    bool left(uint64_t now, bool native) const {
        const int held = side(now);
        return held < 0 ? native : held == 0;
    }
    bool moved(uint64_t now, bool native) const { return left(now, native) != native; }
    // Le lancer du port part toujours de sa main à lui.
    bool throws(uint64_t now, bool native) const { return !moved(now, native); }
    // Lignes du port : en-tête, autre main, main de l'arme, puis leurs rotations.
    template<class Rows>
    void order(uint64_t now, bool native, Rows& rows) const {
        if (rows.size() < 5 || !moved(now, native)) return;
        std::swap(rows[1], rows[2]);
        std::swap(rows[3], rows[4]);
    }

private:
    int side(uint64_t now) const {
        const auto token = claim.load(std::memory_order_acquire);
        return now < (token >> 1) ? int(token & 1) : -1;
    }
    std::atomic<uint64_t> claim{};
};
}
