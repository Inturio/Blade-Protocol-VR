#pragma once

#include "traversal.hpp"

namespace pco::traversal {

class FinisherApproach {
public:
    enum Phase { Idle, Moving, Arrived, Blocked };

    bool begin(Vector from, Vector to) {
        if (phase == Moving || !finite(from) || !finite(to)) return false;
        const auto offset = to-from;
        const float range = std::hypot(offset.x, offset.y);
        if (!(range >= .43f && range <= 9.1f && std::abs(offset.z) <= range*.7f)) return false;
        groundDash = false;
        start = last = from;
        goal = to;
        elapsed = blocked = 0;
        // Élan horizontal lié au geste, sans arc de saut. Assez court pour rester un élan,
        // assez long (0,18 à 0,45 s) pour qu'on le voie et qu'il ne ressemble pas à une téléportation.
        duration = std::clamp(range/9.f, .18f, .45f);
        maxSpeed = 14.f;
        minDownVel = -1.0f;
        maxUpVel = 1.0f;
        arriveTol = .035f;
        airDive = false;
        zArriveTol = .20f;
        retargetMaxXY = 2.2f;
        retargetMaxZ = 1.0f;
        stallTol = .24f;
        stallLimit = .20f;
        overrunLimit = .37f;
        ignoreZArrive = false;
        phase = Moving;
        return true;
    }

    // Mode 9, distinct des approches de combo. La poussée vient des jambes,
    // avec un freinage plus long que la prise de vitesse.
    bool beginGroundDash(Vector from, Vector to) {
        if (!begin(from,to)) return false;
        duration = std::clamp(.14f+length(to-from)*.062f, .22f, .41f);
        groundDash = true;
        maxSpeed = 15.f;
        return true;
    }

    float dashProgress() const { return groundDash ? std::min(1.f,elapsed/duration) : 0.f; }

    // Met à jour la cible en vol pendant un élan, micro-dash ou plongeon aérien (tracking façon Arkham Shadow) :
    // si l'ennemi avance ou recule pendant le déplacement, V atterrit exactement à la distance voulue.
    bool retarget(Vector to) {
        if (phase != Moving || !finite(to)) return false;
        const auto shift = to-goal;
        if (std::hypot(shift.x, shift.y) > retargetMaxXY || std::abs(shift.z) > retargetMaxZ) return false;
        goal = to;
        return true;
    }

    // Plongeon ciblé aérien 3D en VR (mode 8) : depuis une hauteur (toit, balcon, mur), porte V en ligne fluide
    // droit sur/devant un ennemi en contrebas sans exiger d'atterrir pile sur sa tête.
    bool beginAirDive(Vector from, Vector to) {
        if (phase == Moving || !finite(from) || !finite(to)) return false;
        const auto offset = to-from;
        const float rangeXY = std::hypot(offset.x, offset.y);
        const float dist3d = length(offset);
        if (!(dist3d >= .90f && rangeXY <= 13.0f && offset.z <= 1.50f && offset.z >= -20.0f)) return false;
        start = last = from;
        goal = to;
        elapsed = blocked = 0;
        groundDash = false;
        duration = std::clamp(dist3d/16.5f, .16f, .72f);
        maxSpeed = 24.0f;
        minDownVel = -24.0f;
        maxUpVel = 3.5f;
        arriveTol = .22f;
        airDive = true;
        zArriveTol = .45f;
        retargetMaxXY = 3.2f;
        retargetMaxZ = 2.0f;
        stallTol = .28f;
        stallLimit = .20f;
        overrunLimit = .45f;
        ignoreZArrive = false;
        phase = Moving;
        return true;
    }

    // Micro-dash de recalage par coup (façon Arkham Shadow) : accepte dès 8 cm (supprime la zone morte 0,85..1,30 m)
    // et distingue l'avance vive (`retreat == false`) du micro-recul doux confortable en VR (`retreat == true`).
    bool beginDash(Vector from, Vector to, bool retreat) {
        if (phase == Moving || !finite(from) || !finite(to)) return false;
        const auto offset = to-from;
        const float range = std::hypot(offset.x, offset.y);
        if (!(range >= .08f && range <= 2.20f && std::abs(offset.z) <= std::max(.35f, range*.7f))) return false;
        start = last = from;
        goal = to;
        elapsed = blocked = 0;
        groundDash = false;
        if (retreat) {
            duration = std::clamp(range/2.6f, .14f, .24f);
            maxSpeed = 3.6f;
            maxUpVel = .10f;
        } else {
            duration = std::clamp(range/4.8f, .10f, .20f);
            maxSpeed = 9.0f;
            maxUpVel = .15f;
        }
        minDownVel = -1.0f;
        arriveTol = .035f;
        airDive = false;
        zArriveTol = .20f;
        retargetMaxXY = 2.2f;
        retargetMaxZ = 1.0f;
        stallTol = .08f;
        stallLimit = .14f;
        overrunLimit = .18f;
        ignoreZArrive = true;
        phase = Moving;
        return true;
    }

