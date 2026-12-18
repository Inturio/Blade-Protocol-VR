#pragma once

#include <array>
#include <cmath>
#include <cstdint>

// Le port apprend une seule fois par partie comment la main tient l'arme de hanche : il lit l'emplacement de l'arme
// dans le poignet et retient la mesure dès que deux lectures de suite donnent la même rotation. Juste après un
// chargement, ses repères ne sont pas prêts et l'arme est lue à des centaines de mètres. Cette mesure apprise, la main
// se tord à chaque dégainage sans jamais rejoindre le manche.
// Une lecture hors de portée du corps reçoit donc une rotation toujours différente : elle n'est jamais retenue.
namespace pco {
class HoldGuard {
public:
    using Row = std::array<float, 4>;
    // Repère du modèle, aux pieds de V : une main n'y dépasse pas cette distance.
    static constexpr float Reach = 2.5f;

    // Ordre exact des appels du port : poignet, rotation du poignet, position de l'arme, ses trois axes.
    void bonePosition() { stage = 1; }
    void boneRotation() { stage = stage == 1 ? 2 : 0; }
    void point(const Row& p) {
        const bool held = std::sqrt(p[0]*p[0]+p[1]*p[1]+p[2]*p[2]) <= Reach;
        stage = stage == 2 && !held ? 3 : 0;
        if (stage) ++turn;
    }
    void direction(Row& d) {
        if (stage < 3) {
            stage = 0;
            return;
        }
        const float angle = float(turn%360)*Step, c = std::cos(angle), s = std::sin(angle);
        d = {c*d[0]-s*d[1], s*d[0]+c*d[1], d[2], d[3]};
        stage = stage == 5 ? 0 : stage+1;
    }
    uint32_t refused() const { return turn; }

private:
    static constexpr float Step = 37.f*.017453293f;
    uint32_t turn{};
    int stage{};
};
}
