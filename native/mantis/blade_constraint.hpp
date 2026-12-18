#pragma once

#include "traversal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <optional>

namespace pco::traversal {

// Contrainte physique temporaire sur le poignet rendu (avant l'IK du bras, dans VRIK_ApplyHandStop).
// Permet à une lame Mantis de rester visuellement plantée dans la chair (FleshPin : position + orientation
// verrouillées dans l'axe d'entrée), de marquer un temps d'arrêt/morsure au contact (ImpactDrag), ou de
// s'arrêter contre un mur statique hors grimpe (WallStop).
// Le contrôleur réel reste libre côté Lua pour lire le retrait ou l'arrachement.
class BladeConstraint {
public:
    enum Mode : int32_t { Off = 0, FleshPin = 1, ImpactDrag = 2, WallStop = 3, FreeDrag = 4, Penetration = 5 };
    using Quat = std::array<float, 4>;

    struct Pose {
        Vector position{};
        std::optional<Quat> rotation;
    };

    // Motif de fin du rail, publié au Lua à la place de l'état actif (1).
    enum PenetrationEnd : int32_t { EndExtracted = 0, EndLateral = -1, EndOverrun = -2, EndExpired = -3, EndRip = -4 };

    struct PenetrationTelemetry {
        float depth{};
        float slipSpeed{};
        float tension{};
        bool active{};
        PenetrationEnd end{EndExtracted};
        float twist{}; // rad : rotation du poignet autour de la lame depuis l'entrée
        // m : où la plaie devrait être, depuis son entrée, pour que la lame passe par la vraie main à cette
        // profondeur. Indépendant du corps déjà déplacé : le faire suivre ne crée pas de boucle.
        Vector pull{};
    };

    static constexpr float MaxPullOff = .85f;       // m : relâchement de sécurité si la main réelle s'éloigne trop
    static constexpr float MaxWallDepth = .45f;     // m : au-delà, le joueur traverse volontairement ou s'est déplacé
    static constexpr float MaxFleshFlexRad = 3.5f * 3.14159265f / 180.f; // jeu souple max (3,5°) dans la chair
    static constexpr float MaxPenFlexRad = 3.0f * 3.14159265f / 180.f;   // flexion élastique max en pénétration katana
    static constexpr float MaxPenLateralBreak = .34f; // m : arrachement latéral, lame à peine entrée
    static constexpr float MaxPenLateralDeep = .52f;  // m : arrachement latéral, lame plantée jusqu'à la garde
    static constexpr float MaxPenDepth = .90f;        // m : plus long que toute lame de katana
    static constexpr float RipLateral = .14f;         // m : écart latéral mini d'un arrachage volontaire
    static constexpr float RipSpeed = 2.4f;           // m/s : vitesse latérale mini, tenue sur plusieurs images
    static constexpr float RipOutrun = 1.0f;          // m/s : la main distance un corps qui se penche avec elle
    static constexpr float RipMaxSpeed = 7.5f;       // m/s : au-delà, saut de suivi ou rotation instantanée du joueur
    static constexpr float MaxPenBoneShift = 6.f;     // m : corps porté ou traîné avec la lame
    static constexpr uint64_t ReleaseBlendMs = 45;  // ms : retour fluide vers le poignet réel au relâchement

    void clear(uint64_t atMs, bool easeDrag = false) {
        releaseDrag = 0.f;
        if (easeDrag && mode == FreeDrag && atMs < expiresAt && atMs >= sampledAt && atMs - sampledAt < 60) {
            releaseDrag = drag;
            releaseAt = atMs;
        }
        if ((mode == FleshPin || mode == Penetration) && lastOutput) {
            releaseFrom = *lastOutput;
            releaseFromRot = lastRotOutput;
            releaseAt = atMs;
        } else {
            releaseFrom.reset();
            releaseFromRot.reset();
        }
        if (mode == Penetration) penEnd = EndExpired;
        mode = Off;
        anchor.reset();
        anchorRot.reset();
        expiresAt = 0;
        penRelative = false;
        penBoneShift = {};
        penSlipSpeed = 0.f;
        penTension = 0.f;
    }

