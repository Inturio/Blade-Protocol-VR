#include "playback.hpp"
#include "climb_ik.hpp"
#include "footwork.hpp"
#include "Anim/MantisDeployment.hpp"

#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <vector>

namespace {
using Rig = std::vector<pco::Bone>;
using Model = std::vector<pco::Pose>;
constexpr size_t JointsPerArm = pco::BoneCount/2;

void check(bool result, const char* message) {
    if (result) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}

template<class T>
std::vector<T> read(const std::filesystem::path& path, size_t count) {
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    check(input && input.tellg() == static_cast<std::streamoff>(count*sizeof(T)), "invalid captured fixture");
    std::vector<T> rows(count);
    input.seekg(0);
    check(bool(input.read(reinterpret_cast<char*>(rows.data()), static_cast<std::streamsize>(count*sizeof(T)))),
          "cannot read captured fixture");
    return rows;
}

Model forward(const Rig& rig, std::span<const int16_t> parents) {
    Model model(rig.size());
    for (size_t i = 0; i < rig.size(); ++i) {
        const int parent = parents[i];
        const auto local = pco::localPose(rig[i]);
        model[i] = parent >= 0 && static_cast<size_t>(parent) < i ? pco::compose(model[parent], local) : local;
    }
    return model;
}

float distance(const float* a, const float* b) {
    return std::hypot(a[0]-b[0], a[1]-b[1], a[2]-b[2]);
}

struct Fixture {
    std::vector<int16_t> parents;
    Rig reference;
    Rig capture;
    std::array<int32_t, pco::BoneCount> indices;
    std::array<int32_t, 2> wrists;
    std::array<int32_t, 2> fingers;

    explicit Fixture(const std::filesystem::path& dir) {
        std::ifstream nameFile(dir/"player_names.txt");
        std::vector<std::string> names;
        for (std::string row; std::getline(nameFile, row);) {
            const size_t tab = row.find('\t');
            check(tab != std::string::npos, "invalid captured joint index");
            names.push_back(row.substr(tab+1));
        }
        check(names.size() == 766, "expected a real 766-joint capture from port 0.2.5.9");
        parents = read<int16_t>(dir/"player_parents.bin", names.size());
        reference = read<pco::Bone>(dir/"reference_full.bin", names.size());
        capture = read<pco::Bone>(dir/"player_local.bin", names.size());
        const auto resolve = [&](std::string_view name) {
            const auto it = std::ranges::find(names, name);
            check(it != names.end(), "joint absent from capture");
            return static_cast<int32_t>(it-names.begin());
        };
        for (size_t i = 0; i < indices.size(); ++i) indices[i] = resolve(cvr::vrik::MantisDeployment[i].name);
        for (size_t side = 0; side < 2; ++side) {
            check(std::ranges::equal(pco::StockMount[side], cvr::vrik::MantisDeployment[side*JointsPerArm].rotation),
                  "mirroring basis differs from the official profile");
        }
        check(resolve("LeftHand")==23 && resolve("RightHand")==24 && resolve("LeftArm")==17 && resolve("RightArm")==18
            && resolve("LeftUpLeg")==5 && resolve("RightUpLeg")==6, "blade contact chains do not match the capture");
        wrists = {resolve("l_innerWrist01_JNT"), resolve("r_innerWrist01_JNT")};
        fingers = {resolve("l_handIndex01_JNT"), resolve("r_handIndex01_JNT")};
    }