    std::optional<Vector> tick(Vector position, float dt) {
        if (phase != Moving) return {};
        if (!finite(position) || !(dt >= .001f && dt <= .1f)) {
            phase = Blocked;
            return {};
        }
        const auto offset = goal-position;
        const auto remaining = std::hypot(offset.x, offset.y);
        const bool zOk = ignoreZArrive || std::abs(offset.z) <= zArriveTol;
        if (remaining <= arriveTol && zOk && elapsed >= duration) {
            phase = Arrived;
            if (airDive) return {};
            return Vector{};
        }
        blocked = length(position-last) < .006f && remaining > stallTol ? blocked+dt : 0.f;
        if (elapsed > duration+overrunLimit || blocked > stallLimit) {
            phase = Blocked;
            return {};
        }
        last = position;
        elapsed += dt;
        const float progress = std::min(1.f, elapsed/duration);
        const float blend = groundDash ? progress*progress*(6.f+progress*(-8.f+3.f*progress))
            : progress*progress*progress*(10.f+progress*(-15.f+6.f*progress));
        const auto next = start+(goal-start)*blend;
        auto velocity = limit((next-position)*(1.f/dt), maxSpeed);
        if (!airDive) {
            const float planarSpeed = std::hypot(velocity.x, velocity.y);
            const float cap = std::min(remaining/dt, std::sqrt(2.f*(groundDash ? 65.f : 30.f)*remaining));
            if (planarSpeed > cap) {
                velocity.x *= cap/planarSpeed;
                velocity.y *= cap/planarSpeed;
            }
        }
        velocity.z = std::clamp(velocity.z, minDownVel, maxUpVel);
        return velocity;
    }

    Phase phase = Idle;

private:
    Vector start, last, goal;
    float elapsed{}, blocked{}, duration{};
    float maxSpeed = 20.f;
    float minDownVel = -1.0f;
    float maxUpVel = 1.0f;
    float arriveTol = .15f;
    float zArriveTol = .20f;
    float retargetMaxXY = 2.2f;
    float retargetMaxZ = 1.0f;
    float stallTol = .27f;
    float stallLimit = .20f;
    float overrunLimit = .37f;
    bool ignoreZArrive = false;
    bool airDive = false, groundDash = false;
};

class FinisherAirAssist {
public:
    bool begin(Vector position, Vector displacement) {
        if (!finite(position) || !finite(displacement)) return false;
        const float range = std::hypot(displacement.x, displacement.y);
        if (range < .45f || range > 3.f || std::abs(displacement.z) > .30f) return false;
        start = position;
        goal = position+displacement;
        direction = {displacement.x/range, displacement.y/range, 0.f};
        peak = elapsed = stalled = 0.f;
        last = position;
        issued = false;
        armed = true;
        return true;
    }

    std::optional<Vector> tick(Vector position, float dt) {
        if (!armed) return {};
        elapsed += dt;
        const float progress = dot(position-last,direction);
        last = position;
        const float lift = position.z-start.z;
        peak = std::max(peak, lift);
        if (!finite(position) || elapsed > .85f || (peak > .13f && position.z <= goal.z+.07f && lift < peak-.10f)) {
            armed = false;
            return {};
        }
        if (lift < .075f || elapsed > .68f) return {};
        const float remaining = dot(goal-position, direction);
        if (remaining <= .08f) return Vector{};
        stalled = issued && progress <= .14f*dt ? stalled+dt : 0.f;
        if (stalled > .12f) {
            armed = false;
            return {};
        }
        const float speed = std::clamp(remaining*11.f, 1.f, 6.2f);
        issued = true;
        return direction*std::min(speed, remaining/dt);
    }

private:
    Vector start, goal, direction, last;
    float peak{}, elapsed{}, stalled{};
    bool armed{}, issued{};
};
}