    // Rail 1-DOF stick-slip (style Immersive Weapon Penetration VR) :
    // - anchorOrShift : en mode relatif (`relativeShift == true`), translation relative de la plaie sur l'os depuis
    //                   l'entrée (l'ancre poignet d'origine est capturée nativement dans VRIK_ApplyHandStop -> 0 mm de saut) ;
    //                   en mode absolu (`relativeShift == false`), position monde du poignet à depth == 0.
    // - worldAxis     : axe unitaire d'enfoncement.
    // - initialDepth  : profondeur initiale (m) à la première image ; ignorée sur les rafraîchissements du même rail.
    // - hardness      : [0,35..1,0] module les seuils statiques (poussée / retrait) et le frottement visqueux.
    // - maxDepth      : profondeur où la garde touche la plaie (m) ; la lame peut s'enfoncer jusque-là.
    bool configurePenetration(Vector anchorOrShift, Vector worldAxis, float initialDepth,
                              float hardness, float maxDepth, float durationSeconds, uint64_t nowMs,
                              bool relativeShift = false) {
        if (!finite(anchorOrShift) || !std::isfinite(initialDepth) || !std::isfinite(hardness)
            || !std::isfinite(maxDepth) || !std::isfinite(durationSeconds)) {
            return false;
        }
        const auto unitAxis = normalize(worldAxis);
        if (!unitAxis) return false;
        const float clampedDur = std::clamp(durationSeconds, .06f, 1.5f);
        const auto durationMs = static_cast<uint64_t>(clampedDur * 1000.f);
        const bool sameActive = (mode == Penetration) && nowMs < expiresAt && (penRelative == relativeShift);
        const float h = std::clamp(hardness, .35f, 1.6f); // > 1 : plaque ou châssis métallique
        const float maxD = std::clamp(maxDepth, .03f, MaxPenDepth); // un sol sous un bras arrête la lame très tôt

        if (sameActive && anchorRot) {
            // Si l'os cible a légèrement pivoté depuis la dernière image, entraîne l'orientation verrouillée avec lui.
            const auto dq = shortestArcQuat(axis, *unitAxis);
            if (dq) anchorRot = normQuat(mulQuat(*dq, *anchorRot)).value_or(*anchorRot);
        }

        releaseDrag = 0.f;
        mode = Penetration;
        penRelative = relativeShift;
        if (relativeShift) {
            penBoneShift = sameActive ? limit(anchorOrShift, MaxPenBoneShift) : Vector{};
        } else {
            anchor = anchorOrShift;
            penBoneShift = {};
        }
        axis = *unitAxis;
        penMaxDepth = maxD;
        // Frottement statique ferme : les petits mouvements ne déplacent pas la lame ; le retrait résiste nettement plus.
        penStickPush = .018f + .020f * h;   // 2,5..3,8 cm
        penStickPull = .026f + .030f * h;   // 3,7..5,6 cm
        penKineticDrag = .016f + .020f * h; // 2,3..3,6 cm de traînée dynamique dans la chair
        if (!sameActive) {
            if (relativeShift) anchor.reset();
            anchorRot.reset();
            startedAt = nowMs;
            sampledAt = nowMs;
            // Une lame déjà passée dans le décor est ramenée à la butée en douceur, sans saut à l'entrée.
            penDepth = std::clamp(initialDepth, .02f, MaxPenDepth);
            penTwist = 0.f;
            penPull = {};
            penLateral.reset();
            ripWindows = 0;
            penEnd = EndExtracted;
            penSlipSpeed = 0.f;
            penTension = 0.f;
        }
        duration = durationMs;
        expiresAt = nowMs + durationMs;
        releaseFrom.reset();
        releaseFromRot.reset();
        return true;
    }

    PenetrationTelemetry penetrationTelemetry(uint64_t nowMs) const {
        if (mode != Penetration || nowMs >= expiresAt) {
            return {penDepth, 0.f, 0.f, false, mode == Penetration ? EndExpired : penEnd, penTwist, {}};
        }
        return {penDepth, penSlipSpeed, penTension, true, EndExtracted, penTwist, penPull};
    }

