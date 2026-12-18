// Emule la lecture de la prise par le port (holster.rs : slot_in_wrist puis learn_holds).
#include "hold_guard.hpp"

#include <cmath>
#include <cstdio>
#include <optional>

namespace {
using Row = pco::HoldGuard::Row;
int failures = 0;
void check(bool ok, const char* what) {
    if (!ok) { std::printf("FAILED: %s\n", what); ++failures; }
}

struct Axes { Row a[3]; };
float angle(const Axes& a, const Axes& b) {
    float trace = 0;
    for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) trace += a.a[i][j]*b.a[i][j];
    return std::acos(std::fmin(1.f, std::fmax(-1.f, (trace-1)/2)))*57.29578f;
}

// Une lecture du port : poignet, emplacement de l'arme, puis ses trois axes.
Axes read(pco::HoldGuard& guard, Row slot) {
    guard.bonePosition();
    guard.boneRotation();
    guard.point(slot);
    Axes axes{{{1,0,0,0}, {0,1,0,0}, {0,0,1,0}}};
    for (auto& axis : axes.a) guard.direction(axis);
    return axes;
}

struct Port {
    std::optional<Axes> before;
    bool learnt{};
    void tick(const Axes& now) {
        if (before && angle(*before, now) < .5f) learnt = true;
        before = now;
    }
};
bool same(const Axes& a) { return angle(a, Axes{{{1,0,0,0}, {0,1,0,0}, {0,0,1,0}}}) < .01f; }
}

int main() {
    const Row hand{.1f, .38f, 1.5f, 1}, lost{888, 740, 930, 1};
    {
        pco::HoldGuard guard;
        Port port;
        for (int i = 0; i < 200; ++i) port.tick(read(guard, lost));
        check(!port.learnt, "a hold is never learnt while the weapon is hundreds of metres away");
        port.tick(read(guard, hand));
        check(!port.learnt, "the first good reading is not matched with a bad one");
        port.tick(read(guard, hand));
        check(port.learnt, "two good readings teach the hold");
    }
    {
        // Deux armes lues a chaque image : leurs lectures alternent.
        pco::HoldGuard guard;
        Port left, right;
        for (int i = 0; i < 400; ++i) { left.tick(read(guard, lost)); right.tick(read(guard, lost)); }
        check(!left.learnt && !right.learnt, "a pair of weapons is guarded too");
    }
    {
        pco::HoldGuard guard;
        Port port;
        const Row broken{NAN, NAN, NAN, 1};
        for (int i = 0; i < 50; ++i) port.tick(read(guard, broken));
        check(!port.learnt, "an unreadable position teaches nothing");
    }
    {
        pco::HoldGuard guard;
        check(same(read(guard, hand)), "a weapon in the hand is read as it is");
        Row axis{1,0,0,0};
        guard.point(lost);
        guard.direction(axis);
        check(axis == Row{1,0,0,0}, "a far point alone changes nothing");
        guard.bonePosition();
        guard.point(lost);
        guard.direction(axis);
        check(axis == Row{1,0,0,0}, "only the port's own order of calls is guarded");
        read(guard, lost);
        guard.direction(axis);
        check(axis == Row{1,0,0,0}, "the fourth direction is not touched");
    }
    if (!failures) std::puts("hold guard passed");
    return failures ? 1 : 0;
}
