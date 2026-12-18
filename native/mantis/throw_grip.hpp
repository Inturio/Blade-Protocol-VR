#pragma once

#include <algorithm>
#include <cstdint>

// Le port arme un lancer à la pression du grip, une fois la visée commencée, et lance à son ouverture.
// Une lame tenue par le grip est déjà serrée quand la visée commence : le port ne s'armerait jamais.
// Une seule trame ouverte, au début de la visée, lui fait voir cette pression.
namespace pco {
class ThrowGrip {
public:
    // Seuils du port : ouvert jusqu'à 0,35, serré à partir de 0,65. Il repart de zéro après 0,1 s sans trame.
    static constexpr float Open = .35f, Pressed = .70f;
    static constexpr uint64_t Gap = 100;

    float filter(uint64_t now, float grip) {
        const bool begins = !last || now-last > Gap;
        last = now;
        if (begins) {
            carried = grip > Open;
            return carried ? 0.f : grip;
        }
        carried = carried && grip > Open;
        return carried ? std::max(grip, Pressed) : grip;
    }

    // Main perdue de vue : le port oublie son lancer, la trame suivante en commence un autre.
    void lost() { last = 0; }

private:
    uint64_t last{};
    bool carried{};
};
}