    bool configure(int32_t newMode, std::optional<Vector> explicitPoint, Vector worldAxis,
                   float durationSeconds, uint64_t nowMs) {
        if (newMode <= Off || newMode > FreeDrag) {
            clear(nowMs, newMode == Off);
            return true;
        }
        if (explicitPoint && !finite(*explicitPoint)) return false;
        const auto unitAxis = normalize(worldAxis);
        if (!unitAxis) return false;
        const float clamped = std::clamp(durationSeconds, .04f, 1.0f);
        const auto durationMs = static_cast<uint64_t>(clamped * 1000.f);
        const bool sameActive = (mode == static_cast<Mode>(newMode)) && nowMs < expiresAt;

        releaseDrag = 0.f;
        mode = static_cast<Mode>(newMode);
        axis = *unitAxis;
        if (mode == FreeDrag) {
            if (!sameActive) {
                // Un seul échantillon de la manette avant le contact. Aucune
                // position du PNJ ne commande le poignet pendant le combo libre.
                anchor = explicitPoint;
                anchorRot.reset();
                drag = 0.f;
                sampledAt = startedAt = lastMotion = nowMs;
                peakDrag = 0.f;
                dragSamples = 0;
                yieldedAt.reset();
                withdrawalAt.reset();
            }
        } else if (mode == WallStop) {
            if (!explicitPoint) return false;
            anchor = *explicitPoint;
            anchorRot.reset();
            startedAt = nowMs;
        } else if (!sameActive) {
            // Pour FleshPin et ImpactDrag, un nouveau départ capture la pose courante si aucun point explicite n'est
            // donné (zéro saut visuel à l'impact). Un rafraîchissement d'un FleshPin existant conserve l'ancre
            // et son orientation verrouillée (ou déplace l'ancre si le PNJ a légèrement bougé).
            anchor = explicitPoint;
            anchorRot.reset();
            startedAt = nowMs;
            duration = durationMs;
        } else if (explicitPoint) {
            anchor = *explicitPoint;
        }
        if (mode != ImpactDrag || !sameActive) duration = durationMs;
        expiresAt = nowMs + durationMs;
        releaseFrom.reset();
        releaseFromRot.reset();
        return true;
    }

    // Près de l'extension complète, reculer le poignet plie fortement le
    // coude et dévie la pointe. Réduire le décalage avant la résolution IK.
    static float dragLimit(float reachRatio) {
        const auto extension = std::clamp((reachRatio - .90f) / .09f, 0.f, 1.f);
        return .082f - .047f * extension;
    }