    Rig stock(int axis, float angle, const std::array<float, 2>& scale) const {
        // Rebuild the port's calibrated model transforms from the pinned mount profile.
        // The recorded pose supplies the real shoulder, forearm, hand and all untouched joints.
        auto rig = capture;
        auto model = forward(rig, parents);
        const auto referenceModel = forward(reference, parents);
        for (size_t side = 0; side < 2; ++side) {
            const int wrist = wrists[side], socket = parents[wrist];
            check(socket == indices[side*JointsPerArm+10], "unexpected wrist socket");
            pco::Pose mount{{}, {0,0,0,std::cos(angle*.5f)}};
            mount.rotation[axis] = std::sin(angle*.5f);
            const auto anchor = pco::rotate(mount.rotation, cvr::vrik::MantisDeploymentWristAnchor[side]);
            auto wristTarget = model[wrist];
            for (int k = 0; k < 3; ++k) mount.position[k] = wristTarget.position[k]-anchor[k]*scale[side];
            const size_t end = (side+1)*JointsPerArm;
            for (size_t i = side*JointsPerArm; i < end; ++i) {
                const int joint = indices[i];
                pco::Pose part{};
                const auto& profile = cvr::vrik::MantisDeployment[i];
                for (int k = 0; k < 3; ++k) part.position[k] = profile.position[k]*scale[side];
                std::ranges::copy(profile.rotation, part.rotation);
                model[joint] = pco::compose(mount, part);
                pco::writePose(rig[joint], pco::relativeTo(model[parents[joint]], model[joint]));
            }
            // The port finishes by welding the wrist pose back to the tracked hand.
            // Copy the captured orientation as well as position rather than shortcutting the wrist chain.
            std::ranges::copy(referenceModel[wrist].rotation, wristTarget.rotation);
            pco::writePose(rig[wrist], pco::relativeTo(model[socket], wristTarget));
        }
        return rig;
    }
};

void dynamicRig(const Fixture& fixture) {
    using namespace pco::physx;
    const auto vec = [](const pco::Pose& p) { return Vec3{p.position[0],p.position[1],p.position[2]}; };
    const auto rot = [](const pco::Pose& p) { return Quat{p.rotation[0],p.rotation[1],p.rotation[2],p.rotation[3]}; };
    const std::array<float,2> scale{.88f,1.12f};
    for (int axis = 0; axis < 3; ++axis) for (float angle : {-1.2f,0.f,1.2f}) {
        const auto stock = fixture.stock(axis,angle,scale);
        const auto reference = forward(stock,fixture.parents);
        for (const float opposite : {1.f,.54f}) for (int side : {0,1}) {
            const size_t first = side*JointsPerArm;
            const auto idx = [&](size_t i) { return fixture.indices[first+i]; };
            std::array<pco::Blade,2> cmd{};
            cmd[1-side].extension = opposite;
            auto plain = stock;
            check(pco::applyPose(plain,fixture.indices,fixture.parents,cmd,scale),"plain rig");
            const auto baseline = forward(plain,fixture.parents);
            const Articulation m{.155f,-.062f,.042f};
            cmd[side].motion = m;
            auto moving = stock;
            check(pco::applyPose(moving,fixture.indices,fixture.parents,cmd,scale),"dynamic rig");
            const auto pose = forward(moving,fixture.parents);
            for (const auto i : {idx(pco::EdgeBase),idx(pco::BladePiston),idx(pco::WristSocket),
                                  fixture.wrists[side],fixture.fingers[side],idx(pco::CasingHinge)}) {
                check(distance(reference[i].position,pose[i].position)<.00001f,"mechanism or wrist drift");
            }
            for (size_t j=0; j<JointsPerArm; ++j) {
                const auto i = fixture.indices[(1-side)*JointsPerArm+j];
                check(distance(baseline[i].position,pose[i].position)<.00001f,"movement leaked to other arm");
            }
            auto closing = stock;
            auto nextCmd=cmd;
            nextCmd[side].closingClip=true;
            nextCmd[side].extension=.9999f;
            check(pco::applyPose(closing,fixture.indices,fixture.parents,nextCmd,scale),"dynamic retraction");
            const auto folded=forward(closing,fixture.parents);
            check(distance(pose[idx(pco::EdgeTip)].position,folded[idx(pco::EdgeTip)].position)<.001f,
                  "jump on first closing frame");
            const auto carrier = idx(pco::EdgeCarrier);
            const auto tip = idx(pco::EdgeTip);
            auto p = vec(reference[carrier]);
            auto q = rot(reference[carrier]);
            const auto tipLocal = qrot(qconj(q),vec(reference[tip])-p);
            m.transform(side,scale[side],p,q);
            check(len3(p-vec(pose[carrier]))<.00002f,"carrier and collider diverged");
            check(len3((p+qrot(q,tipLocal))-vec(pose[tip]))<.00002f,"tip and collider diverged");
            check(len3(vec(reference[tip])-vec(pose[tip]))>.06f,"dynamic pose stayed rigid");
            m.transform(side,scale[side],p,q,true);
            check(len3(p-vec(reference[carrier]))<.00001f && qAngleRad(qmul(q,qconj(rot(reference[carrier]))))<.002f,
                  "motion changed calibration");
            pco::FrameHeader frame{2,{46,46}};
            pco::filterContacts(frame,cmd);
            check(frame.count[side]==46 && frame.count[1-side]==(opposite==1.f?46:0),"wrong contact mask");
        }
    }
}

void dynamicResponse() {
    using namespace pco::physx;
    for (int side : {0,1}) for (uint64_t interval : {7,11,16,25}) {
        ArmSample s{{0,.30f,0},{},.52f,0,1.f,100};
        BladeSpring spring;
        int clicks=0;
        auto advance = [&](MotionMode mode, int ms, float response=.5f) {
            for (int elapsed=0; elapsed<ms; elapsed+=static_cast<int>(interval)) {
                const auto old=spring.pose;
                s.stamp+=interval;
                if (spring.step(side,mode,s,.65f,response,s.stamp)) ++clicks;
                const auto& p=spring.pose;
                const float speed=(.59f*(std::abs(p.pitch-old.pitch)+std::abs(p.yaw-old.yaw))
                                   +std::abs(p.travel-old.travel))*1000.f/float(interval);
                check(speed<.881f,"animation-only speed too high");
            }
        };
        advance(MotionMode::Free,600);
        check(spring.pose.travel>.034f && spring.pose.pitch>.088f,"idle did not fold");
        const auto rest=spring.pose;
        s.reach=1.f; s.displacement.y=.56f;
        advance(MotionMode::Hold,300);
        check(spring.pose.pitch==rest.pitch && spring.pose.travel==rest.travel,"unstable guard");
        advance(MotionMode::Free,600);
        check(clicks==0,"guard release should stay quiet");
        s.reach=.52f; s.displacement.y=.3f;
        advance(MotionMode::Free,600);
        s.reach=1.f; s.displacement.y=.56f;
        advance(MotionMode::Free,600);
        check(spring.pose.travel<.0001f && spring.pose.pitch<.001f && clicks==1,"full reach or cue");
        advance(MotionMode::Contact,600);
        check(spring.pose.travel>.02f && spring.pose.travel<.023f,"wall pressure accumulated");
        advance(MotionMode::Free,600);
        check(spring.pose.travel<.0001f && clicks==1,"wall release");
        s.bend=.60f;
        advance(MotionMode::Free,400);
        check(std::abs(spring.pose.pitch)<.002f,"wrist changed the fully extended blade");
        s.bend=-.60f;
        advance(MotionMode::Free,400);
        check(std::abs(spring.pose.pitch)<.002f,"wrist tipped a straight arm down");
        const auto sign=side==0 ? 1.f : -1.f;
        const Vec3 line{.571f*sign,0,.025f*sign};
        const auto restAxis=qrot(Blade3MountRot[side],line);
        s.displacement.z=.09f;
        advance(MotionMode::Free,600);
        const auto fixedAxis=qrot(qmul(Blade3MountRot[side],spring.pose.turn()),line);
        check(fixedAxis.z>restAxis.z+.024f && spring.pose.yaw==0.f,"extended edge dipped on a mirrored rig");
        s.displacement.z=0;
        advance(MotionMode::Free,400);
        s.bend=0;
        for (int j=0; j<10; ++j) {
            s.displacement.x+=(side==0 ? 1.f : -1.f)*.002f*float(interval);
            advance(MotionMode::Free,1);
        }
        check(spring.pose.yaw==0.f,"cut twisted the hinge sideways");
        for (int j=0; j<120; ++j) {
            s.displacement.z=(j%2 ? .015f : -.015f);
            s.reach=j%3 ? .5f : 1.f;
            s.bend=j%2 ? 1.f : -1.f;
            advance(MotionMode::Free,1,1.f);
            check(spring.pose.yaw==0.f && spring.pose.pitch>=BladeSpring::ExtensionLimit && spring.pose.pitch<=.155f &&
                  spring.pose.travel>=0.f && spring.pose.travel<=.054f,"articulation outside hinge envelope");
        }
        s.bend=0; s.reach=1.f;
        advance(MotionMode::Free,600);
        check(std::abs(spring.pose.yaw)<.001f,"inertia did not settle");
        spring.step(side,MotionMode::Free,s,.6f,.5f,s.stamp+200);
        check(!spring.pose.active(),"stale pose");
        spring.pose=rest;
        spring.step(side,MotionMode::Off,s,.6f,.5f,s.stamp+201);
        check(!spring.pose.active(),"off must restore rigid pose");
    }
    BladeSpring fast, slow, small;
    ArmSample idle{{0,.30f,0},{},.52f,0,1.f,100};
    for (int j=0; j<10; ++j) {
        idle.stamp+=10;
        fast.step(0,MotionMode::Free,idle,1.f,1.f,idle.stamp);
        slow.step(0,MotionMode::Free,idle,1.f,0.f,idle.stamp);
        small.step(0,MotionMode::Free,idle,.2f,1.f,idle.stamp);
    }
    check(fast.pose.travel>slow.pose.travel && fast.pose.pitch>small.pose.pitch,"tuning had no effect");
    fast.step(0,MotionMode::Free,idle,0.f,.5f,idle.stamp);
    check(!fast.pose.active(),"zero amplitude must restore rigid pose");
    ForearmBladeRig r{};
    r.calibrated=true; r.forearmModel={0,.27f,0};
    ArmSample sample{};
    check(!sampleArm(0,r,{0,.54f,0},{},100,sample),"missing shoulder");
    r.hasShoulder=true;
    check(sampleArm(0,r,{0,.54f,0},{},100,sample) && std::abs(sample.reach-1.f)<.001f,"raw reach");
}

void run(const Fixture& fixture, const std::filesystem::path& captureDir) {
    constexpr int Samples = 240;
    float greatestReach = 0.0f, greatestWristDrift = 0.0f, greatestStep = 0.0f;
    float greatestClosedDistance = 0.0f, greatestSideError = 0.0f;
    bool fixed = true, reach = true, contained = true, continuity = true, independent = true, guided = true;
    for (int axis = 0; axis < 3; ++axis) {
        for (float angle : {-1.2f, 0.0f, 1.2f}) {
            const std::array scale = {1.0f+.1f*angle, 1.0f-.1f*angle};
            const auto stock = fixture.stock(axis, angle, scale);
            const auto reference = forward(stock, fixture.parents);
            auto parked = stock;
            const std::array<pco::Blade, 2> stowed = {pco::Blade{0, true}, pco::Blade{0, true}};
            check(pco::applyPose(parked, fixture.indices, fixture.parents, stowed, scale), "stowed rig rejected");
            const auto parkedModel = forward(parked, fixture.parents);
            for (size_t side = 0; side < 2; ++side) {
                const size_t first = side*JointsPerArm, opposite = (1-side)*JointsPerArm;
                const int wrist = fixture.wrists[side], socket = fixture.parents[wrist], finger = fixture.fingers[side];
                const auto pivot = fixture.indices[first+pco::BladePivot];
                const auto bladeBase = fixture.indices[first+pco::EdgeBase], tip = fixture.indices[first+pco::EdgeTip];
                const float limit = distance(reference[bladeBase].position, reference[tip].position);
                const int root = fixture.indices[first];
                const auto across = [&](const pco::Pose& pose) {
                    const auto local = pco::relativeTo(reference[root], pose);
                    return pco::rotate(pco::StockMount[side], local.position)[0];
                };
                const float openedWidth = across(reference[tip]);
                const float closedWidth = across(parkedModel[tip]);
                const float closedDistance = distance(parkedModel[tip].position, parkedModel[wrist].position);
                greatestClosedDistance = std::max(greatestClosedDistance, closedDistance/scale[side]);
                contained &= closedDistance <= .12f*scale[side];
                for (bool closing : {false, true}) {
                    Model previous;
                    for (int sample = 0; sample <= Samples; ++sample) {
                        const float phase = static_cast<float>(sample)/Samples;
                        auto command = stowed;
                        command[side] = {closing ? 1.0f-phase : phase, closing};
                        auto rig = stock;
                        check(pco::applyPose(rig, fixture.indices, fixture.parents, command, scale), "captured rig rejected");
                        const auto model = forward(rig, fixture.parents);
                        if (closing) {
                            const float width = across(model[tip]);
                            const float outside = std::max({0.0f, width-std::max(openedWidth, closedWidth),
                                                                  std::min(openedWidth, closedWidth)-width});
                            greatestSideError = std::max(greatestSideError, outside/scale[side]);
                            guided &= outside <= .002f*scale[side];
                        }
                        for (const int joint : {socket, wrist, finger, pivot}) {
                            const float drift = distance(model[joint].position, reference[joint].position);
                            greatestWristDrift = std::max(greatestWristDrift, drift);
                            fixed &= drift < .00005f;
                        }
                        const float length = distance(model[bladeBase].position, model[tip].position);
                        greatestReach = std::max(greatestReach, length/scale[side]);
                        reach &= length <= limit+.0005f;
                        const auto rail = fixture.indices[first+pco::EdgeRail];
                        const auto carrier = fixture.indices[first+pco::EdgeCarrier];
                        const float strokeRatio = closing ? pco::ClosingCarrierStroke/pco::ClosingRailStroke
                                                          : pco::OpeningCarrierStroke/pco::OpeningRailStroke;
                        for (int k = 0; k < 3; ++k) {
                            const float slide = stock[tip].position[k]-rig[tip].position[k];
                            check(std::abs(stock[rail].position[k]-rig[rail].position[k]-slide) < .00005f,
                                  "outer rail detached from its tip marker");
                            check(std::abs(stock[carrier].position[k]-rig[carrier].position[k]-strokeRatio*slide) < .00005f,
                                  "carrier and outer rail left their common slide");
                        }
                        for (size_t i = 0; i < JointsPerArm; ++i) {
                            const auto parkedJoint = fixture.indices[opposite+i];
                            independent &= std::ranges::equal(model[parkedJoint].position, parkedModel[parkedJoint].position)
                                && std::ranges::equal(model[parkedJoint].rotation, parkedModel[parkedJoint].rotation);
                            if (!previous.empty()) {
                                const auto joint = fixture.indices[first+i];
                                const float step = distance(model[joint].position, previous[joint].position);
                                greatestStep = std::max(greatestStep, step/scale[side]);
                                continuity &= step <= .025f*scale[side];
                            }
                        }
                        if (!captureDir.empty() && axis == 0 && angle == 0.0f && sample % 24 == 0) {
                            const std::string prefix = side == 0 ? "left-" : "right-";
                            const auto path = captureDir/(prefix+(closing ? "fold-" : "open-")+std::to_string(sample)+".bin");
                            std::ofstream file(path, std::ios::binary);
                            check(bool(file.write(reinterpret_cast<const char*>(rig.data()),
                                                  static_cast<std::streamsize>(rig.size()*sizeof(pco::Bone)))),
                                  "cannot save replay pose");
                        }
                        previous = model;
                    }
                }
            }
        }
    }
    std::printf("9 mount orientations, both arms, both clips, %d samples per clip\n", Samples+1);
    std::printf("Reach %.1f cm, stowed tip to wrist %.1f cm, socket/wrist drift %.3f mm, largest step %.2f mm\n",
                greatestReach*100, greatestClosedDistance*100, greatestWristDrift*1000, greatestStep*1000);
    std::printf("Maximum lateral excursion outside the closing endpoints %.2f mm\n", greatestSideError*1000);
    std::printf("wrist=%d reach=%d stowed=%d continuity=%d other=%d guided=%d\n",
                fixed, reach, contained, continuity, independent, guided);
    check(fixed && reach && contained && continuity && independent && guided, "captured Mantis rig invariant failed");
}

void wallRunFeet(const Fixture& fixture) {
    using namespace pco::traversal;
    using namespace pco::climb_ik;
    const auto initial=forward(fixture.capture,fixture.parents);
    const auto get=[&](int joint){return vector(initial[joint].position);};
    const auto pelvis=initial[fixture.parents[5]].rotation;
    const auto right=rotated(pelvis,{0,0,1});
    const auto facing=rotated(pelvis,{-.245f,-.970f,0});
    const auto start=(get(5)+get(6))*.5f;
    unsigned attempted=0, solved=0, plants=0;
    float largestStep=0, worstClearance=1, drift=0;
    float gaps[3]{1,1,1};
    for (const int hz : {45,72,90,120}) for (float sign : {-1.f,1.f}) for (float gap : {.30f,.50f,.63f}) for (float yaw : {0.f,.78539816f,1.57079633f}) for (float speed : {2.5f,5.5f,8.f}) {
        WallStride stride;
        const auto n=wallHeading(right*(sign*std::cos(yaw))-facing*std::sin(yaw));
        const auto tangent=cross(Up,n);
        const auto sense=sign;
        const Surface wallFace{start-n*gap,n};
        const auto direction=tangent*sense;
        const auto lean=n*.72f+Up*.69f;
        const auto sole=lean*(1.f/length(lean));
        std::array<std::optional<Vector>,2> prior{}, locked{};
        int contacts[2]{};
        for (int step=0; step<hz; ++step) {
            const Vector delta=direction*(speed*float(step)/float(hz));
            std::array<FootPlacement,2> feet{};
            for (int side : {0,1}) {
                const auto hip=get(5+side)+delta;
                const auto reach=length(get(5+side)-get(8+side))+length(get(8+side)-get(11+side));
                const auto ankle=hip-n*(dot(hip-wallFace.point,n)-.105f)-Up*.5f+direction*.33f;
                feet[side]={hip,reach,FootTarget{ankle,sole,direction}};
            }
            const auto poses=stride.run(feet,wallFace,speed*sense,start+delta,facing);
            check(!stride.supported(0) || !stride.supported(1),"double stance in a run");
            for (int side : {0,1}) {
                const int thigh=5+side,shin=8+side,foot=11+side,heel=29+side,toe=43+side;
                const Leg leg{get(thigh),get(shin),get(foot),get(heel),get(toe)};
                check(poses[side].has_value(),"lost leg in run");
                const auto& target=*poses[side];
                const auto aim=target.ankle-delta;
                if (prior[side]) largestStep=std::max(largestStep,length(aim-*prior[side])*float(hz));
                prior[side]=aim;
                if (stride.supported(side)) {
                    if (locked[side]) drift=std::max(drift,length(target.ankle-*locked[side]));
                    else ++contacts[side];
                    locked[side]=target.ankle;
                    ++plants;
                } else locked[side].reset();
                const FootTarget local{aim,target.soleNormal,target.toe};
                const auto rotations=solve(leg,local,pelvis,initial[thigh].rotation,initial[foot].rotation,side,true);
                ++attempted;
                if (!rotations) continue;
                ++solved;
                auto rig=fixture.capture;
                const std::array joints{thigh,shin,foot};
                for (int j=0; j<3; ++j) std::ranges::copy((*rotations)[j],rig[joints[j]].rotation);
                const auto fk=forward(rig,fixture.parents);
                check(length(vector(fk[foot].position)-aim)<.00006f,"IK missed the running ankle");
                for (const int joint : {toe,heel,shin}) {
                    const float offset=dot(vector(fk[joint].position)-wallFace.point,n);
                    worstClearance=std::min(worstClearance,offset);
                    auto& margin=gaps[joint==toe?0:joint==heel?1:2];
                    margin=std::min(margin,offset);
                }
            }
        }
        check(contacts[0]>=2 && contacts[1]>=1,"feet did not alternate");
    }
    std::printf("toe=%.4f heel=%.4f knee=%.4f\n",gaps[0],gaps[1],gaps[2]);
    std::printf("wall stride solved=%u/%u stance=%u worst clearance=%.5fm drift=%.5fm peak ankle=%.2fm/s\n",
                solved,attempted,plants,worstClearance,drift,largestStep);
    check(solved==attempted && worstClearance>-.002f && drift<.0001f && largestStep<14.f,
          "captured wall stride invariant");
}

void climbFeet(const Fixture& fixture) {
    using namespace pco::traversal;
    using pco::climb_ik::vector;
    const auto initial = forward(fixture.capture, fixture.parents);
    for (int side = 0; side < 2; ++side) {
        const int thigh = 5+side, shin = 8+side, foot = 11+side, heel = 29+side, toe = 43+side;
        const auto get = [&](int joint) { return vector(initial[joint].position); };
        const pco::climb_ik::Leg leg{get(thigh), get(shin), get(foot), get(heel), get(toe)};
        const Vector hip = leg.hip;
        {
            const auto parent = initial[fixture.parents[thigh]].rotation;
            for (int lead : {0,1}) for (int i=0; i<=60; ++i) {
                const auto step = pco::climb_ik::dashStep(leg,parent,initial[thigh].rotation,initial[foot].rotation,
                                                          side,lead,static_cast<float>(i)/60.f);
                check(step.has_value(),"ground dash failed on captured legs");
            }
            const auto tuck = pco::climb_ik::tuck(leg, parent, initial[thigh].rotation, initial[foot].rotation, side);
            check(tuck.has_value(), "both legs must reach the backflip tuck");
            const auto up = cross(pco::climb_ik::rotated(parent, {0,0,1}), pco::climb_ik::rotated(parent, {-.245f,-.970f,0}));
            auto rig = fixture.capture;
            const std::array joints{thigh, shin, foot};
            for (size_t j = 0; j < joints.size(); ++j) std::ranges::copy((*tuck)[j], rig[joints[j]].rotation);
            const auto tucked = forward(rig, fixture.parents);
            check(dot(vector(tucked[shin].position)-get(shin),up) > .40f, "backflip lifts knee");
            check(length(vector(tucked[thigh].position)-hip) < .00005f, "backflip hip remains anchored");
            using pco::climb_ik::tuckWeight;
            check(tuckWeight(5.3f, 0.f)==0 && tuckWeight(5.3f,.42f)==1 && tuckWeight(5.3f,.85f)==0,
                  "tuck follows flight");
        }
        for (const Vector face : {Vector{0,-1,0}, Vector{.6f,-.8f,0}, Up}) {
            const bool ledge = face.z > .5f;
            const auto normal = ledge ? Up : face*.72f+Up*.694f;
            const auto toeAim = onPlane(Vector{0,1,0}, normal);
            const auto target = FootTarget{hip+Vector{0,.35f,-leg.reach()*.78f}, normal, toeAim*(1.0f/length(toeAim))};
            const auto rotations = pco::climb_ik::solve(leg, target, initial[fixture.parents[thigh]].rotation,
                initial[thigh].rotation, initial[foot].rotation, side);
            check(rotations.has_value(), "reachable wall or ledge target rejected on captured leg");
            auto rig = fixture.capture;
            const std::array joints{thigh, shin, foot};
            for (size_t i = 0; i < joints.size(); ++i) std::ranges::copy((*rotations)[i], rig[joints[i]].rotation);
            const auto final = forward(rig, fixture.parents);
            check(length(vector(final[foot].position)-target.ankle) < .00005f, "captured ankle left its surface target");
            const auto sole = vector(final[toe].position)-vector(final[heel].position);
            check(dot(sole, target.toe)/length(sole) > .72f, "the foot does not point along the foothold");
            const auto kneeLocal = pco::localPose(rig[shin]);
            check(std::abs(kneeLocal.rotation[0]) < .0001f && std::abs(kneeLocal.rotation[1]) < .0001f
                && kneeLocal.rotation[2] < 0, "the knee bends only in the authored direction and plane");
            const auto pelvis = initial[fixture.parents[thigh]].rotation;
            const auto forward = pco::climb_ik::rotated(pelvis, {-.245f,-.970f,0});
            const auto axis = target.ankle-hip;
            const auto projected = onPlane(vector(final[shin].position)-hip, axis*(1.0f/length(axis)));
            check(dot(projected, forward) > .025f, "the knee fell behind the hip-to-foot plane");
            const auto stockAnkle = pco::localPose(fixture.capture[foot]);
            const auto solvedAnkle = pco::localPose(rig[foot]);
            float rotationDot = 0;
            for (size_t i = 0; i < 4; ++i) rotationDot += stockAnkle.rotation[i]*solvedAnkle.rotation[i];
            check(std::abs(rotationDot) > std::cos(.62f), "the ankle bends too far relative to the shin");
            const int opposite = 11+(1-side);
            check(distance(final[opposite].position, initial[opposite].position) < .00005f, "foot IK moved the opposite leg");
        }
    }
    std::puts("Capture: both feet follow a flat wall, an angled face and a ledge.");
}

void gripOnCapturedRig(const Fixture& fixture) {
    using namespace pco::climb_ik;
    const auto fk=forward(fixture.capture,fixture.parents);
    const auto pos=[&](int i){return vector(fk[i].position);};
    const auto rot=[&](int i){return fk[i].rotation;};
    float worst=0;
    for (int side : {0,1}) {
        const int wrist=23+side;
        check(fixture.parents[wrist]==20+side
            && fixture.parents[20+side]==17+side && fixture.parents[8+side]==5+side,"unexpected arm or leg indices");
        const auto origin=pos(17+side);
        const auto reach=length(pos(20+side)-origin)+length(pos(wrist)-pos(20+side));
        for (int step=0;step<90;++step) {
            const float theta=step*.06981317f;
            const auto target=origin+Vector{.11f*std::cos(theta),reach*.61f,.13f*std::sin(theta)};
            const Quaternion aim{std::sin(theta*.5f),0,0,std::cos(theta*.5f)};
            auto rig=fixture.capture;
            check(seatArm(rig.data(),static_cast<int>(rig.size()),fixture.parents.data(),side,target,aim,pos,rot),
                  "IK rejected a reachable hilt");
            const auto shown=forward(rig,fixture.parents);
            const auto result=vector(shown[wrist].position);
            worst=std::max(worst,length(result-target));
            check(length(result-target)<.001f,"forearm deviates from blade");
            check(length(vector(shown[24-side].position)-pos(24-side))<.00001f,"support changed the leading hand");
            float dot=0;
            for (int j=0;j<4;++j) dot+=shown[wrist].rotation[j]*aim[j];
            check(std::abs(dot)>.9999f,"grip orientation mismatch");
        }
    }
    std::printf("Captured arm chains: 180 reachable poses, peak wrist error %.6f m\n",worst);
}

void smoothClimbPose() {
    using pco::climb_ik::Quaternion;
    using pco::climb_ik::smoothRotation;
    Quaternion filtered{0,0,0,1};
    constexpr float Noise = .08f;
    for (int i = 0; i < 30; ++i) {
        const float sign = i%2 == 0 ? 1.0f : -1.0f;
        const Quaternion input{0,0,std::sin(Noise)*sign,std::cos(Noise)};
        filtered = smoothRotation(filtered, input, .011f, .062f);
        check(std::abs(filtered[2]) < .017f, "a planted leg rejects frame-to-frame rotation jitter");
    }
    const Quaternion step{0,0,-std::sin(.26f),std::cos(.26f)};
    for (int i = 0; i < 12; ++i) filtered = smoothRotation(filtered, step, .011f, .032f);
    check(std::abs(step[2]-filtered[2]) < .01f, "a swing leg follows a purposeful pose change during the step");
}
}

int main(int argc, char** argv) {
    check(argc == 2 || argc == 3, "provide the pinned Mantis fixture directory and optional replay output directory");
    const auto capture = argc == 3 ? std::filesystem::path(argv[2]) : std::filesystem::path{};
    if (!capture.empty()) std::filesystem::create_directories(capture);
    const Fixture fixture(argv[1]);
    dynamicResponse();
    dynamicRig(fixture);
    run(fixture, capture);
    climbFeet(fixture);
    wallRunFeet(fixture);
    gripOnCapturedRig(fixture);
    smoothClimbPose();
}
