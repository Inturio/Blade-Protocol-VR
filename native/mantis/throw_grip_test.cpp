#include "carried_hand.hpp"
#include "throw_grip.hpp"

#include <array>
#include <cstdio>
#include <cstdlib>

// Le port (weapon_combat.rs, throw_update) : le lancer s'arme à la pression du grip et part à son ouverture.
struct Port {
    bool known{}, down{}, held{};
    int throws{};
    void aim(float grip) {
        if (!known) {
            known = true;
            down = grip > .35f;
            return;
        }
        const bool now = down ? grip > .35f : grip >= .65f;
        if (now && !down) held = true;
        else if (!now && down && held) { held = false; ++throws; }
        down = now;
    }
    void leave() { *this = {.throws=throws}; }
};

static void check(const char* what, bool ok) {
    if (ok) return;
    std::fprintf(stderr, "throw grip: %s\n", what);
    std::exit(1);
}

int main() {
    Port port;
    pco::ThrowGrip grip;
    uint64_t now = 1000;
    const auto aim = [&](float value, int frames = 1, uint64_t step = 14) {
        for (int i = 0; i < frames; ++i) port.aim(grip.filter(now += step, value));
    };

    aim(1.f, 20);
    check("nothing leaves while the hand is closed", port.throws == 0 && port.held);
    aim(0.f);
    check("a knife held by the grip is thrown when the hand opens", port.throws == 1);
    aim(0.f, 10);
    check("only once", port.throws == 1);

    port.leave();
    now += 400;
    aim(0.f, 10);
    aim(1.f, 10);
    aim(.1f);
    check("the original gesture stays: aim, squeeze, open", port.throws == 2);

    port.leave();
    now += 400;
    aim(.5f, 10);
    check("a soft grip arms it too", port.held && port.throws == 2);
    aim(.2f);
    check("and throws when it opens", port.throws == 3);

    port.leave();
    now += 400;
    aim(1.f, 10);
    aim(1.f, 1, 90);
    aim(1.f, 5);
    check("a hitch in the middle of the aim throws nothing", port.throws == 3 && port.held);

    // Suivi de la main perdu : le port repart de zéro, sans lancer.
    grip.lost();
    port.leave();
    aim(1.f, 3);
    check("tracking lost and found again arms it again", port.throws == 3 && port.held);

    // Lame passée à l'autre main : le port doit la croire là, et frapper avec elle.
    pco::CarriedHand carried;
    struct Row { float X; };
    const auto rows = [] { return std::array<Row, 5>{Row{0}, Row{1}, Row{2}, Row{3}, Row{4}}; };
    auto hands = rows();
    carried.order(100, false, hands);
    check("nothing carried, nothing changed", !carried.left(100, false) && carried.left(100, true) && hands[2].X == 2);
    carried.take(0, 400);
    carried.order(100, false, hands);
    check("carried by the left hand, it strikes with the left one",
        carried.left(100, false) && hands[1].X == 2 && hands[2].X == 1 && hands[3].X == 4 && hands[4].X == 3);
    hands = rows();
    carried.order(100, true, hands);
    check("a left-handed player is already in that order", carried.left(100, true) && hands[2].X == 2);
    carried.take(1, 400);
    carried.order(100, true, hands);
    check("left-handed, carried by the right hand", !carried.left(100, true) && hands[2].X == 1);
    check("no throw from the hand that no longer holds it", !carried.throws(100, true) && carried.throws(100, false));
    check("the claim ends by itself", carried.left(401, true) && carried.throws(401, true));
    std::array<Row, 2> few{Row{0}, Row{1}};
    carried.take(0, 400);
    carried.order(100, false, few);
    check("an empty reading stays as it is", few[1].X == 1);
    carried.take(-1, 400);
    check("given back", !carried.left(100, false));
    carried.take(1, 900);
    check("claim live until its exact expiry", !carried.left(899,true) && carried.left(900,true));
    carried.take(0, 0);
    check("zero duration cancels the last claim", !carried.left(0,false) && carried.left(0,true));
    carried.take(0, 1010);
    carried.take(1, 1050);
    check("hand switch supersedes the old expiry", !carried.left(1030,true));
    carried.take(3, 1100);
    check("invalid side falls back to original", carried.left(1030,true) && !carried.left(1030,false));
    std::puts("throw grip passed");
}