    std::optional<Pose> applyPose(Vector rawWristWorld, std::optional<Quat> rawRotWorld, uint64_t nowMs,
                                  float reachRatio = 0.f) {
        if (!finite(rawWristWorld)) return {};
        std::optional<Quat> unitRawRot;
        if (rawRotWorld) unitRawRot = normQuat(*rawRotWorld);

        if (mode != Off && nowMs >= expiresAt) clear(expiresAt);

        if (mode == Off) {
            if (releaseDrag != 0.f) {
                const auto age = nowMs >= releaseAt ? nowMs - releaseAt : ReleaseBlendMs;
                if (age < ReleaseBlendMs) {
                    const float remaining = 1.f - static_cast<float>(age) / ReleaseBlendMs;
                    return Pose{rawWristWorld - axis * (releaseDrag * remaining), std::nullopt};
                }
                releaseDrag = 0.f;
            }
            if (!releaseFrom) {
                lastOutput.reset();
                lastRotOutput.reset();
                return {};
            }
            const uint64_t elapsed = nowMs >= releaseAt ? nowMs - releaseAt : ReleaseBlendMs;
            if (elapsed >= ReleaseBlendMs) {
                releaseFrom.reset();
                releaseFromRot.reset();
                lastOutput.reset();
                lastRotOutput.reset();
                return {};
            }
            const float alpha = static_cast<float>(elapsed) / static_cast<float>(ReleaseBlendMs);
            const Vector blended = *releaseFrom + (rawWristWorld - *releaseFrom) * alpha;
            if (length(blended - rawWristWorld) > MaxPullOff) {
                releaseFrom.reset();
                releaseFromRot.reset();
                lastOutput.reset();
                lastRotOutput.reset();
                return {};
            }
            std::optional<Quat> blendedRot;
            if (releaseFromRot && unitRawRot) {
                blendedRot = slerpQuat(*releaseFromRot, *unitRawRot, alpha);
            }
            lastOutput = blended;
            lastRotOutput = blendedRot;
            return Pose{blended, blendedRot};
        }

        if (!anchor) {
            anchor = (mode == Penetration && penRelative)
                ? (rawWristWorld - axis * penDepth)
                : rawWristWorld;
        }
        const Vector effectiveAnchor = (mode == Penetration && penRelative)
            ? (*anchor + penBoneShift)
            : *anchor;
        const Vector delta = rawWristWorld - effectiveAnchor;
        const float separation = length(delta);
        // En pénétration, la main est normalement à une longueur de lame de la plaie : l'écart se juge plus bas,
        // sur le côté et au-delà de la garde seulement.
        if (mode != Penetration && separation > MaxPullOff) {
            clear(nowMs);
            return {};
        }

        Vector constrained = rawWristWorld;
        std::optional<Quat> constrainedRot;
        if (mode == FreeDrag) {
            // Frottement limité au déplacement axial de cette image. La main reste
            // libre en rotation et sur les deux autres axes, même si le PNJ bouge.
            const float dt = static_cast<float>(nowMs >= sampledAt ? nowMs - sampledAt : 0);
            const float step = dot(delta, axis);
            if (dt > 90.f || separation > .32f) {
                clear(nowMs);
                return {};
            }
            // Frottement à accumulation spatiale. Les petits pas d'un geste lent
            // s'additionnent au lieu de s'annuler d'une image à l'autre.
            if (std::abs(step) >= .0006f) lastMotion = nowMs;
            if (nowMs >= lastMotion && nowMs - lastMotion > 125)
                drag *= std::exp(-dt / 82.f);
            // Le retour a son propre seuil après une entrée profonde. Pendant
            // la prise la main virtuelle reste presque sur place, puis le
            // frein cède progressivement en suivant le retrait réel.
            if (step > .002f) withdrawalAt.reset();
            const auto pulling = yieldedAt && step < -.0006f;
            const auto pullGain = pulling && !withdrawalAt ? .97f : .82f;
            if (drag * step < 0.f) {
                // Inversion : résorber d'abord le retard sans pousser la main en avant.
                const float remaining = drag + step;
                drag = remaining * (remaining * drag < 0.f ? pullGain : 1.f);
            } else {
                const float gain = step < 0.f ? pullGain : (std::abs(drag)<.04f ? .9f : .65f);
                drag += step * gain;
            }
            const auto peakLimit = dragLimit(reachRatio);
            drag = std::clamp(drag, -.062f, peakLimit);
            // Le déplacement accumulé déclenche un passage unique. Le frein
            // cède dans l'axe de la lame, sans ajouter de vitesse sur le côté.
            if (!yieldedAt && drag >= std::min(.042f, peakLimit * .9f)) yieldedAt = nowMs;
            if (yieldedAt && nowMs >= *yieldedAt && drag > 0.f && step >= -.0006f) {
                const auto elapsed = static_cast<float>(nowMs - *yieldedAt);
                // Conserver la morsure pendant l'impulsion d'entrée. La chute
                // de résistance coïncide avec le second motif (~105 ms).
                const float f = std::clamp((elapsed - 60.f) / 70.f, 0.f, 1.f);
                const float limit = peakLimit - (peakLimit - .022f) * (f * f * (3.f - 2.f * f));
                drag = std::min(drag, limit);
            }
            if (pulling && !withdrawalAt && drag <= -.032f) withdrawalAt = nowMs;
            if (withdrawalAt && nowMs >= *withdrawalAt && drag < 0.f && step <= .0006f) {
                const auto f = std::clamp((static_cast<float>(nowMs - *withdrawalAt) - 25.f) / 70.f, 0.f, 1.f);
                drag = std::max(drag, -.062f + .043f * f * f * (3.f - 2.f * f));
            }
            peakDrag = std::max(peakDrag, std::abs(drag));
            ++dragSamples;
            constrained = rawWristWorld - axis * drag;
            anchor = rawWristWorld;
            sampledAt = nowMs;
        } else if (mode == Penetration) {
            // Pénétration 1-DOF stick-slip (style Immersive Weapon Penetration VR) :
            // - Rail local d'os : zéro déplacement latéral (> 5 mm), orientation verrouillée (<= 4,5°).
            // - Zone STICK : les petits tremblements n'arrachent pas la lame (seuil statique entrée / retrait).
            // - Zone SLIP : glissement visqueux dans la chair jusqu'à la garde (penMaxDepth), puis "pop" net à la sortie.
            const float dtSec = std::clamp(
                static_cast<float>(nowMs >= sampledAt ? nowMs - sampledAt : 0) * .001f, .001f, .06f);
            sampledAt = nowMs;
            const float rawAlong = dot(delta, axis);
            const Vector perp = delta - axis * rawAlong;
            const float perpLen = length(perp);
            // Arrachage volontaire : la main part vivement sur le côté, lame bien plantée. L'horloge avance par pas
            // de 15 ms : mesurer sur des fenêtres de 30 ms ; une rotation instantanée du joueur n'en remplit qu'une.
            // Vitesse de la main seule : un corps qui la suit ne doit pas masquer un arrachage.
            const Vector hand = rawWristWorld - *anchor;
            const Vector handPerp = hand - axis * dot(hand, axis);
            if (!penLateral) {
                penLateral = perp;
                penHand = handPerp;
                penAlong = rawAlong;
                penLateralAt = nowMs;
            } else if (nowMs - penLateralAt >= 30) {
                const float span = static_cast<float>(nowMs - penLateralAt) * .001f;
                const float side = length(perp - *penLateral) / span;
                const float handSide = length(handPerp - penHand) / span;
                const float along = std::abs(rawAlong - penAlong) / span;
                const bool fast = side > RipSpeed || (handSide > RipSpeed && side > RipOutrun);
                const bool ripping = penDepth >= .08f && perpLen > length(*penLateral)
                    && fast && std::max(side, handSide) < RipMaxSpeed && std::max(side, handSide) > along * 1.3f;
                ripWindows = ripping ? ripWindows + 1 : 0;
                penLateral = perp;
                penHand = handPerp;
                penAlong = rawAlong;
                penLateralAt = nowMs;
            }
            if (ripWindows >= 2 && perpLen > RipLateral) {
                clear(nowMs);
                penEnd = EndRip;
                return {};
            }
            if (perpLen > std::min(MaxPenLateralDeep, MaxPenLateralBreak + .30f * std::max(0.f, penDepth))) {
                const bool ripped = ripWindows > 0;
                clear(nowMs);
                penEnd = ripped ? EndRip : EndLateral;
                return {};
            }
            const float depthFactor = 1.f + .45f * std::clamp(penDepth / .30f, 0.f, 1.f);
            const float pushThresh = penStickPush * depthFactor;
            const float pullThresh = penStickPull * depthFactor;
            const float dragOffset = penKineticDrag * depthFactor;
            const float tension = rawAlong - penDepth;
            penTension = tension;

            float nextDepth = penDepth;
            float elasticAlong = 0.f;
            if (tension > pushThresh) {
                const float goal = std::clamp(rawAlong - dragOffset, -.025f, penMaxDepth);
                if (goal > penDepth) {
                    const float alpha = 1.f - std::exp(-dtSec / .048f);
                    nextDepth = penDepth + (goal - penDepth) * alpha;
                }
            } else if (tension < -pullThresh) {
                const float goal = std::clamp(rawAlong + dragOffset, -.025f, penMaxDepth);
                if (goal < penDepth) {
                    const float alpha = 1.f - std::exp(-dtSec / .040f);
                    nextDepth = penDepth + (goal - penDepth) * alpha;
                }
            } else {
                // Zone STICK : micro-souplesse élastique de la chair (<= 2,5 mm) sans déplacer la lame.
                elasticAlong = std::clamp(tension * .06f, -.0025f, .0025f);
            }

            // La butée peut reculer (sol ou mur derrière le corps) : la pointe revient à sa surface.
            if (nextDepth > penMaxDepth) {
                nextDepth = penMaxDepth + (nextDepth - penMaxDepth) * std::exp(-dtSec / .045f);
            }

            const float rawSlip = (nextDepth - penDepth) / dtSec;
            penSlipSpeed = penSlipSpeed * .55f + rawSlip * .45f;
            penDepth = nextDepth;

            // Extraction franche dès que la pointe repasse derrière le plan d'entrée.
            if (penDepth <= -.008f || (penDepth < .024f && rawAlong < -.065f)) {
                penDepth = 0.f;
                clear(nowMs);
                penEnd = EndExtracted;
                return {};
            }

            penPull = rawWristWorld - *anchor - axis * penDepth;
            const Vector slidePerp = limit(perp * .015f, .003f);
            constrained = effectiveAnchor + axis * (penDepth + elasticAlong) + slidePerp;
            if (unitRawRot) {
                if (!anchorRot) anchorRot = *unitRawRot;
                penTwist = twistAbout(*anchorRot, *unitRawRot, axis);
                constrainedRot = clampToward(*anchorRot, *unitRawRot, .06f, MaxPenFlexRad);
                // Au-delà de 25°, la lame commence à tourner visiblement dans la plaie (18° au plus).
                const float roll = std::min(.31f, std::max(0.f, std::abs(penTwist) - .436f) * .35f);
                if (roll > 0.f) {
                    const float s = std::sin(std::copysign(roll, penTwist) * .5f);
                    constrainedRot = normQuat(mulQuat(
                        Quat{axis.x * s, axis.y * s, axis.z * s, std::cos(roll * .5f)}, *constrainedRot));
                }
            }
        } else if (mode == FleshPin) {
            // Lame plantée dans la chair (vrai Blade & Sorcery) :
            // - Position latérale verrouillée strictement dans le canal (<= 4 mm) + orientation verrouillée (<= 3,5°).
            // - Résistance de chair axiale réaliste : laisse pénétrer profondément jusqu'à la garde (0 -> 36 cm à gain 0,62)
            //   et résiste franchement au retrait le long du même canal (-18 cm à gain 0,48).
            const float along = dot(delta, axis);
            const Vector perp = delta - axis * along;
            const float slideAlong = along >= 0.f
                ? std::min(.36f, along * .62f)
                : std::max(-.18f, along * .48f);
            const Vector slidePerp = limit(perp * .02f, .004f);
            constrained = *anchor + axis * slideAlong + slidePerp;
            if (unitRawRot) {
                if (!anchorRot) anchorRot = *unitRawRot;
                constrainedRot = clampToward(*anchorRot, *unitRawRot, .06f, MaxFleshFlexRad);
            }
        } else if (mode == ImpactDrag) {
            // Morsure physique brève au contact (hit-stop local sur la lame) : freine puis libère progressivement.
            const uint64_t elapsed = nowMs >= startedAt ? nowMs - startedAt : duration;
            const float progress = duration > 0 ? std::clamp(static_cast<float>(elapsed) / static_cast<float>(duration), 0.f, 1.f) : 1.f;
            const float compliance = .18f + .82f * (progress * progress);
            constrained = *anchor + delta * compliance;
        } else if (mode == WallStop) {
            // Plan mural : axis est la normale sortante vers le joueur. Empêche uniquement l'enfoncement (pen < 0) ;
            // le glissement parallèle au mur et le recul restent totalement libres.
            const float pen = dot(delta, axis);
            if (pen >= 0.f) {
                lastOutput = rawWristWorld;
                lastRotOutput.reset();
                return {};
            }
            if (-pen > MaxWallDepth) {
                clear(nowMs);
                return {};
            }
            constrained = rawWristWorld - axis * pen;
        }

        if (!finite(constrained) || length(constrained - rawWristWorld) > MaxPullOff) {
            const bool overrun = mode == Penetration;
            clear(nowMs);
            if (overrun) penEnd = EndOverrun;
            return {};
        }
        lastOutput = constrained;
        lastRotOutput = constrainedRot;
        return Pose{constrained, constrainedRot};
    }

