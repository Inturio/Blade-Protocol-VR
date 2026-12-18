#include "playback.hpp"
#include "port_layout.hpp"

#include <cstdio>
#include <cstdlib>
#include <numeric>

namespace {
void check(bool result, const char* message) {
    if (result) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}

pco::Bone opened(size_t index) {
    pco::Bone bone{{0,0,0,1},{0,0,0,1},{1,1,1,0}};
    const auto& pose = pco::openPose(index);
    std::ranges::copy(pose.position, bone.position);
    std::ranges::copy(pose.rotation, bone.rotation);
    return bone;
}

void sameKey(const pco::Bone& bone, const pco::Pose& key) {
    float dot = 0.0f;
    for (int axis = 0; axis < 3; ++axis) {
        check(std::abs(bone.position[axis]-key.position[axis]) < .00001f, "authored translation was lost");
    }
    for (int axis = 0; axis < 4; ++axis) dot += bone.rotation[axis]*key.rotation[axis];
    check(std::abs(dot) > .99999f, "authored rotation was lost");
}

void playback() {
    std::array<int32_t, pco::BoneCount> indices;
    std::iota(indices.begin(), indices.end(), 0);
    std::array<int16_t, pco::BoneCount> parents;
    std::ranges::copy(pco::Parent, parents.begin());
    std::array<pco::Bone, pco::BoneCount> rig;
    for (size_t i = 0; i < rig.size(); ++i) rig[i] = opened(i);
    const auto source = rig;
    constexpr size_t equipKey = 12, unequipKey = 8;
    const auto opening = pco::Blade{static_cast<float>(equipKey)/(std::size(pco::Equip)-1), false};
    const auto closing = pco::Blade{1.0f-static_cast<float>(unequipKey)/(std::size(pco::Unequip)-1), true};
    for (size_t i = 0; i < rig.size(); ++i) {
        const bool left = i < rig.size()/2;
        auto sampled = rig[i];
        pco::writePose(sampled, pco::clipPose(i, left ? opening : closing));
        sameKey(sampled, left ? pco::Equip[equipKey][i] : pco::Unequip[unequipKey][i]);
    }
    rig = source;
    rig[20].position[0] += .264f;
    auto extendedRig = rig;
    check(pco::applyPose(rig, indices, parents, {pco::Blade{0.0f, true}, pco::Blade{1.0f, false}}),
          "stowed pose rejected");
    const float openReach = pco::magnitude(extendedRig[pco::EdgeTip].position);
    check(std::abs(pco::magnitude(rig[pco::EdgeTip].position)-openReach*(1.0f-pco::ClosingRailStroke)) < .00001f,
          "stowed rail did not travel along the open axis");
    check(pco::applyPose(extendedRig, indices, parents, {opening, closing}), "extended clip rejected");
    check(pco::magnitude(extendedRig[20].position) <= openReach+.00001f, "rail exceeds its open stop");
    rig = source;
    // The port's tracked open transforms are different from the clip's open transforms.
    rig[0].position[0] += .04f;
    rig[10].rotation[0] = 0.3826834f;
    rig[10].rotation[1] = rig[10].rotation[2] = 0.0f;
    rig[10].rotation[3] = 0.9238795f;
    rig[20].position[1] += .264f;
    const auto stock = rig;
    const std::array blades = {pco::Blade{0.5f, true}, pco::Blade{1.0f, false}};
    check(pco::applyPose(rig, indices, parents, blades), "valid Mantis rig was rejected");
    unsigned moves = 0;
    for (size_t i = 0; i < rig.size(); ++i) {
        const auto& bone = rig[i];
        if (i >= rig.size()/2 || pco::wristSupport(i)) {
            check(std::memcmp(&bone, &stock[i], sizeof(bone)) == 0, "an anchor or the other arm moved");
            continue;
        }
        float norm = 0.0f;
        for (const float value : bone.rotation) norm += value * value;
        check(std::abs(norm - 1.0f) < .001f, "rotation was not normalized");
        if (std::memcmp(bone.rotation, stock[i].rotation, sizeof(bone.rotation)) != 0) ++moves;
        check(bone.position[3] == 1.0f && std::memcmp(bone.scale, stock[i].scale, sizeof(bone.scale)) == 0,
              "playback changed the scale of the assembly");
    }
    check(moves >= 2, "the mechanical assembly did not move");
    rig = stock;
    const std::array almostOpen = {pco::Blade{0.99f, false}, pco::Blade{1.0f, false}};
    check(pco::applyPose(rig, indices, parents, almostOpen), "near-open pose rejected");
    check(std::abs(rig[20].position[1] - stock[20].position[1]) < .02f, "near-open blade has a position jump");
    rig = stock;
    const std::array closed = {pco::Blade{0.0f, true}, pco::Blade{1.0f, false}};
    check(pco::applyPose(rig, indices, parents, closed), "closed pose rejected");
    const auto closedRig = rig;
    rig = stock;
    check(pco::applyPose(rig, indices, parents, {pco::Blade{0.0f, false}, opening}), "single-sided opening rejected");
    for (size_t i = 0; i < rig.size()/2; ++i) {
        if (i == pco::EdgeBase || i >= pco::EdgeCarrier || std::ranges::find(pco::SuspensionPanels, i) != pco::SuspensionPanels.end()) continue;
        for (int axis = 0; axis < 3; ++axis) {
            check(std::abs(rig[i].position[axis]-closedRig[i].position[axis]) < .00001f,
                  "moving the other blade changed the stowed pose");
        }
        for (int axis = 0; axis < 4; ++axis) {
            check(std::abs(rig[i].rotation[axis]-closedRig[i].rotation[axis]) < .00001f,
                  "opening and closing have different stowed poses");
        }
    }
    check(rig[pco::EdgeBase].scale[0] == 1.0f, "the opening clip changed the cutter scale");
    check(closedRig[pco::EdgeBase].scale[0] < 1.0f, "the nested cutter did not fit into the arm");
    check(closedRig[pco::CasingHinge].scale[0] < 1.0f, "the closed housing protrudes from the sleeve");
    check(std::abs(closedRig[pco::EdgeBase].scale[0]*closedRig[pco::BladePiston].scale[0]
                   -closedRig[pco::CasingHinge].scale[0]) < .00001f, "the piston and housing close at different scales");
    rig = stock;
    parents.back() = -1;
    check(!pco::applyPose(rig, indices, parents, blades), "foreign hierarchy accepted");
    check(std::memcmp(rig.data(), stock.data(), sizeof(rig)) == 0, "foreign hierarchy was partially applied");
    parents.back() = static_cast<int16_t>(pco::Parent[pco::BoneCount-1]);
    rig = stock;
    indices.back() = 0;
    check(!pco::applyPose(rig, indices, parents, blades), "duplicate bone accepted");
    check(std::memcmp(rig.data(), stock.data(), sizeof(rig)) == 0, "invalid pose was partially applied");

    pco::FrameHeader frame{2,{2,2}};
    pco::filterContacts(frame, blades);
    check(frame.count[0] == 0 && frame.count[1] == 2, "closing blade still hits");
    pco::FrameHeader other{3,{2,2}};
    pco::filterContacts(other, blades);
    check(other.count[0] == 2 && other.count[1] == 2, "other cyberware lost contacts");
}

void callValidation() {
    std::array<uint8_t, 16> code{};
    code[2] = 0xe8;
    code[3] = 5;
    check(pco::callMatches(code, 2, 12), "verified relative call rejected");
    check(!pco::callMatches(code, 2, 13), "foreign relative call accepted");
    check(!pco::callMatches(code, 15, 13), "truncated call accepted");
    for (const size_t site : pco::PublishCalls) {
        check(pco::publishReturn(site + 5), "publication call site rejected");
        check(!pco::publishReturn(site + 4), "unrelated call site accepted");
    }
}
}

int main() {
    pco::usePort(pco::KnownPorts.back());
    playback();
    callValidation();
    std::puts("Mantis playback and call guards passed.");
}
