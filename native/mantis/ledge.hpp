#pragma once

#include "traversal.hpp"

namespace pco::traversal {

enum class MountEvent { None, Started, Finished, Blocked };

class LedgeMount {
public:
    bool begin(Vector from, Vector landing, float lipAboveFloor = 0.f) {
        if (active() || !finite(from) || !finite(landing) || !(lipAboveFloor >= 0 && lipAboveFloor <= .30f)) return false;
        const Vector gap = landing-from;
        const float depth = std::hypot(gap.x, gap.y);
        if (!(gap.z >= .08f && gap.z <= 1.61f && depth >= .31f && depth <= 1.68f)) return false;
        start = last = from;
        goal = landing;
        lip = landing.z+lipAboveFloor;
        stage = Stage::Lift;
        elapsed = stalled = 0;
        notification = MountEvent::Started;
        return true;
    }

    bool active() const { return stage != Stage::Idle; }

    std::optional<Vector> move(Vector current, float dt) {
        if (!active()) return {};
        elapsed += dt;
        stalled = length(current-last) < .0018f ? stalled+dt : 0.0f;
        last = current;
        if (!finite(current) || elapsed > 2.0f || stalled > .25f) {
            stage = Stage::Idle;
            notification = MountEvent::Blocked;
            return {};
        }
        const float clearHeight = lip+.15f;
        const auto gap = goal-current;
        if (stage == Stage::Lift && current.z >= lip+.095f) stage = Stage::Cross;
        if (stage == Stage::Cross && std::hypot(gap.x,gap.y) < .095f) stage = Stage::Settle;
        // The native capsule can stay 7 cm above the support because of its contact offset.
        if (stage == Stage::Settle && gap.z >= -.09f) {
            stage = Stage::Idle;
            notification = MountEvent::Finished;
            return {};
        }
        if (stage == Stage::Lift) {
            const Vector maintain{start.x-current.x, start.y-current.y, 0};
            return limit(maintain*8.f,.42f)+Up*std::clamp((clearHeight-current.z)*11.f,.65f,2.35f);
        }
        const Vector lateral{gap.x,gap.y,0};
        if (stage == Stage::Cross) return limit(lateral*9.f,1.85f)+Up*std::clamp((clearHeight-current.z)*9.f,-.4f,1.1f);
        return limit(lateral*8.f,.70f)+Up*std::clamp((gap.z+.015f)*8.f,-1.05f,-.22f);
    }

    MountEvent takeEvent() {
        const auto event = notification;
        notification = MountEvent::None;
        return event;
    }

private:
    enum class Stage { Idle, Lift, Cross, Settle };
    Stage stage = Stage::Idle;
    Vector start, last, goal;
    float elapsed{}, stalled{}, lip{};
    MountEvent notification = MountEvent::None;
};
}