    std::optional<Vector> apply(Vector rawWristWorld, uint64_t nowMs) {
        const auto pose = applyPose(rawWristWorld, std::nullopt, nowMs);
        return pose ? std::optional<Vector>(pose->position) : std::nullopt;
    }

    Mode currentMode() const { return mode; }
    float appliedDragPeak() const { return dragSamples ? peakDrag : -1.f; }

private:
    static std::optional<Vector> normalize(Vector v) {
        if (!finite(v)) return {};
        const float n = length(v);
        if (n < 1e-4f) return {};
        return v * (1.f / n);
    }

    static std::optional<Quat> normQuat(Quat q) {
        float n2 = 0.f;
        for (float c : q) {
            if (!std::isfinite(c)) return {};
            n2 += c * c;
        }
        if (n2 < 1e-8f) return {};
        const float inv = 1.f / std::sqrt(n2);
        return Quat{q[0] * inv, q[1] * inv, q[2] * inv, q[3] * inv};
    }

    static Quat conjQuat(const Quat& q) { return {-q[0], -q[1], -q[2], q[3]}; }

    static Quat mulQuat(const Quat& a, const Quat& b) {
        return {
            a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
            a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
            a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
            a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
        };
    }

    static Quat slerpQuat(const Quat& a, Quat b, float t) {
        t = std::clamp(t, 0.f, 1.f);
        float d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
        if (d < 0.f) {
            b = {-b[0], -b[1], -b[2], -b[3]};
            d = -d;
        }
        if (d > .9995f) {
            const auto out = normQuat({a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t,
                                       a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t});
            return out.value_or(a);
        }
        const float theta = std::acos(std::clamp(d, -1.f, 1.f));
        const float s = std::sin(theta);
        const float w0 = std::sin((1.f - t) * theta) / s;
        const float w1 = std::sin(t * theta) / s;
        const auto out = normQuat({a[0] * w0 + b[0] * w1, a[1] * w0 + b[1] * w1,
                                   a[2] * w0 + b[2] * w1, a[3] * w0 + b[3] * w1});
        return out.value_or(a);
    }

    static std::optional<Quat> shortestArcQuat(const Vector& from, const Vector& to) {
        const float d = std::clamp(dot(from, to), -1.f, 1.f);
        if (d > .99995f) return std::nullopt;
        if (d < -.9999f) return std::nullopt;
        const Vector c{
            from.y * to.z - from.z * to.y,
            from.z * to.x - from.x * to.z,
            from.x * to.y - from.y * to.x,
        };
        return normQuat({c.x, c.y, c.z, 1.f + d});
    }

    // Part de la rotation base -> target faite autour de `about`, dans ]-pi ; pi].
    static float twistAbout(const Quat& base, const Quat& target, const Vector& about) {
        Quat dq = mulQuat(target, conjQuat(base));
        if (dq[3] < 0.f) dq = {-dq[0], -dq[1], -dq[2], -dq[3]};
        return 2.f * std::atan2(dq[0] * about.x + dq[1] * about.y + dq[2] * about.z, dq[3]);
    }

    static Quat clampToward(const Quat& base, const Quat& target, float gain, float maxRad) {
        Quat dq = mulQuat(target, conjQuat(base));
        if (dq[3] < 0.f) dq = {-dq[0], -dq[1], -dq[2], -dq[3]};
        const float v = std::sqrt(dq[0] * dq[0] + dq[1] * dq[1] + dq[2] * dq[2]);
        if (v < 1e-6f) return base;
        const float angle = 2.f * std::atan2(v, dq[3]);
        const float clamped = std::min(angle * gain, maxRad);
        const float s = std::sin(clamped * .5f) / v;
        const Quat step{dq[0] * s, dq[1] * s, dq[2] * s, std::cos(clamped * .5f)};
        return normQuat(mulQuat(step, base)).value_or(base);
    }

    Mode mode = Off;
    float drag{}, peakDrag{}, releaseDrag{};
    uint32_t dragSamples{};
    float penDepth{}, penMaxDepth{.52f}, penStickPush{.025f}, penStickPull{.036f}, penKineticDrag{.020f};
    float penSlipSpeed{}, penTension{}, penTwist{}, penAlong{};
    std::optional<Vector> penLateral;
    uint64_t penLateralAt{};
    int ripWindows{};
    bool penRelative = false;
    PenetrationEnd penEnd = EndExtracted;
    Vector penBoneShift{}, penPull{}, penHand{};
    std::optional<uint64_t> yieldedAt, withdrawalAt;
    uint64_t lastMotion{};
    uint64_t sampledAt{};
    std::optional<Vector> anchor;
    std::optional<Quat> anchorRot;
    Vector axis{};
    uint64_t startedAt{};
    uint64_t duration{};
    uint64_t expiresAt{};
    std::optional<Vector> lastOutput;
    std::optional<Quat> lastRotOutput;
    std::optional<Vector> releaseFrom;
    std::optional<Quat> releaseFromRot;
    uint64_t releaseAt{};
};

}
