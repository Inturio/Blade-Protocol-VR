#include "traversal.hpp"
#include "footwork.hpp"
#include "climb_ik.hpp"
#include "ledge.hpp"
#include "finisher_approach.hpp"
#include "blade_constraint.hpp"
#include "physx_probe.hpp"

#include <cstdio>
#include <cstdlib>
#include <vector>

namespace t = pco::traversal;
namespace {
const t::Surface Wall{{0, 1, 2}, {0, -1, 0}};

void check(bool condition, const char* message) {
    if (condition) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}

t::Frame approach() {
    t::Frame frame{.02f, true, true};
    frame.hands[1] = {true, true, false, {0,.48f,2}, Wall.point, Wall.point, {0,1.6f,0}, Wall};
    return frame;
}

void climb() {
    t::Climber climber;
    auto frame = approach();
    auto& right = frame.hands[1];
    check(!climber.update(frame).bodyVelocity, "a normal strike cannot start climbing");
    right.grip = true;
    right.velocity = {2,0,0};
    check(!climber.update(frame).bodyVelocity, "a slash along the surface cannot start climbing");
    right.velocity = {0,1.2f,0};
    auto output = climber.update(frame);
    check(output.actions[1] == t::Action::Plant && output.anchors[1] && !output.anchors[0],
          "a deliberate thrust only anchors the selected blade");
    right.impact.reset();
    right.freeTip.z -= .23f;
    output = climber.update(frame);
    check(output.bodyVelocity && output.bodyVelocity->z > 1.9f && output.bodyVelocity->z < 2.2f,
          "pulling the controller down moves the capsule up");
    right.freeTip = Wall.point;
    output = climber.update(frame);
    check(output.bodyVelocity && t::length(*output.bodyVelocity) < .001f, "a stationary hold suspends the fall");
    right.grip = false;
    right.velocity = {0,0,-1.6f};
    output = climber.update(frame);
    check(output.actions[1] == t::Action::PullOut && !output.bodyVelocity && !output.launch,
          "a release-frame speed spike only detaches the blade");
    check(!climber.update(frame).launch, "a launch is delivered once");
    right.grip = true;
    right.impact = Wall;
    right.velocity = {0,1.6f,0};
    check(climber.update(frame).anchors[1].has_value(), "the hand can replant on a fresh grip after a launch");
    right.velocity = {0,1.8f,1.3f};
    for (int i = 0; i < 4; ++i) climber.update(frame);
    right.grip = false;
    output = climber.update(frame);
    check(output.launch && t::dot(*output.launch, Wall.normal) > 1.0f && output.launch->z < 0,
          "pushing against the wall while releasing leaves the wall with downward momentum");
    right.grip = true;
    right.impact.reset();
    for (int i = 0; i < 31; ++i) climber.update(frame);
    right.impact = Wall;
    check(!climber.update(frame).bodyVelocity, "a stale grip cannot catch during unrelated combat");
}

float releaseAfterPull(float dt, float speed, float pause) {
    t::Climber climber;
    auto frame = approach();
    frame.dt = dt;
    auto& right = frame.hands[1];
    climber.update(frame);
    right.grip = true;
    check(climber.update(frame).anchors[1].has_value(), "jump fixture needs the wall anchor");
    right.impact.reset();
    right.velocity = {};
    // The instantaneous VRIK pose can lag. The separate controller velocity still records the stroke.
    right.controllerVelocity = t::Vector{.05f,.16f,-speed};
    for (float elapsed = 0; elapsed < .12f; elapsed += dt) {
        right.freeTip.z -= speed*dt;
        const auto held = climber.update(frame);
        check(!held.launch && held.anchors[1], "a fast stroke with grip held continues climbing");
    }
    right.controllerVelocity = t::Vector{};
    for (float elapsed = 0; elapsed < pause; elapsed += dt) climber.update(frame);
    right.grip = false;
    const auto output = climber.update(frame);
    check(output.actions[1] == t::Action::PullOut && !output.anchors[1], "release always detaches the blade");
    check(!climber.update(frame).launch, "grip release emits at most one launch");
    if (!output.launch) return 0;
    check(std::abs(t::dot(*output.launch, Wall.normal)) < .001f, "an upward launch follows the wall plane");
    check(!t::launchVelocity(*output.launch, .81f), "the launch finishes at the apex");
    const auto early = t::launchVelocity(*output.launch, .1f);
    const auto late = t::launchVelocity(*output.launch, .3f);
    check(early && late && early->z > late->z && late->z > 0, "the capsule carries upward speed after the gesture");
    return output.launch->z;
}

void jump() {
    for (const float dt : {.011f, .020f, .033f}) {
        const float normal = releaseAfterPull(dt, 1.6f, .085f);
        const float strong = releaseAfterPull(dt, 2.38f, .085f);
        check(normal > 4.1f && strong > normal+1.5f, "launch speed scales with a fast pull at several frame rates");
        check(releaseAfterPull(dt, .72f, .015f) == 0, "a slow pull and release only detaches the blades");
        check(releaseAfterPull(dt, 2.38f, .25f) == 0, "a pause clears momentum from an earlier pull");
    }
}

void staggeredRelease() {
    t::Climber climber;
    auto frame = approach();
    frame.hands[0] = frame.hands[1];
    climber.update(frame);
    frame.hands[0].grip = frame.hands[1].grip = true;
    const auto anchored = climber.update(frame);
    check(anchored.anchors[0] && anchored.anchors[1], "both hands reach the wall");
    frame.hands[0].velocity = {0,0,-1.7f};
    frame.hands[1].velocity = {};
    for (int i = 0; i < 6; ++i) climber.update(frame);
    frame.hands[0].grip = false;
    const auto first = climber.update(frame);
    check(first.anchors[1] && !first.launch, "releasing one hand still holds with the other");
    climber.update(frame);
    climber.update(frame);
    frame.hands[1].grip = false;
    const auto last = climber.update(frame);
    check(last.launch && last.launch->z > 4, "near-simultaneous release keeps the active hand's momentum");

    t::GripMomentum ceilingSwing;
    for (int i = 0; i < 6; ++i) ceilingSwing.record({-1.7f,0,-.05f}, .016f);
    const auto across = ceilingSwing.release({{0,0,2.5f}, {0,0,-1}});
    check(across && across->x > 2.8f && std::abs(across->z) < .001f, "a ceiling swing transfers horizontal momentum");
}

void contactTiming() {
    t::Climber climber;
    auto frame = approach();
    auto& hand = frame.hands[1];
    climber.update(frame);
    hand.grip = true;
    hand.impact.reset();
    hand.velocity = {};
    for (int i = 0; i < 17; ++i) climber.update(frame);
    hand.velocity = {0,.77f,0};
    check(!climber.update(frame).bodyVelocity, "a thrust by itself cannot attach the blade");
    hand.velocity = {};
    climber.update(frame);
    hand.impact = Wall;
    check(climber.update(frame).anchors[1].has_value(), "grip allows a slower approach and a delayed surface sample");
}

void pullLagAndGroundDash() {
    for (float dt : {1.f/45,1.f/72,1.f/90,1.f/120}) {
        t::Climber climber;
        auto frame = approach();
        frame.dt = dt;
        climber.update(frame);
        auto& right = frame.hands[1];
        right.grip = true;
        check(climber.update(frame).anchors[1].has_value(),"pull start");
        right.impact.reset();
        const auto initial = right.freeTip;
        right.freeTip.z -= .95f;
        for(float t=0;t<.08f;t+=dt)
            check(climber.update(frame).anchors[1].has_value(),"brief pull lag released the blade");
        right.freeTip=initial;
        check(climber.update(frame).anchors[1].has_value(),"pull recovery");
        right.freeTip.z -= .95f;
        for(float t=0;t<.18f;t+=dt) climber.update(frame);
        check(!climber.update(frame).anchors[1],"persistent stretch did not release");
        for (const float distance : {.60f,2.1f,4.1f}) {
            t::FinisherApproach dash;
            t::Vector p{};
            check(dash.beginGroundDash(p,{0,distance,0}),"dash start");
            float last=0;
            for (float time=0; time<.95f && dash.phase==t::FinisherApproach::Moving; time+=dt) {
                const auto move=dash.tick(p,dt);
                check(move && move->z==0 && move->y>=-.001f && move->y<=15.01f,"ground dash trajectory");
                p=p+*move*dt;
                check(dash.dashProgress()>=last && p.y<=distance+.001f,"dash overshoot");
                last=dash.dashProgress();
            }
            check(dash.phase==t::FinisherApproach::Arrived && std::abs(p.y-distance)<.04f,"dash arrival");
        }
    }
}

void slide() {
    t::Climber climber;
    auto frame = approach();
    frame.grounded = false;
    frame.bodyVelocity = {0,0,-8};
    auto& right = frame.hands[1];
    climber.update(frame);
    right.grip = true;
    auto output = climber.update(frame);
    check(output.actions[1] == t::Action::Plant && !output.sliding[1], "falling speed alone does not start a slide");
    right.slideRequested = true;
    output = climber.update(frame);
    check(output.actions[1] == t::Action::StartSlide && output.bodyVelocity && output.bodyVelocity->z < -5.0f && output.bodyVelocity->z > -8.8f,
          "the anchored blade's trigger starts braking toward configured cruise speed");
    float lastSpeed = output.slideSpeed;
    auto surface = Wall;
    for (int i = 0; i < 45; ++i) {
        surface.point.z -= lastSpeed*frame.dt;
        right.freeTip = surface.point;
        right.slideSurface = surface;
        output = climber.update(frame);
        check(output.bodyVelocity && output.slideSpeed <= lastSpeed + .02f && output.bodyVelocity->z < 0,
              "sliding brakes progressively while remaining on the surface");
        lastSpeed = output.slideSpeed;
    }
    check(std::abs(lastSpeed-t::DefaultSlideCruise) < .10f && lastSpeed > 5.35f,
          "the slide settles at the default faster cruise speed (5.5 m/s)");
    right.slideSurface.reset();
    output = climber.update(frame);
    check(output.anchors[1].has_value(), "one seam does not drop the sliding hand");
    right.slideSurface = surface;
    check(climber.update(frame).anchors[1].has_value(), "the blade continues on the face beyond a seam");
    right.slideRequested = false;
    output = climber.update(frame);
    check(output.anchors[1] && !output.sliding[1], "releasing only the trigger returns to a static grip");
    right.slideRequested = true;
    check(climber.update(frame).sliding[1], "pressing the trigger again resumes sliding");
    right.slideSurface.reset();
    for (int i = 0; i < 12 && output.anchors[1]; ++i) output = climber.update(frame);
    check(output.actions[1] == t::Action::LostContact && output.losses[1] == t::Loss::Surface && !output.bodyVelocity,
          "a lasting loss of the wall clears the slide and reports the cause");
    frame.dt = .2f;
    check(!climber.update(frame).bodyVelocity, "a stale frame cannot drive the player");

    frame = approach();
    frame.grounded = false;
    frame.bodyVelocity = {0,0,-2};
    frame.hands[1].velocity = {0,0,-1.2f};
    climber.update(frame);
    frame.hands[1].grip = true;
    frame.hands[1].slideRequested = true;
    check(climber.update(frame).actions[1] == t::Action::StartSlide, "grip and trigger can catch a falling player facing the wall");

    // Glisse à 2 lames plantées + calibration vitesse personnalisée (8.5 m/s).
    t::Climber dual;
    frame = approach();
    frame.grounded = false;
    frame.slideCruise = 8.5f;
    frame.hands[0] = frame.hands[1];
    dual.update(frame);
    frame.hands[0].grip = frame.hands[1].grip = true;
    output = dual.update(frame);
    check(output.anchors[0] && output.anchors[1], "dual slide plants both blades on the wall");
    frame.hands[0].slideRequested = true;
    frame.hands[1].slideRequested = true;
    output = dual.update(frame);
    check(output.sliding[0] && output.sliding[1] && output.slideSpeed >= 8.3f && output.bodyVelocity && output.bodyVelocity->z <= -8.0f,
          "both planted blades can slide together at the menu-calibrated speed");

    // Anti-spam StartSlide : un flash ponctuel de grounded n'enchaîne pas StartSlide en boucle.
    frame.grounded = true;
    dual.update(frame);
    frame.grounded = false;
    output = dual.update(frame);
    check(output.actions[0] != t::Action::StartSlide && output.actions[1] != t::Action::StartSlide,
          "a brief grounded flicker during a wall slide does not spam StartSlide on the next frame");
}

void wallRunning() {
    // Same solver for the left/right free arm and for two open Mantis blades.
    for (int hz : {45,72,90,120}) for (int mask : {1,2,3}) for (float sign : {-1.f,1.f}) {
        t::Climber climber;
        auto frame=approach();
        frame.dt=1.f/hz;
        frame.grounded=false;
        frame.capsule=t::Vector{};
        frame.bodyVelocity={sign*6.2f,.45f,-1.f};
        frame.hands[0]=frame.hands[1];
        for (int s=0; s<2; ++s) {
            auto& hand=frame.hands[s];
            hand.deployed=(mask&(1<<s))!=0;
            hand.velocity={};
            hand.slideRequested=hand.grip=hand.deployed;
        }
        auto out=climber.update(frame);
        check(out.runningCatch && out.bodyVelocity && std::abs(out.bodyVelocity->x-sign*6.2f)<.001f
              && std::abs(out.bodyVelocity->z)<.001f,"jump to wall lost momentum on first contact");
        auto tick=[&](bool blocked=false) {
            if (out.bodyVelocity) {
                frame.bodyVelocity=*out.bodyVelocity;
                if (!blocked) *frame.capsule=*frame.capsule+*out.bodyVelocity*frame.dt;
            }
            for (int s=0; s<2; ++s) if (out.anchors[s]) {
                auto& hand=frame.hands[s];
                auto next=*out.anchors[s];
                next.point=next.point+out.scrape*frame.dt;
                hand.slideSurface=next;
                hand.freeTip=next.point;
            }
            out=climber.update(frame);
        };
        frame.forward=1.f;
        for (int j=0; j<hz; ++j) {
            tick();
            check(out.bodyVelocity && out.wallSpeed*sign>5.f && std::abs(out.scrape.z)<1.4f,
                  "forward stick did not maintain the catch");
        }
        check(frame.capsule->z>.39f && frame.capsule->z<.55f && out.scrape.z<0,"wallrun apex");
        {
            // Run a copy to exhaustion, keeping the stick held after changing direction.
            auto longRun=climber;
            auto held=frame;
            auto result=out;
            for (int j=0;j<hz*4;++j) {
                *held.capsule=*held.capsule+*result.bodyVelocity*held.dt;
                held.bodyVelocity=*result.bodyVelocity;
                for (int s=0; s<2; ++s) if (result.anchors[s]) {
                    auto next=*result.anchors[s];
                    next.point=next.point+result.scrape*held.dt;
                    held.hands[s].slideSurface=next;
                    held.hands[s].freeTip=next.point;
                }
                if (j==hz/3) held.strafe=-sign;
                if (j==hz/2 && mask==3) held.hands[0].grip=false;
                result=longRun.update(held);
                check(result.bodyVelocity && !result.launch,"wallrun lost the wall");
                if (j==hz) check(result.scrape.z<-1.4f,"missing descent");
                if (j>hz*1.6f) check(result.wallSpeed==0 && result.scrape.z<-5.f,"infinite wallrun");
            }
            for (auto& h:held.hands) h.slideRequested=false;
            for (int j=0;j<hz/5;++j) result=longRun.update(held);
            for (auto& h:held.hands) h.slideRequested=true;
            result=longRun.update(held);
            check(result.wallSpeed==0,"a quick trigger tap renewed the run");
            for (auto& h:held.hands) h.slideRequested=false;
            for (int j=0;j<hz;++j) result=longRun.update(held);
            for (auto& h:held.hands) h.slideRequested=true;
            result=longRun.update(held);
            check(result.wallSpeed*sign<0,"static hold did not renew wallrun");
        }
        frame.forward=0;
        for (int j=0; j<hz/2; ++j) {
            const auto prior=*out.bodyVelocity;
            tick();
            check(out.bodyVelocity && t::length(*out.bodyVelocity-prior)<40.f*frame.dt,"abrupt end of wallrun");
        }
        check(out.wallSpeed==0 && out.bodyVelocity->z<-5.f,"neutral did not resume vertical slide");
        frame.strafe=.13f*sign;
        tick();
        check(out.wallSpeed==0.f,"joystick drift started wallrun");
        for (auto& h:frame.hands) h.slideRequested=false;
        for (int j=0;j<hz;++j) tick();
        for (auto& h:frame.hands) h.slideRequested=true;
        frame.strafe=-sign;
        for (int j=0; j<hz/2; ++j) {
            const auto prior=*out.bodyVelocity;
            tick();
            check(out.bodyVelocity && t::length(*out.bodyVelocity-prior)<40.f*frame.dt,"abrupt start from slide");
        }
        check(out.wallSpeed*sign<-5.f && out.bodyVelocity->z>0.f,"failed to run from slide");
        frame.strafe=sign;
        for (int j=0; j<hz; ++j) {
            const float prior=out.wallSpeed;
            tick();
            check(out.bodyVelocity && std::abs(prior-out.wallSpeed)<=18.f*frame.dt && std::abs(out.bodyVelocity->z)<1.4f,
                  "reversal snapped or fell");
        }
        if (mask==3) {
            frame.hands[0].grip=false;
            tick();
            check(!out.launch && !out.anchors[0] && out.anchors[1] && out.wallSpeed*sign>5.f,"handover lost speed");
        }
        if (mask==1) {
            for (int j=0; j<hz/2; ++j) tick(true);
            check(out.wallSpeed==0 && out.bodyVelocity->z<-5.f,"running into obstacle kept driving the capsule");
        } else {
            frame.hands[1].grip=false;
            tick();
            check(out.launch && out.launch->x*sign>5 && !out.bodyVelocity && out.runRelease && !out.backflip,
                  "release lost tangent");
            check(!t::runReleaseVelocity(*out.launch,.21f),"passive carry lasted too long");
        }
    }
    for (int hz : {45,72,90,120}) {
        const t::Vector reach{.28f,.42f,0};
        pco::climb_ik::WallPin pin({0,0,0,1},reach,reach);
        pin.correction={.14f,.02f,0};
        for (int j=0;j<4*hz;++j) {
            const auto before=pin.offset;
            pin.steer(Wall.normal,j<hz?6.f:-6.f,j<2*hz?1.f:0.f,1.f/hz);
            check(t::length(pin.offset-before)<1.8f/hz && pin.rotation[3]>.988f,"pinned wrist spun");
            check(t::length(pin.offset-pco::climb_ik::rotated(pin.rotation.data(),reach))<.0001f,"tip drift");
            if (j==hz) check(pin.offset.x<reach.x-.05f && pin.correction.x<.001f,"did not align on wall");
        }
        check(t::length(pin.offset-reach)<.0001f,"wrist did not return to static grip");
    }
    for (const t::Vector normal : {t::Vector{0,-1,0},t::Vector{0,0,-1},t::Vector{0,.28f,-.96f}}) {
        for (int hz : {45,72,90,120}) for (float sign : {-1.f,1.f}) {
            const auto reach=normal*-.46f;
            const t::Vector along{sign*.13f,0,0}, wrist{.05f,.4f,1.8f};
            pco::climb_ik::WallPin pin({0,0,0,1},reach,reach);
            for (int frame=0;frame<2*hz;++frame) {
                const auto before=pin.offset;
                const auto delta=frame<hz ? reach+along : reach-along;
                pin.steer(normal,0,0,1.f/hz,delta);
                check(t::length(pin.offset-before)<1.6f/hz && pin.rotation[3]>.988f,"grip rotation snapped");
                check(t::length(pin.freeTip(wrist)-(wrist+reach))<1e-5f,"visual steering caused artificial pull");
                check(t::length(pin.offset-pco::climb_ik::rotated(pin.rotation.data(),reach))<1e-5f,"lost pivot");
                if (frame==hz-1) check(sign*pin.offset.x>.07f,"grip did not follow wrist");
            }
            check(sign*pin.offset.x<-.07f,"static grip failed to reverse on wall or ceiling");
        }
    }
    // Stick already deflected on a stationary grip. Do not start with one frame of free fall.
    {
        t::Climber grip;
        auto f=approach();
        f.grounded=false;
        grip.update(f);
        auto& hand=f.hands[1];
        hand.grip=true;
        for (int j=0;j<20;++j) grip.update(f);
        f.strafe=-1.f;
        hand.slideRequested=true;
        auto m=grip.update(f);
        check(m.bodyVelocity && m.wallSpeed<0 && m.wallSpeed>-.5f && m.bodyVelocity->z>-.001f,
              "stick and trigger on a fixed grip caused a drop");
        hand.slideSurface=Wall;
        for (int j=0;j<25;++j) m=grip.update(f);
        hand.slideRequested=false;
        m=grip.update(f);
        check(m.anchors[1] && !m.sliding[1] && m.wallSpeed==0 && !m.launch,"trigger did not restore static grip");
    }
    for (int delay : {7,8,25}) {
        t::Climber climber;
        auto frame=approach();
        frame.grounded=false;
        frame.bodyVelocity={6,.7f,0};
        auto& hand=frame.hands[1];
        hand.velocity={};
        climber.update(frame);
        hand.grip=true;
        auto out=climber.update(frame);
        check(out.anchors[1] && out.bodyVelocity && t::length(*out.bodyVelocity)<.01f && !out.sliding[1],
              "grip only must remain static");
        frame.bodyVelocity={};
        for (int j=1; j<delay; ++j) out=climber.update(frame);
        hand.slideRequested=true;
        out=climber.update(frame);
        check(out.runningCatch==(delay==7),"150 ms catch window");
        if (delay==7) {
            check(out.wallSpeed>0 && out.wallSpeed<1.f,"late trigger snapped to cruise speed");
            hand.slideSurface=Wall;
            for (int j=0;j<12;++j) out=climber.update(frame);
            check(out.wallSpeed>5.9f,"late trigger lost stored velocity");
        } else {
            check(out.bodyVelocity && out.bodyVelocity->z<-5 && out.wallSpeed==0,"old momentum leaked");
            hand.slideSurface=Wall;
            frame.strafe=1;
            for (int j=0; j<20; ++j) out=climber.update(frame);
            check(out.wallSpeed>5 && out.bodyVelocity->z>-.05f,"slide from stationary climb");
        }
        hand.slideSurface.reset();
        for (int j=0; j<7; ++j) out=climber.update(frame);
        check(!out.anchors[1] && !out.bodyVelocity && !out.launch,"ran past wall end");
    }
    {
        // Diagonal wall and a deliberate outward push on release.
        t::Climber c;
        auto f=approach();
        f.grounded=false;
        auto& hand=f.hands[1];
        const t::Surface face{Wall.point,{.6f,-.8f,0}};
        const auto tangent=t::cross(t::Up,face.normal);
        hand.impact=hand.slideSurface=face;
        hand.base=hand.tip+face.normal*.48f;
        f.bodyVelocity=tangent*5.f-face.normal*2.f;
        hand.grip=hand.slideRequested=true;
        f.forward=1.f;
        auto m=c.update(f);
        check(m.runningCatch && m.bodyVelocity && t::length(*m.bodyVelocity-tangent*5.f)<.001f,
              "diagonal catch changed tangent");
        hand.velocity=face.normal*-2.f;
        for (int j=0; j<8; ++j) m=c.update(f);
        hand.grip=false;
        m=c.update(f);
        check(m.launch && !m.runRelease && t::dot(*m.launch,tangent)>4.f && t::dot(*m.launch,face.normal)>2.f,
              "outward jump lost lateral velocity");
    }
    t::Climber climber;
    auto frame=approach();
    frame.bodyVelocity={5,.45f,0};
    frame.strafe=1;
    auto& h=frame.hands[1];
    h.grip=h.slideRequested=true;
    auto out=climber.update(frame);
    check(out.wallSpeed==0 && !out.sliding[1],"grounded wallrun");
    frame.grounded=false;
    frame.allowed=false;
    climber.update(frame);
    frame.allowed=true;
    h.impact.reset();
    for (int j=0;j<60;++j) climber.update(frame);
    h.impact=Wall;
    out=climber.update(frame);
    check(out.runningCatch,"prearmed slide expired before reaching wall");
    h.tracked=false;
    out=climber.update(frame);
    check(!out.bodyVelocity && !out.launch && out.losses[1]==t::Loss::Tracking,"tracking loss did not cancel run");
}

void lateralAndWallPushLaunch() {
    // 1. Élan latéral le long d'une façade.
    t::GripMomentum lateral;
    for (int i = 0; i < 8; ++i) lateral.record({-2.0f, 0.f, -.2f}, .016f);
    const auto side = lateral.release(Wall);
    check(side && side->x > 4.0f && side->z > 1.2f && std::abs(t::dot(*side, Wall.normal)) < .2f,
          "a lateral wall stroke launches briskly sideways with a small lift arc");
    const auto sideMid = t::launchVelocity(*side, .35f);
    check(sideMid && sideMid->x > 3.5f, "lateral launch carries horizontal speed past 0.35 s");

    // 2. Répulsion franche hors du mur (pour sauter vers un mur ou toit opposé).
    t::GripMomentum pushOff;
    for (int i = 0; i < 8; ++i) pushOff.record({0.f, 2.1f, -.8f}, .016f);
    const auto away = pushOff.release(Wall);
    check(away && t::dot(*away, Wall.normal) > 4.0f && away->z > 3.0f,
          "pushing off a wall launches cleanly away from the wall with ballistic height");
    const auto awayMid = t::launchVelocity(*away, .40f);
    check(awayMid && t::dot(*awayMid, Wall.normal) > 3.5f,
          "wall push-off carries outward distance long enough to cross to another wall");
}

// Both blades planted on the facade while airborne; hands then stand still.
t::Frame dualHang(t::Climber& climber, bool backflip) {
    auto frame = approach();
    frame.grounded = false;
    frame.backflip = backflip;
    frame.hands[0] = frame.hands[1];
    climber.update(frame);
    frame.hands[0].grip = frame.hands[1].grip = true;
    const auto held = climber.update(frame);
    check(held.anchors[0] && held.anchors[1], "the backflip fixture plants both blades");
    for (auto& hand : frame.hands) {
        hand.impact.reset();
        hand.velocity = {};
    }
    return frame;
}

void backflip() {
    const t::Vector shove{0, 1.8f, -.6f}; // both controllers drive into the wall: the body leaves it backward
    {
        t::Climber climber;
        auto frame = dualHang(climber, true);
        for (auto& hand : frame.hands) hand.velocity = shove;
        for (int i = 0; i < 6; ++i) {
            const auto held = climber.update(frame);
            check(held.anchors[0] && held.anchors[1] && !held.launch, "pushing with both blades keeps the hold until release");
        }
        frame.hands[0].grip = frame.hands[1].grip = false;
        const auto output = climber.update(frame);
        check(output.backflip && output.launch && !output.launchWall, "pushing off with both blades launches a backflip");
        const auto launch = *output.launch;
        check(t::dot(launch, Wall.normal) > 3.3f && launch.z > 5.2f && launch.z < 6.7f,
              "the backflip arcs high and away from the wall");
        const float rise = launch.z/t::BackflipGravity;
        const auto apex = t::backflipVelocity(launch, rise);
        const auto late = t::backflipVelocity(launch, rise+.15f);
        check(apex && std::abs(apex->z) < .05f && t::dot(*apex, Wall.normal) > 3.3f,
              "the body still travels backward at the apex");
        check(late && late->z < -1.f, "the arc continues through the descending half of the flip");
        check(!t::backflipVelocity(launch, rise+t::BackflipCarry+.01f), "the backflip hands the body back to the game");
        check(!climber.update(frame).launch, "a backflip is delivered once");
    }
    {
        t::Climber climber;
        auto frame = dualHang(climber, false);
        for (auto& hand : frame.hands) hand.velocity = shove;
        for (int i = 0; i < 6; ++i) climber.update(frame);
        frame.hands[0].grip = frame.hands[1].grip = false;
        const auto output = climber.update(frame);
        check(output.launch && !output.backflip && t::dot(*output.launch, Wall.normal) > 4.0f,
              "with the option off the same push keeps the ordinary wall push-off");
    }
    {
        t::Climber climber;
        auto frame = approach();
        frame.grounded = false;
        frame.backflip = true;
        climber.update(frame);
        frame.hands[1].grip = true;
        check(climber.update(frame).anchors[1].has_value(), "the single-blade fixture plants");
        frame.hands[1].velocity = shove;
        for (int i = 0; i < 6; ++i) climber.update(frame);
        frame.hands[1].grip = false;
        const auto output = climber.update(frame);
        check(output.launch && !output.backflip, "a single blade keeps the ordinary push-off");
    }
    {
        t::Climber climber;
        auto frame = dualHang(climber, true);
        for (auto& hand : frame.hands) hand.velocity = {0, 0, -1.7f};
        for (int i = 0; i < 6; ++i) climber.update(frame);
        frame.hands[0].grip = frame.hands[1].grip = false;
        const auto output = climber.update(frame);
        check(output.launch && !output.backflip && output.launch->z > 4.f,
              "a two-blade pull along the wall stays an upward climbing jump");
    }
    {
        t::Climber climber;
        auto frame = dualHang(climber, true);
        for (auto& hand : frame.hands) hand.velocity = shove;
        for (int i = 0; i < 6; ++i) climber.update(frame);
        frame.grounded = true;
        frame.hands[0].grip = frame.hands[1].grip = false;
        check(!climber.update(frame).backflip, "no backflip from the ground");
    }
    {
        t::Climber climber;
        auto frame = dualHang(climber, true);
        for (auto& hand : frame.hands) hand.velocity = shove;
        for (int i = 0; i < 6; ++i) climber.update(frame);
        frame.hands[0].grip = false;
        check(!climber.update(frame).launch, "the first blade out leaves the other holding");
        frame.hands[1].velocity = {};
        for (int i = 0; i < 3; ++i) climber.update(frame);
        frame.hands[1].grip = false;
        const auto output = climber.update(frame);
        check(output.backflip && output.launch, "a staggered two-blade release still flips");
    }
    {
        t::Climber climber;
        auto frame = dualHang(climber, true);
        frame.bodyVelocity = {0, 0, -6};
        for (auto& hand : frame.hands) hand.slideRequested = true;
        auto output = climber.update(frame);
        check(output.sliding[0] && output.sliding[1], "both blades scrape down the facade");
        auto surface = Wall;
        for (int i = 0; i < 8; ++i) {
            surface.point.z -= output.slideSpeed*frame.dt;
            for (auto& hand : frame.hands) {
                hand.freeTip = surface.point;
                hand.slideSurface = surface;
                if (i >= 2) hand.velocity = shove;
            }
            output = climber.update(frame);
            check(output.sliding[0] && output.sliding[1] && !output.launch, "the push keeps both blades sliding until release");
        }
        for (auto& hand : frame.hands) {
            hand.grip = false;
            hand.slideRequested = false;
        }
        output = climber.update(frame);
        check(output.backflip && output.launch && output.launch->z > 5.2f && t::dot(*output.launch, Wall.normal) > 3.3f,
              "pushing off during a two-blade slide turns the release into a backflip");
    }
}

void ceiling() {
    t::Climber climber;
    auto frame = approach();
    frame.grounded = false;
    auto& right = frame.hands[1];
    const t::Surface roof{{0,0,2.6f}, {0,0,-1}};
    right.base = {0,0,2.17f};
    right.tip = right.freeTip = roof.point;
    right.velocity = {0,0,.85f};
    right.impact = roof;
    climber.update(frame);
    right.grip = true;
    auto output = climber.update(frame);
    check(output.actions[1] == t::Action::Plant && output.anchors[1] && t::overhead(*output.anchors[1]),
          "a deliberate upward thrust can catch the underside");
    right.slideRequested = true;
    right.freeTip.y -= .18f;
    output = climber.update(frame);
    check(output.anchors[1] && output.bodyVelocity && output.bodyVelocity->y > 1.3f && !output.launch && !output.sliding[1],
          "overhead holds move along the ceiling and have neither a vertical jump nor a wall slide");
    right.grip = false;
    right.slideRequested = false;
    output = climber.update(frame);
    check(output.actions[1] == t::Action::PullOut && !output.bodyVelocity && !output.launch,
          "releasing the ceiling simply restores the native fall");
    right.grip = true;
    right.impact->normal = t::Up;
    check(!climber.update(frame).anchors[1], "a floor still cannot become a blade hold");
}

void feet() {
    constexpr t::Vector hip{0,.55f,1.2f};
    const t::Surface wall{{.16f,1,.53f}, Wall.normal};
    const t::Surface ledge{{.18f,.81f,.57f}, {0,0,1}};
    const t::Surface corner{{.20f,.98f,.60f}, {-1,0,0}};
    const t::Surface underside{{.16f,.81f,.62f}, {0,0,-1}};
    const std::array probes{wall, ledge, corner, underside};
    auto foot = t::findFootTarget(hip, { .16f,.895f,.565f}, Wall.normal, .86f, probes);
    check(foot && foot->soleNormal.y < -.65f && foot->soleNormal.z > .60f && foot->toe.z > .60f,
          "a forefoot braces the wall with a sloped sole");
    foot = t::findFootTarget(hip, {.18f,.81f,.634f}, Wall.normal, .86f, probes);
    check(foot && foot->soleNormal.z > .9f && foot->toe.y > .9f, "a ledge lets the sole rest on top");
    foot = t::findFootTarget(hip, {.095f,.98f,.635f}, Wall.normal, .86f, probes);
    check(foot && foot->soleNormal.x < -.65f, "the foot can bear against an adjacent face");
    const auto leg = t::fitLeg(hip, {0,.48f,.87f}, *foot, .44f, .42f);
    check(leg && std::abs(t::length(leg->knee-hip)-.44f) < .0001f
        && std::abs(t::length(leg->ankle-leg->knee)-.42f) < .0001f,
        "the knee reaches the selected foothold without stretching either bone");
    check(t::dot(leg->knee-hip, leg->ankle-leg->knee) > 0, "the braced knee stays below a right angle of flexion");
    check(!t::fitLeg(hip, {0,.48f,.87f}, *foot, .24f, .22f), "the solver rejects an unreachable foothold");
    check(!t::findFootTarget(hip, {0,1,.2f}, Wall.normal, .3f, probes), "unreachable contacts do not stretch the leg");
}

void alternatingFeet() {
    t::Footwork walk;
    const t::FootTarget left{{-.15f,.90f,.52f}, Wall.normal, t::Up};
    const t::FootTarget right{{.15f,.90f,.52f}, Wall.normal, t::Up};
    std::array<t::FootPlacement, 2> feet{{{{-.15f,.60f,1.20f}, .88f, left}, {{.15f,.60f,1.20f}, .88f, right}}};
    walk.walk(.02f, feet, Wall.normal);
    feet[0].candidate->ankle.z += .235f;
    const auto idle = walk.walk(.02f, feet, Wall.normal);
    check(t::length(idle[0]->ankle-left.ankle) < .001f, "probes cannot drag feet when the hips are still");
    for (auto& foot : feet) foot.hip.z += .26f;
    feet[1].candidate->ankle.z += .235f;
    const auto lifted = walk.walk(.105f, feet, Wall.normal);
    check(lifted[0]->ankle.y < left.ankle.y-.10f && lifted[0]->ankle.z > left.ankle.z
        && t::length(lifted[1]->ankle-right.ankle) < .001f, "the first foot lifts away, with the second planting");
    for (int i = 0; i < 4; ++i) walk.walk(.05f, feet, Wall.normal);
    const auto following = walk.walk(.085f, feet, Wall.normal);
    check(t::length(following[0]->ankle-feet[0].candidate->ankle) < .001f && following[1]->ankle.y < right.ankle.y-.01f,
          "the feet alternate and the landed foot stays on its new foothold");
}

void feetDuringAscent() {
    constexpr float reach = .86f;
    constexpr float dt = .016f;
    for (const float speed : {.8f, 1.7f, 2.8f}) {
        t::Footwork walk;
        const t::Vector movement{0,0,speed};
        std::array<bool, 2> stepped{};
        std::array<t::FootPlacement, 2> feet;
        for (int frame = 0; frame*dt*speed < 2.f; ++frame) {
            for (size_t side = 0; side < feet.size(); ++side) {
                auto& foot = feet[side];
                const float x = side ? .15f : -.15f;
                foot = {{x,.69f,1.2f+frame*dt*speed},reach,std::nullopt};
                if (frame % 5 != 4) {
                    const auto ahead = foot.hip+t::footLead(movement, Wall.normal);
                    foot.candidate = t::FootTarget{{x,.895f,ahead.z-.69f}, Wall.normal, t::Up};
                }
            }
            const auto targets = walk.walk(dt, feet, Wall.normal, movement);
            if (const auto moving = walk.movingFoot()) stepped[*moving] = true;
            for (size_t side = 0; side < feet.size(); ++side) {
                const auto hip = feet[side].hip;
                const auto target = targets[side] ? t::wallFootPose(hip, reach, Wall, *targets[side]) : std::nullopt;
                const auto final = target.value_or(t::looseWallFoot(hip, reach, Wall));
                check(final.ankle.z < hip.z-.13f && t::length(final.ankle-hip) < reach,
                      "the ankle stays under the hip and in reach throughout continuous ascent");
                const auto fit = t::fitLeg(hip, hip+t::Vector{0,0,-.2f}, final, .44f, .42f);
                check(fit && t::dot(fit->knee-hip, fit->ankle-fit->knee) > 0,
                      "the transfer stays within the knee flexion limit");
            }
        }
        check(stepped[0] && stepped[1], "both feet step throughout a sustained pull");
    }
}

void plantedAnkleDoesNotSlide() {
    constexpr float reach = .86f;
    const t::FootTarget planted{{0,.895f,1}, {0,-.722f,.692f}, {0,.692f,.722f}};
    const t::Vector hip{0,.65f,1.81f};
    const auto fit = t::wallFootPose(hip, reach, Wall, planted);
    check(fit && t::length(fit->ankle-planted.ankle) < .001f,
          "a reachable planted ankle stays fixed even near full extension");
    const auto stretched = t::wallFootPose(hip+t::Up*.15f, reach, Wall, planted);
    check(stretched && stretched->ankle.y < planted.ankle.y-.02f,
          "when extension runs out the ankle peels away instead of skating up the wall");
}

void ledgeMount() {
    constexpr t::Vector start{0,.61f,.40f};
    constexpr t::Vector ledge{0,1.44f,1.4f};
    constexpr float dt = .016f;
    t::LedgeMount mount;
    check(!mount.begin(start, {0,1.44f,2.2f}), "an out-of-reach top cannot start a mount");
    check(mount.begin(start, ledge) && mount.takeEvent() == t::MountEvent::Started, "the mount accepts a supported ledge");
    auto current = start;
    for (int frame = 0; frame < 120 && mount.active(); ++frame) {
        if (const auto command = mount.move(current, dt)) current = current+*command*dt;
        if (current.y > start.y+.03f && current.y < ledge.y-.09f)
            check(current.z > ledge.z+.075f, "the capsule rises clear of the edge before crossing it");
    }
    check(mount.takeEvent() == t::MountEvent::Finished && t::length(current-ledge) < .115f,
          "the capsule arrives over the ledge and settles onto it");
    check(mount.begin(start, ledge), "a second mount can start after landing");
    current = start;
    for (int frame = 0; frame < 120 && mount.active(); ++frame) {
        if (const auto command = mount.move(current, dt)) current = current+*command*dt;
        if (current.y > ledge.y-.20f) current.z = std::max(current.z, ledge.z+.07f);
    }
    check(mount.takeEvent() == t::MountEvent::Finished, "the real capsule clearance above the floor still completes the mount");
    check(mount.begin(start, ledge), "a third mount can start after landing with clearance");
    for (int i = 0; i < 20; ++i) mount.move(start, dt);
    check(!mount.active() && mount.takeEvent() == t::MountEvent::Blocked && !mount.move(start, dt),
          "a capsule stopped by native collision releases the movement command");
}

float runLunge(t::FinisherApproach& approach, t::Vector start, float dt, t::Vector& position, float& apex, float& top) {
    position = start;
    apex = start.z;
    top = 0;
    float time = 0;
    for (int i = 0; i < 200 && approach.phase == t::FinisherApproach::Moving; ++i) {
        if (const auto command = approach.tick(position, dt)) {
            top = std::max(top, t::length(*command));
            position = position+*command*dt;
            time += dt;
        }
        apex = std::max(apex, position.z);
    }
    return time;
}

void finisherApproach() {
    t::FinisherApproach approach;
    constexpr t::Vector start{0,0,1}, far{0,3.f,1}, near{0,.9f,1};
    constexpr float dt = .016f;
    t::Vector position{};
    float apex{}, top{};
    check(approach.begin(start, far), "eligible finisher starts an approach toward its stand-off point");
    const float farTime = runLunge(approach, start, dt, position, apex, top);
    check(approach.phase == t::FinisherApproach::Arrived && t::length(position-far) < .04f,
          "a 3 m lunge reaches its stand-off point");
    check(farTime > .36f && farTime < .52f, "a 3 m lunge decelerates into the strike band in under half a second");
    check(apex <= start.z+.01f, "the lunge stays horizontal, without a jump arc");
    check(top <= 14.01f, "the lunge never exceeds 14 m/s");
    t::FinisherApproach tinyDt;
    check(tinyDt.begin(start, near) && !tinyDt.tick(start, .0001f) && tinyDt.phase == t::FinisherApproach::Blocked,
          "a degenerate dilated dt cannot trigger a velocity spike");
    t::FinisherApproach shortLunge;
    check(shortLunge.begin(start, near), "a short catch-up lunge can start");
    const float nearTime = runLunge(shortLunge, start, dt, position, apex, top);
    check(shortLunge.phase == t::FinisherApproach::Arrived && nearTime >= .18f, "a short catch-up lunge lasts at least 0.18 s, never a blink");
    check(approach.begin(start, far), "an approach can be retried");
    float blockedTime = 0;
    for (int i = 0; i < 50 && approach.phase == t::FinisherApproach::Moving; ++i) { approach.tick(start, dt); blockedTime += dt; }
    check(approach.phase == t::FinisherApproach::Blocked && blockedTime <= .25f && !approach.tick(start, dt),
          "an obstructed lunge stops and reports its failure within 0.25 s");
}

void finisherAirAssist() {
    t::FinisherAirAssist assist;
    constexpr float dt = .01f;
    check(assist.begin({0,0,0},{0,1.8f,0}), "air assist arms for a two-metre jump");
    check(!assist.tick({0,0,0},dt), "the approach never drags a grounded player");
    float y = 0.f;
    for (int i = 1; i <= 60; ++i) {
        const float time = i*dt;
        const float z = std::max(0.f, 4.55f*time-8.f*time*time);
        if (const auto velocity = assist.tick({0,y,z},dt)) {
            check(velocity->y >= 0.f && velocity->y <= 6.21f && velocity->z == 0.f,
                  "air assist does not reverse the player or inject vertical velocity");
            y += velocity->y*dt;
        }
    }
    check(y > 1.6f && y <= 1.81f, "a vertical jump reaches the horizontal stand-off");
    check(!assist.tick({0,y,0},dt), "landing clears the air command");
    check(!assist.begin({0,0,0},{0,5.f,0}), "out-of-range jumps stay in manual movement");
    check(assist.begin({0,0,0},{0,1.8f,0}), "a new jump may start after landing");
    check(assist.tick({0,0,.1f},dt).has_value(), "the first airborne frame gets a command");
    for (int i = 0; i < 16; ++i) assist.tick({0,0,.15f}, dt);
    check(!assist.tick({0,0,.2f},dt), "wall collisions stop assistance without forcing the capsule");
}

void slopedWallLaunch() {
    t::GripMomentum grip;
    const t::Surface lean{Wall.point,{0,-.9682458f,-.25f}};
    for (int i = 0; i < 8; ++i) grip.record({0,.63f,-2.0f}, .016f);
    const auto impulse = grip.release(lean);
    check(impulse && impulse->z > 5.f && std::abs(impulse->y) < .001f,
          "an upward pull on a sloped wall carries no launch away from the wall");
    const auto next = t::launchVelocity(*impulse, .18f);
    check(next && std::abs(next->y) < .001f, "gravity does not add drift away from a sloped wall");
}
void bladeConstraint() {
    t::BladeConstraint hold;
    uint64_t now = 1000;
    check(!hold.apply({0, 1, 1}, now), "an inactive constraint leaves the wrist untouched");

    // Combo libre. Le mouvement latéral et l'orientation ne sont jamais ramenés à l'entrée.
    check(hold.configure(4, std::nullopt, {0, 1, 0}, .12f, now), "free drag accepted");
    check(hold.appliedDragPeak()<0.f,"no fictitious IK sample on command");
    const auto hand = hold.applyPose({0,0,1}, std::nullopt, now);
    const auto moving = hold.applyPose({.11f,.2f,1.08f}, t::BladeConstraint::Quat{0,0,.6f,.8f}, now+20);
    check(hand && moving && !moving->rotation && moving->position.x == .11f && moving->position.z == 1.08f
        && moving->position.y >= .117f && moving->position.y <= .13f, "drag only resists along the stroke");
    check(hold.appliedDragPeak()>.08f,"actual axial peak in hook");
    const auto jitter = hold.apply({.11f,.199f,1.08f}, now+40);
    check(jitter && jitter->y<.16f, "one millimeter of hand tracking jitter cannot release the brake");
    hold.configure(4, std::nullopt, {0,1,0}, .12f, now+70);
    const auto pressure = hold.apply({.11f,.2f,1.08f}, now+80);
    check(pressure && pressure->y<.13f, "entry pressure lasts through the first pulse");
    const auto yielding = hold.apply({.11f,.2f,1.08f}, now+115);
    const auto still = hold.apply({.11f,.2f,1.08f}, now+150);
    check(pressure && yielding && still && yielding->y > pressure->y && yielding->y < still->y
        && still->y>.175f && still->y<.195f, "a held stroke yields progressively at the second pulse");
    const auto retreat = hold.apply({.04f,.12f,1.f}, now+165);
    check(retreat && retreat->y<=still->y && retreat->y>.155f && retreat->x == .04f, "a reversal takes up the accumulated lag without kicking the wrist forward");
    check(!hold.apply({.04f,.12f,1.f}, now+196), "lost frames cancel free drag without steering");
    hold.clear(now+197);
    // Le frein reste perceptible lors d'un geste lent à différentes cadences.
    for (const int stepMs : {10,20,25}) {
        hold.clear(now);
        for (int j=0; j<=300; j+=stepMs) {
            hold.configure(4, std::nullopt, {0,1,0}, .12f, now+j);
            const auto pose=hold.apply({.03f, .0005f*j,1},now+j);
            if (j==300) check(pose && pose->y>.125f && pose->y<.15f
                && hold.appliedDragPeak()>=.04f,"a slow stroke catches then breaks through");
        }
        for (int j=stepMs; j<=300; j+=stepMs) {
            hold.configure(4, std::nullopt, {0,1,0}, .12f, now+300+j);
            const auto pose=hold.apply({.03f,.15f-.0006f*j,1},now+300+j);
            if (j==100) check(pose && pose->y>.124f && pose->y<.14f,"a deep contact catches at the start of withdrawal");
            if (j==300) check(pose && pose->y>-.015f && pose->y<-.008f,"withdrawal gives way after the catch");
        }
        hold.configure(0, std::nullopt, {0,1,0}, .12f, now+610);
        const auto free=hold.apply({.25f,0.f,.85f},now+625);
        check(free && free->x==.25f && free->z==.85f && free->y>0.f && free->y<.065f,
              "only the axial offset eases out");
        check(!hold.apply({.25f,0.f,.85f},now+670),"no residual drag after release");
    }

    check(hold.configure(4,t::Vector{0,0,1},{0,1,0},.2f,now), "reversal during catch");
    const auto caught=hold.apply({0,.1f,1},now+10);
    const auto reversed=hold.apply({0,.08f,1},now+75);
    check(caught && reversed && reversed->y<=caught->y+.0001f,"no kick forward during withdrawal");
    hold.clear(now+80);
    check(hold.configure(4,t::Vector{0,0,1},{0,1,0},.2f,now), "light contact");
    for (int j=0;j<=110;j+=10) {
        const auto light=hold.apply({0,.025f,1},now+j);
        check(light && light->y>=0 && light->y<.006f,"light contact cannot break through by time alone");
    }
    hold.clear(now+110);
    check(t::BladeConstraint::dragLimit(.85f) == .082f
        && t::BladeConstraint::dragLimit(.95f) < .06f
        && t::BladeConstraint::dragLimit(.95f) > .05f, "wrist lag fades with arm extension");
    hold.configure(4, t::Vector{0,0,1}, {0,1,0}, .12f, now);
    const auto extended = hold.applyPose({0,.08f,1},std::nullopt,now+17,.56f/.565f);
    check(extended && std::abs(extended->position.y - .045f) < .0001f && !extended->rotation,
          "near full arm extension limits lag to 35 mm without turning the wrist");
    hold.clear(now+25);
    // Mouvement rapide déjà achevé au premier passage de l'IK après le contact.
    check(hold.configure(4, t::Vector{0,0,1}, {0,1,0}, .12f, now), "stroke sample accepted");
    auto stop = hold.apply({0,.08f,1},now+17);
    check(stop && stop->y<.04f && stop->y>=.005f,"entry uses the previous wrist sample exactly once");
    for (int j=2; j<=24; ++j) {
        hold.configure(4, std::nullopt, {0,1,0}, .12f, now+17*j);
        stop=hold.apply({.1f,.08f,1},now+17*j);
        check(stop && stop->x==.1f && stop->y<=.08f, "a held hand has no lateral drift or overshoot");
    }
    check(stop->y>.076f, "drag relaxes when resting inside");
    hold.clear(now+430);


    // FleshPin : capture auto sans saut, verrouille l'axe latéral ET l'orientation, glisse dans le canal, libère en douceur.
    check(hold.configure(t::BladeConstraint::FleshPin, std::nullopt, {0, 1, 0}, .35f, now),
          "flesh pin configures with auto-capture");
    const t::BladeConstraint::Quat entryRot{0.f, 0.f, 0.f, 1.f};
    const auto start = hold.applyPose({0, 1.0f, 1.2f}, entryRot, now);
    check(start && t::length(start->position - t::Vector{0, 1.0f, 1.2f}) < 1e-5f
        && start->rotation && std::abs((*start->rotation)[3] - 1.f) < 1e-4f,
          "flesh pin starts at the exact current wrist and orientation with zero jump");
    const auto pushed = hold.applyPose({0, 1.30f, 1.2f}, entryRot, now + 30);
    const auto deepPush = hold.applyPose({0, 1.74f, 1.2f}, entryRot, now + 45);
    check(pushed && pushed->position.y > 1.18f && pushed->position.y < 1.195f
        && deepPush && deepPush->position.y > 1.35f && deepPush->position.y <= 1.361f,
          "flesh pin gives realistic axial flesh resistance (0.62x) up to hilt guard (36 cm) without passing freely");
    const auto pulled = hold.applyPose({0, .80f, 1.2f}, entryRot, now + 60);
    check(pulled && pulled->position.y > .89f && pulled->position.y < .92f,
          "flesh pin gives axial resistance during withdrawal along the entry channel");
    const float twist60Sin = std::sin(30.f * 3.14159265f / 180.f);
    const float twist60Cos = std::cos(30.f * 3.14159265f / 180.f);
    const t::BladeConstraint::Quat rawTwist60{0.f, 0.f, twist60Sin, twist60Cos};
    const auto sidePull = hold.applyPose({.20f, 1.0f, 1.2f}, rawTwist60, now + 90);
    const float flexAngle = sidePull && sidePull->rotation
        ? 2.f * std::atan2(std::sqrt((*sidePull->rotation)[0] * (*sidePull->rotation)[0]
                                     + (*sidePull->rotation)[1] * (*sidePull->rotation)[1]
                                     + (*sidePull->rotation)[2] * (*sidePull->rotation)[2]),
                           std::abs((*sidePull->rotation)[3]))
        : 99.f;
    check(sidePull && sidePull->position.x > .003f && sidePull->position.x <= .0045f
        && flexAngle <= t::BladeConstraint::MaxFleshFlexRad + .005f,
          "flesh pin locks lateral position (<=4mm) and orientation (<=2.0deg) so the blade cannot swing out the side");
    hold.clear(now + 100);
    const auto midRelease = hold.applyPose({.20f, 1.0f, 1.2f}, rawTwist60, now + 120);
    check(midRelease && midRelease->position.x > sidePull->position.x && midRelease->position.x < .20f
        && midRelease->rotation,
          "clearing blends both position and rotation smoothly back to the controller");
    check(!hold.applyPose({.20f, 1.0f, 1.2f}, rawTwist60, now + 160), "release blend finishes within 45 ms");

    // ImpactDrag : frein bref puis retour complet avant expiration.
    check(hold.configure(t::BladeConstraint::ImpactDrag, std::nullopt, {1, 0, 0}, .08f, now + 200),
          "impact drag configures");
    check(hold.apply({0, 0, 1}, now + 200).has_value(), "impact drag captures anchor");
    const auto early = hold.apply({.15f, 0, 1}, now + 210);
    const auto late = hold.apply({.15f, 0, 1}, now + 265);
    check(early && late && early->x < .04f && late->x > .10f && late->x < .15f,
          "impact drag bites on contact then yields through the swing");
    check(!hold.apply({.15f, 0, 1}, now + 340), "impact drag expires cleanly");

    // WallStop : bloque la pénétration dans le mur, laisse glisser et reculer librement.
    check(hold.configure(t::BladeConstraint::WallStop, t::Vector{0, 1.0f, 1.2f}, {0, -1, 0}, .16f, now + 400),
          "wall stop configures with surface plane and outward normal");
    const auto intoWall = hold.apply({.12f, 1.18f, 1.25f}, now + 410);
    check(intoWall && std::abs(intoWall->y - 1.0f) < 1e-4f && std::abs(intoWall->x - .12f) < 1e-4f,
          "wall stop clamps depth to the wall plane while preserving parallel slide");
    check(!hold.apply({.12f, .95f, 1.25f}, now + 420),
          "pulling off the wall releases immediately with zero stickiness");
    check(!hold.apply({0, 1.60f, 1.25f}, now + 430),
          "pushing past safety limit releases instead of stretching the arm");

    // Penetration 1-DOF stick-slip (style Immersive Weapon Penetration VR) :
    const uint64_t p0 = now + 1000;
    check(hold.configurePenetration({0.f, 1.00f, 1.20f}, {0.f, 1.f, 0.f}, .06f, .78f, .50f, .35f, p0),
          "penetration rail configures cleanly");
    const auto pStart = hold.applyPose({0.f, 1.06f, 1.20f}, entryRot, p0);
    check(pStart && std::abs(pStart->position.y - 1.06f) < 1e-4f && hold.penetrationTelemetry(p0).active,
          "penetration starts at exact entry wrist depth with zero jump");
    // Zone STICK : petit tremblement (+/- 1,5 cm) ne deplace pas la lame.
    const auto pTremor = hold.applyPose({.08f, 1.075f, 1.20f}, rawTwist60, p0 + 20);
    const auto tTremor = hold.penetrationTelemetry(p0 + 20);
    check(pTremor && std::abs(tTremor.depth - .06f) < 1e-4f
        && pTremor->position.x <= .0035f && std::abs(tTremor.tension - .015f) < .002f,
          "stick zone holds depth fixed against small tremors and locks lateral pry <= 3 mm");
    // Zone SLIP en entree : poussee franche enfonce la lame de maniere visqueuse jusqu'a la garde (50 cm).
    std::optional<t::BladeConstraint::Pose> pDeep;
    for (int i = 1; i <= 35; ++i) {
        const uint64_t ti = p0 + 20 + static_cast<uint64_t>(i * 12);
        if (i == 18) {
            hold.configurePenetration({0.f, 1.00f, 1.20f}, {0.f, 1.f, 0.f}, .06f, .78f, .50f, .35f, ti);
        }
        pDeep = hold.applyPose({0.f, 1.65f, 1.20f}, entryRot, ti);
    }
    const auto tDeep = hold.penetrationTelemetry(p0 + 440);
    check(pDeep && tDeep.active && tDeep.depth > .44f && tDeep.depth <= .501f && pDeep->position.y <= 1.505f,
          "committed thrust slides smoothly up to the hilt guard stop without overshooting");
    // Deplacement de l'os cible : rafraichir anchor sans reinitialiser penDepth.
    check(hold.configurePenetration({.05f, 1.02f, 1.20f}, {0.f, 1.f, 0.f}, .03f, .78f, .50f, .35f, p0 + 450),
          "updating bone anchor keeps active penetration rail");
    const auto pBone = hold.applyPose({.05f, 1.50f, 1.20f}, entryRot, p0 + 460);
    check(pBone && std::abs(pBone->position.x - .05f) < .002f && hold.penetrationTelemetry(p0 + 460).depth > .44f,
          "moving target bone shifts blade cleanly without resetting lodged depth");
    // Zone STICK au retrait : traction legere (-2,5 cm) ne suffit pas a arracher la lame.
    const float beforePull = hold.penetrationTelemetry(p0 + 460).depth;
    const auto pLightPull = hold.applyPose({.05f, 1.02f + beforePull - .025f, 1.20f}, entryRot, p0 + 475);
    check(pLightPull && std::abs(hold.penetrationTelemetry(p0 + 475).depth - beforePull) < 1e-4f,
          "pull-out stick threshold resists gentle tug");
    // Traction franche jusqu'a l'extraction complete ("pop" hors de la plaie).
    std::optional<t::BladeConstraint::Pose> pOut;
    uint64_t pullT = p0 + 480;
    for (int i = 1; i <= 50; ++i) {
        pullT += 12;
        pOut = hold.applyPose({.05f, .88f, 1.20f}, entryRot, pullT);
        if (!hold.penetrationTelemetry(pullT).active) break;
    }
    check(!hold.penetrationTelemetry(pullT).active, "committed pull cleanly extracts the blade");
    // Arrachement lateral d'urgence (> 34 cm) libere proprement.
    check(hold.configurePenetration({0.f, 1.00f, 1.20f}, {0.f, 1.f, 0.f}, .10f, .78f, .50f, .35f, pullT + 100),
          "penetration re-arms cleanly after extraction");
    check(hold.applyPose({0.f, 1.10f, 1.20f}, entryRot, pullT + 100).has_value(), "re-armed rail active");
    check(!hold.applyPose({.40f, 1.10f, 1.20f}, entryRot, pullT + 115).has_value()
        && !hold.penetrationTelemetry(pullT + 115).active,
          "excessive sideways yank releases cleanly");
    // Mode relatif (capture native dans VRIK_ApplyHandStop) : ZERO saut a l'entree + suivi boneShift relatif.
    const uint64_t r0 = pullT + 300;
    check(hold.configurePenetration({0.f, 0.f, 0.f}, {0.f, 1.f, 0.f}, .05f, .78f, .42f, .35f, r0, true),
          "relative penetration rail configures cleanly");
    const auto rEntry = hold.applyPose({2.35f, -4.12f, 1.28f}, entryRot, r0);
    check(rEntry && std::abs(rEntry->position.x - 2.35f) < 1e-4f
        && std::abs(rEntry->position.y - (-4.12f)) < 1e-4f
        && std::abs(rEntry->position.z - 1.28f) < 1e-4f,
          "relative mode captures exact VRIK wrist pose at entry with 0.0 mm jump");
    check(hold.configurePenetration({.04f, .02f, -.01f}, {0.f, 1.f, 0.f}, .05f, .78f, .42f, .35f, r0 + 16, true),
          "relative bone shift refreshes rail without resetting anchor");
    const auto rShift = hold.applyPose({2.39f, -4.10f, 1.27f}, entryRot, r0 + 16);
    check(rShift && std::abs(rShift->position.x - 2.39f) < .001f
        && std::abs(rShift->position.y - (-4.10f)) < .001f
        && std::abs(rShift->position.z - 1.27f) < .001f,
          "relative bone shift translates the rail exactly with the target bone");
    hold.clear(r0 + 30);

    // 17a : une lame de 82 cm s'enfonce jusqu'a la garde (la 16d cassait a 65-76 cm de profondeur).
    const uint64_t g0 = r0 + 1000;
    check(hold.configurePenetration({}, {0.f, 1.f, 0.f}, .05f, .78f, .82f, .35f, g0, true), "full blade rail configures");
    check(hold.applyPose({0.f, .05f, 1.2f}, entryRot, g0).has_value(), "full blade rail captures its anchor");
    std::optional<t::BladeConstraint::Pose> gPose;
    uint64_t gt = g0;
    for (int i = 1; i <= 90; ++i) {
        gt += 12;
        hold.configurePenetration({}, {0.f, 1.f, 0.f}, .05f, .78f, .82f, .35f, gt, true);
        gPose = hold.applyPose({0.f, std::min(.95f, .05f + .014f * i), 1.2f}, entryRot, gt);
    }
    const auto gDeep = hold.penetrationTelemetry(gt);
    check(gPose && gDeep.active && gDeep.depth > .81f && gDeep.depth <= .821f && std::abs(gPose->position.y - .82f) < .01f,
          "a committed push drives the whole blade in and stops at the guard");
    // Pousser encore contre la garde ne relache pas la lame.
    check(hold.applyPose({0.f, 1.20f, 1.2f}, entryRot, gt + 12).has_value() && hold.penetrationTelemetry(gt + 12).active,
          "leaning on the guard keeps the blade lodged");
    // Lame plantee jusqu'a la garde : l'arrachement lateral demande plus d'ecart.
    check(hold.applyPose({.45f, .84f, 1.2f}, entryRot, gt + 24).has_value(), "a deeply lodged blade resists a 45 cm side pull");
    // Corps porte sur plusieurs metres : l'ancre suit le deplacement complet de l'os.
    check(hold.configurePenetration({2.4f, 1.6f, 0.f}, {0.f, 1.f, 0.f}, .05f, .78f, .82f, .35f, gt + 36, true),
          "carried body refreshes the rail");
    const auto carried = hold.applyPose({2.4f, 1.6f + .84f, 1.2f}, entryRot, gt + 36);
    check(carried && std::abs(carried->position.x - 2.4f) < .01f && hold.penetrationTelemetry(gt + 36).active,
          "the rail follows a carried body over several metres");
    // Motifs de fin distincts : arrachement lateral, rail expire, sortie reelle.
    check(!hold.applyPose({3.1f, 1.6f + .84f, 1.2f}, entryRot, gt + 48).has_value()
        && hold.penetrationTelemetry(gt + 48).end == t::BladeConstraint::EndLateral, "side yank reports a lateral break");
    const uint64_t e0 = gt + 1000;
    hold.configurePenetration({}, {0.f, 1.f, 0.f}, .10f, .78f, .82f, .20f, e0, true);
    check(hold.applyPose({0.f, .10f, 1.2f}, entryRot, e0).has_value(), "expiring rail starts");
    check(!hold.penetrationTelemetry(e0 + 400).active
        && hold.penetrationTelemetry(e0 + 400).end == t::BladeConstraint::EndExpired, "an unrefreshed rail reports expiry");
    hold.clear(e0 + 410);
    const uint64_t x0 = e0 + 1000;
    hold.configurePenetration({}, {0.f, 1.f, 0.f}, .10f, .78f, .82f, .80f, x0, true);
    hold.applyPose({0.f, .10f, 1.2f}, entryRot, x0);
    for (int i = 1; i <= 40; ++i) hold.applyPose({0.f, -.12f, 1.2f}, entryRot, x0 + static_cast<uint64_t>(i * 12));
    check(!hold.penetrationTelemetry(x0 + 480).active
        && hold.penetrationTelemetry(x0 + 480).end == t::BladeConstraint::EndExtracted, "a real pull reports extraction");
    hold.clear(x0 + 500);

    // 18a : le sol ou le mur derriere le corps arrete la pointe, meme sous un bras (8 cm).
    uint64_t w = x0 + 2000;
    const auto rail = [&](float maxDepth, uint64_t at) {
        return hold.configurePenetration({}, {0.f, 1.f, 0.f}, .05f, .78f, maxDepth, .35f, at, true);
    };
    check(rail(.08f, w) && hold.applyPose({0.f, .05f, 1.2f}, entryRot, w).has_value(), "shallow stop configures");
    for (int i = 1; i <= 60; ++i) {
        w += 12;
        rail(.08f, w);
        hold.applyPose({0.f, .05f + .006f * static_cast<float>(i), 1.2f}, entryRot, w);
    }
    check(hold.penetrationTelemetry(w).active && std::abs(hold.penetrationTelemetry(w).depth - .08f) < .003f,
          "blade stops on the floor behind a thin limb");
    hold.clear(w);
    // Corps pousse contre un mur : la butee avance vers la garde, la lame recule avec elle.
    w += 1000;
    rail(.60f, w);
    hold.applyPose({0.f, .05f, 1.2f}, entryRot, w);
    for (int i = 1; i <= 60; ++i) { w += 12; rail(.60f, w); hold.applyPose({0.f, .55f, 1.2f}, entryRot, w); }
    check(hold.penetrationTelemetry(w).depth > .40f, "deep before the wall gets close");
    float previous = hold.penetrationTelemetry(w).depth, largest = 0.f;
    for (int i = 1; i <= 40; ++i) {
        w += 12;
        rail(.25f, w);
        hold.applyPose({0.f, .55f, 1.2f}, entryRot, w);
        largest = std::max(largest, previous - hold.penetrationTelemetry(w).depth);
        previous = hold.penetrationTelemetry(w).depth;
    }
    check(std::abs(previous - .25f) < .004f && largest < .10f, "blade eases back to a closer wall without a jump");
    // Torsion du poignet autour de la lame, horloge comprise par pas de 15 ms.
    const auto rolled = [](float degrees) {
        const float h = degrees * 3.14159265f / 360.f;
        return t::BladeConstraint::Quat{0.f, std::sin(h), 0.f, std::cos(h)};
    };
    hold.clear(w);
    w += 1000;
    rail(.60f, w);
    hold.applyPose({0.f, .05f, 1.2f}, rolled(0.f), w);
    const auto locked = hold.applyPose({0.f, .05f, 1.2f}, rolled(20.f), w + 15);
    check(locked && locked->rotation && std::abs((*locked->rotation)[1]) < .03f, "a small wrist roll keeps the blade locked");
    const auto turned = hold.applyPose({0.f, .05f, 1.2f}, rolled(75.f), w + 30);
    check(std::abs(hold.penetrationTelemetry(w + 30).twist - 1.309f) < .01f && turned && turned->rotation
        && (*turned->rotation)[1] > .12f && (*turned->rotation)[1] < .20f, "a real twist is measured and partly visible");
    // 19a : la poussee de la main est mesuree depuis l'entree, que le corps ait deja suivi ou non.
    const auto follow = [&](t::Vector shift, uint64_t at) {
        return hold.configurePenetration(shift, {0.f, 1.f, 0.f}, .05f, .78f, .60f, .35f, at, true);
    };
    const auto pushAside = [&](bool body) {
        hold.clear(w);
        w += 1000;
        follow({}, w);
        hold.applyPose({0.f, .05f, 1.2f}, entryRot, w);
        std::optional<t::BladeConstraint::Pose> pose;
        for (int i = 1; i <= 60; ++i) {
            w += 15;
            const float x = .004f * static_cast<float>(i);
            follow({body ? x : 0.f, 0.f, 0.f}, w);
            pose = hold.applyPose({x, .05f, 1.2f}, entryRot, w);
        }
        return pose;
    };
    const auto stiff = pushAside(false);
    const auto stiffPull = hold.penetrationTelemetry(w).pull;
    const auto soft = pushAside(true);
    const auto softPull = hold.penetrationTelemetry(w).pull;
    check(std::abs(stiffPull.x - .24f) < 1e-3f && t::length(stiffPull - softPull) < 1e-3f,
          "hand push does not depend on a body that already followed");
    check(stiff && soft && stiff->position.x < .01f && std::abs(soft->position.x - .24f) < 1e-3f,
          "the held hand reaches the real one once the body follows");
    for (int i = 1; i <= 60; ++i) {
        w += 15;
        const float x = .24f + .004f * static_cast<float>(i);
        follow({x - .10f, 0.f, 0.f}, w);
        hold.applyPose({x, .05f, 1.2f}, entryRot, w);
    }
    check(hold.penetrationTelemetry(w).active, "a body that bends keeps the blade in on a slow 48 cm push");
    // Le corps suit au plus a 1,3 m/s : un geste vif le depasse et arrache la lame, au meme seuil qu'un corps raide.
    const auto tear = [&](float metersPerSecond, float body) {
        hold.clear(w);
        w += 1000;
        follow({}, w);
        hold.applyPose({0.f, .05f, 1.2f}, entryRot, w);
        for (int i = 1; i <= 40; ++i) { w += 15; follow({}, w); hold.applyPose({0.f, .35f, 1.2f}, entryRot, w); }
        for (int i = 1; i <= 14 && hold.penetrationTelemetry(w).active; ++i) {
            w += 15;
            const float t = .015f * static_cast<float>(i);
            follow({body * t, 0.f, 0.f}, w);
            hold.applyPose({metersPerSecond * t, .35f, 1.2f}, entryRot, w);
        }
    };
    tear(3.f, 3.f);
    check(hold.penetrationTelemetry(w).active, "a body carried as fast as the hand is not torn");
    tear(1.5f, 1.3f);
    check(hold.penetrationTelemetry(w).active, "a steady push bends without tearing");
    tear(3.f, 1.3f);
    check(!hold.penetrationTelemetry(w).active
        && hold.penetrationTelemetry(w).end == t::BladeConstraint::EndRip, "a fast pull still rips past a following body");
    // Arrachage lateral vif, saut de suivi ignore, glissement lent ignore.
    const auto sideways = [&](float metersPerSecond, int frames) {
        hold.clear(w);
        w += 2000;
        rail(.60f, w);
        hold.applyPose({0.f, .05f, 1.2f}, entryRot, w);
        for (int i = 1; i <= 40; ++i) { w += 15; rail(.60f, w); hold.applyPose({0.f, .35f, 1.2f}, entryRot, w); }
        for (int i = 1; i <= frames && hold.penetrationTelemetry(w).active; ++i) {
            w += 15;
            rail(.60f, w);
            hold.applyPose({metersPerSecond * .015f * static_cast<float>(i), .35f, 1.2f}, entryRot, w);
        }
    };
    sideways(3.5f, 12);
    check(!hold.penetrationTelemetry(w).active && hold.penetrationTelemetry(w).end == t::BladeConstraint::EndRip,
          "a fast sideways tear reports a rip");
    sideways(1.f, 18);
    check(hold.penetrationTelemetry(w).active, "a slow sideways drift keeps the blade planted");
    sideways(0.f, 4);
    hold.applyPose({.30f, .35f, 1.2f}, entryRot, w + 15);
    hold.applyPose({.30f, .35f, 1.2f}, entryRot, w + 45);
    hold.applyPose({.30f, .35f, 1.2f}, entryRot, w + 80);
    check(hold.penetrationTelemetry(w + 80).active, "an instant turn is not a rip");
    hold.clear(w + 100);
}

void physxProbe() {
    pco::physx::ProbeState state;
    const int fakeSceneA = 1;
    const int fakeSceneB = 2;
    check(!state.isEnabled(), "physx probe starts disabled by default");
    state.recordSimulate(&fakeSceneA, .016f, true, 10.f, -20.f, 5.f);
    state.recordFetch(true);
    auto snap = state.read();
    check(snap.simSteps == 0 && snap.fetchSteps == 0 && !snap.worldSceneValid && !snap.enabled,
          "when disabled, probe records zero steps and passes straight through");

    state.setEnabled(true);
    state.recordSimulate(&fakeSceneA, .0111f, true, 128.f, -256.f, 16.f);
    state.recordFetch(true);
    state.recordSimulate(&fakeSceneA, .0111f, false, 0.f, 0.f, 0.f);
    state.recordFetch(false);
    snap = state.read();
    check(snap.enabled && snap.simSteps == 2 && snap.fetchSteps == 1 && snap.worldSceneValid
        && snap.worldSceneChanges == 1
        && std::abs(snap.originX - 128.f) < 1e-4f && std::abs(snap.originY + 256.f) < 1e-4f
        && std::abs(snap.originZ - 16.f) < 1e-4f && std::abs(snap.lastDt - .0111f) < 1e-5f,
          "enabled probe counts simulate/fetch steps and snapshots world origin");

    state.recordSimulate(&fakeSceneB, .0125f, true, 512.f, 64.f, 0.f);
    snap = state.read();
    check(snap.worldSceneChanges == 2 && std::abs(snap.originX - 512.f) < 1e-4f,
          "switching world scene increments change counter and updates origin");

    state.setEnabled(false);
    state.recordSimulate(&fakeSceneB, .0111f, true, 999.f, 999.f, 999.f);
    state.recordFetch(true);
    snap = state.read();
    check(!snap.enabled && snap.simSteps == 3 && snap.fetchSteps == 1 && std::abs(snap.originX - 512.f) < 1e-4f,
          "disabling probe at runtime stops recording immediately");

    // Vérification synthétique de la preuve vtable PhysX 3.4.2.0.
    std::vector<uint8_t> fakeDll(pco::physx::PhysXLayout::MinImageSize, 0);
    const auto base = reinterpret_cast<uintptr_t>(fakeDll.data());
    check(!pco::physx::verifyVtableSlots(base, fakeDll.size()),
          "zeroed fake DLL fails PhysX vtable check");
    for (const auto& slot : pco::physx::CoreSlots) {
        *reinterpret_cast<uintptr_t*>(base + slot.tableRva + slot.slot * sizeof(uintptr_t)) = base + slot.fnRva;
    }
    check(pco::physx::verifyVtableSlots(base, fakeDll.size()),
          "matching PhysX 3.4.2.0 vtable slots pass verification");
    *reinterpret_cast<uintptr_t*>(base + pco::physx::PhysXLayout::SceneTableRva
        + pco::physx::PhysXLayout::SlotSimulate * sizeof(uintptr_t)) = base + 0x1234;
    check(!pco::physx::verifyVtableSlots(base, fakeDll.size()),
          "tampered simulate vtable slot is rejected");
}

void physxBladeMath() {
    using namespace pco::physx;
    // 1. Géométrie locale d'une lame Mantis (40 cm, poignet pivoté de 90 deg autour de Z).
    const Vec3 wrist{1.f, 2.f, 1.2f};
    const Quat rot90Z = qfromAxisAngle({0.f, 0.f, 1.f}, 1.5707963f);
    const Vec3 base{1.f, 2.05f, 1.2f};
    const Vec3 tip{1.f, 2.45f, 1.2f}; // +Y monde = +X local après rotation 90° Z
    const auto spec = computeBladeShapeSpec(wrist, rot90Z, base, tip);
    check(spec.valid && std::abs(spec.halfExtents[0] - .165f) < .005f
        && spec.localPose.p.x > .25f && std::abs(spec.localPose.p.y) < .01f,
          "blade shape spec trims 7 cm clear of palm and transforms into wrist local frame");

    // 1b. Profil composé 6 boîtes exact acier + cœur anti-tunneling sur avant/pointe + symétrie G/D + immunité flexion poignet.
    for (const int side : {0, 1}) {
        for (const float length : {.12f, .155f, .179f, .211f, .45f, .854f, 1.20f}) {
            const auto katana = buildKatanaCompoundSpec(side, length);
            const float sign = side == 0 ? 1.f : -1.f;
            float edge = -.235f * katana.scale;
            check(katana.valid && katana.katana, "katana profile selected");
            for (const auto& box : katana.boxes) {
                check(std::abs(sign*box.center.x - box.half[0] - edge) < .00001f
                    && box.half[1] > .0f && box.half[2] > .0f, "katana contiguous positive boxes");
                edge = sign*box.center.x + box.half[0];
            }
            check(std::abs(edge - .408f * katana.scale) < .00001f, "katana tip agrees with physics rail");
        }
    }
    check(!buildKatanaCompoundSpec(2, .85f).valid && !buildKatanaCompoundSpec(1, .05f).valid
        && !buildKatanaCompoundSpec(0, 1.21f).valid, "reject malformed katana rig");
    const auto compL = buildMantisCompoundSpec(0, 1.f);
    const auto compR = buildMantisCompoundSpec(1, 1.f);
    check(compL.valid && compR.valid && BladeSegmentCount == 6
        && std::abs(compL.boxes[5].half[1] - .0040f) < 1e-5f
        && std::abs(compL.boxes[5].half[2] - .0075f) < 1e-5f
        && std::abs(compL.boxes[5].center.x + compR.boxes[5].center.x) < 1e-5f
        && std::abs(compL.boxes[0].center.z + compR.boxes[0].center.z) < 1e-5f,
          "6-segment anti-tunneling compound blade profile mirrors left/right with 8x15mm tip");

    // Flexion du poignet de 40° autour de l'axe latéral X (avant-bras fixe le long de +Y) -> blade03 reste immobile !
    const Vec3 shoulder{0.f, -.18f, 1.24f};
    const Vec3 elbow{0.f, 0.f, 1.0f};
    const Vec3 rawWrist{0.f, .28f, 1.0f};
    const Quat neutralHand{0.f, 0.f, 0.f, 1.f};
    const Vec3 blade3PosRef = rawWrist + Blade3MountOffsetNominal[0];
    const Quat blade3RotRef = Blade3MountRot[0];
    ForearmBladeRig rig{};
    check(calibrateForearmBladeRig(0, shoulder, elbow, rawWrist, neutralHand, blade3PosRef, blade3RotRef, 1.f, rig)
        && rig.hasShoulder && len3(reconstructRawElbow(rig, rawWrist) - elbow) < 1e-4f,
          "forearm rig calibrates cleanly from live FK blade03 pose and reconstructs raw elbow from shoulder");
    const Quat wristFlex40 = qfromAxisAngle({1.f, 0.f, 0.f}, 40.f * 3.14159265f / 180.f);
    Vec3 flexedB3Pos{};
    Quat flexedB3Rot{}, flexedMount{};
    check(computeRawBlade3Model(0, rig, rawWrist, wristFlex40, flexedB3Pos, flexedB3Rot, flexedMount)
        && len3(flexedB3Pos - blade3PosRef) < 1e-4f
        && qAngleRad(qmul(flexedB3Rot, qconj(blade3RotRef))) < 1e-3f,
          "40 deg wrist flexion does not shift or rotate the forearm-mounted PhysX blade");

    // Inversion exacte solvedBlade3 -> wristModel : un décalage de 6 cm ramène exactement le poignet de 6 cm,
    // et un tangage pur (autour de X, perpendiculaire à l'avant-bras) ne tord PAS l'orientation du poignet.
    Vec3 solvedWrist{};
    Quat solvedHandRot{};
    const Quat pitch15 = qfromAxisAngle({1.f, 0.f, 0.f}, 15.f * 3.14159265f / 180.f);
    check(computeWristFromBlade3Model(0, rig, flexedB3Pos + Vec3{0.f, -.06f, 0.f}, qmul(pitch15, flexedB3Rot),
                                      flexedMount, wristFlex40, solvedWrist, solvedHandRot, false)
        && qAngleRad(qmul(solvedHandRot, qconj(wristFlex40))) < 1e-3f,
          "roll-only mode ignores blade pitch torque when swingWeight=0");
    check(computeWristFromBlade3Model(0, rig, flexedB3Pos + Vec3{0.f, -.06f, 0.f}, qmul(pitch15, flexedB3Rot),
                                      flexedMount, wristFlex40, solvedWrist, solvedHandRot, false, .80f)
        && std::abs(qAngleRad(qmul(solvedHandRot, qconj(wristFlex40))) - 12.f * 3.14159265f / 180.f) < .015f,
          "wall swingWeight=0.80 propagates forearm tilt so VRIK keeps the drawn blade out of the wall");
    check(computeWristFromBlade3Model(0, rig, flexedB3Pos + Vec3{0.f, -.06f, 0.f}, qmul(pitch15, flexedB3Rot),
                                      flexedMount, wristFlex40, solvedWrist, solvedHandRot, true)
        && std::abs(qAngleRad(qmul(solvedHandRot, qconj(wristFlex40))) - 15.f * 3.14159265f / 180.f) < .01f,
          "impale mode propagates full blade orientation into wrist so VRIK arm stays aligned with the wound channel");
    check(computeWristFromBlade3Model(0, rig, flexedB3Pos + Vec3{0.f, -.06f, 0.f}, flexedB3Rot,
                                      flexedMount, wristFlex40, solvedWrist, solvedHandRot)
        && len3(solvedWrist - (rawWrist + Vec3{0.f, -.06f, 0.f})) < 1e-4f,
          "solved blade3 contact pose maps back to exact VRIK wrist shift");

    // 2. Recensement dynamique : exclut joueur, véhicules lourds, contrôleurs, bits 62-63 et PhysHands.
    BladeCensus census;
    census.noteForeignShape({0u, 1u << 0, 0xFFu, 0u}); // PhysHands ou autre acteur sur bit 32
    census.noteForeignShape({0u, 1u << 29, 0xFFu, 0u}); // PhysHands sur bit 61
    // Monde statique (groupe bit 2)
    for (int i = 0; i < 12; ++i) census.recordShape({1u << 2, 0u, 0x1Fu, 0u}, true, false, false, false, false, 0.f, 0.f);
    // Props légers / cadavres (groupe bit 3)
    for (int i = 0; i < 4; ++i) census.recordShape({1u << 3, 0u, 0x1Fu, 0u}, false, false, false, false, false, 0.f, 0.f);
    // Véhicule lourd > 50 kg (groupe bit 4) -> exclu
    for (int i = 0; i < 5; ++i) census.recordShape({1u << 4, 0u, 0x1Fu, 0u}, false, false, true, false, false, 0.f, 0.f);
    // Capsule joueur (groupe bit 5, byPlayer + kinematic) -> exclu
    census.recordShape({1u << 5, 0u, 0x1Fu, 0u}, false, true, false, true, true, .35f, .60f);
    // Capsules contrôleurs PNJ (groupe bit 6, grosses capsules cinématiques sans statiques) -> exclu
    for (int i = 0; i < 3; ++i) census.recordShape({1u << 6, 0u, 0x1Fu, 0u}, false, true, false, false, true, .35f, .60f);

    const auto filter = census.buildFilter();
    const uint64_t groupL = uint64_t(filter.filterL[0]) | (uint64_t(filter.filterL[1]) << 32);
    const uint64_t groupR = uint64_t(filter.filterR[0]) | (uint64_t(filter.filterR[1]) << 32);
    const uint64_t mask = uint64_t(filter.filterL[2]) | (uint64_t(filter.filterL[3]) << 32);
    check(filter.ok && filter.groupBitL == 33 && filter.groupBitR == 34
        && groupL == (1ULL << 33) && groupR == (1ULL << 34)
        && (mask & (1ULL << 2)) != 0 && (mask & (1ULL << 3)) != 0
        && (filter.staticWorldMask & (1ULL << 2)) != 0 && (filter.staticWorldMask & (1ULL << 3)) == 0
        && (mask & (1ULL << 4)) == 0 && (mask & (1ULL << 5)) == 0 && (mask & (1ULL << 6)) == 0
        && (mask & (3ULL << 62)) == 0 && (mask & (1ULL << 32)) == 0 && (mask & (1ULL << 61)) == 0
        && (mask & groupL) == 0 && (mask & groupR) == 0,
          "blade census picks two disjoint private bits, separates static vs dynamic bits and excludes player/vehicles/controllers/PhysHands");

    // 2b. Enrichissement continu : un nouveau prop libre (bit 14) élargit le masque, mais un cadavre ragdoll
    // articulé (bits 10|11 = 0x0c00, isRagdoll=true) est STRICTEMENT exclu de worldMask (anti-écartement des bras)
    // tout en étant exposé dans ragdollWorldMask pour l'empalement PxD6Joint.
    census.recordShape({1u << 14, 0u, 0x1Fu, 0u}, false, false, false, false, false, 0.f, 0.f, false);
    for (int i = 0; i < 6; ++i) {
        census.recordShape({(1u << 10) | (1u << 11), 0u, 0x1Fu, 0u}, false, false, false, false, false, 0.f, 0.f, true);
    }
    const auto enriched = census.buildFilter(filter.groupBitL, filter.groupBitR);
    check(enriched.ok && enriched.groupBitL == 33 && enriched.groupBitR == 34
        && (enriched.worldMask & (1ULL << 14)) != 0 && (enriched.worldMask & (1ULL << 2)) != 0
        && (enriched.worldMask & ((1ULL << 10) | (1ULL << 11))) == 0
        && (enriched.ragdollWorldMask & ((1ULL << 10) | (1ULL << 11))) == ((1ULL << 10) | (1ULL << 11)),
          "continuous census keeps blade bits, excludes articulated ragdoll groups (0x0c00) from hard blade collisions and exposes them for D6 impale");
    census.recordShape({1u << 2, 0u, 0x1Fu, 0u}, false, false, false, false, false, 0.f, 0.f);
    const auto mixed = census.buildFilter(33, 34);
    check(mixed.ok && mixed.worldMask != 0 && (mixed.filterL[2] & (1u << 2)) != 0
        && (mixed.filterR[2] & (1u << 3)) != 0,
          "shared wall and dynamic groups still produce real blade simulation contacts");

    // 2c. Phase 2 : pose de capsule cinématique PNJ vivant (verticale de 0,4 m).
    PxTransform capPose{};
    float capHalf = 0.f;
    check(computeCapsulePose({1.f, 2.f, 1.0f}, {1.f, 2.f, 1.4f}, .14f, capPose, capHalf)
        && std::abs(capPose.p.z - 1.2f) < 1e-4f && std::abs(capHalf - .2f) < 1e-4f
        && len3(qrot(capPose.q, {1.f, 0.f, 0.f}) - Vec3{0.f, 0.f, 1.f}) < 1e-3f,
          "NPC capsule pose centers midpoint and aligns +X axis along bone segment");

    // 3. Moteur PD + détection de résistance solveur + sécurité téléportation anti-coincement.
    BladeMotor motor;
    const PxTransform pose{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f}};
    const PxTransform target{{0.f, 0.f, 0.f, 1.f}, {0.f, .05f, 0.f}};
    const auto freeCmd = motor.computeSteer(pose, target, {}, {}, spec.localPose.p, .011f, 1000, false);
    check(!freeCmd.teleport && !freeCmd.touching && !freeCmd.newContact && freeCmd.linearVel.y > 1.f,
          "free-air motor drives blade toward target without false contact");

    // Le solveur bloque la vitesse (currentComVel == 0 alors que gaveComVel.y > 1) -> contact détecté.
    const auto hitCmd = motor.computeSteer(pose, target, {}, {}, spec.localPose.p, .011f, 1011, false);
    check(!hitCmd.teleport && hitCmd.touching && hitCmd.newContact && hitCmd.linearVel.y < .6f,
          "solver velocity drop triggers contact flag and caps into-surface push speed");

    for (const float dt : {.011f, .0167f, .0222f}) {
        BladeMotor pressMotor;
        pressMotor.computeSteer(pose, target, {}, {}, {}, dt, 1000, false);
        const PxTransform slideTarget{{0.f, 0.f, 0.f, 1.f}, {.018f, .05f, 0.f}};
        const auto press = pressMotor.computeSteer(pose, slideTarget, {0.f, -1.4f, 0.f}, {}, {}, dt, 1022, false);
        check(press.touching && press.linearVel.y >= 0.f && press.linearVel.x > .10f,
              "continued wall pressure cancels solver recoil and preserves tangential slide");
        const PxTransform pullTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, -.05f, 0.f}};
        const auto pull = pressMotor.computeSteer(pose, pullTarget, {}, {}, {}, dt, 1033, false);
        check(pull.linearVel.y < -1.f, "deliberate withdrawal is unrestricted after a wall press");
    }

    for (int side = 0; side < 2; ++side) {
        BladeMotor rotating;
        const auto hull = buildMantisCompoundSpec(side);
        const float sideSign = side == 0 ? 1.f : -1.f;
        const Vec3 contactTip = hull.boxes.back().center + Vec3{sideSign * hull.boxes.back().half[0], 0.f, 0.f};
        const Vec3 into = norm3({0.20f * sideSign, 1.f, 0.f}, {});
        const PxTransform precontact{pose.q, into * .03f};
        const PxTransform turn{qfromAxisAngle({0.f, 0.f, sideSign}, .45f), pose.p};
        const auto initial = rotating.computeSteer(pose, precontact, {}, {}, {}, .016f, 1000, false, {}, false, &hull);
        check(!initial.touching && dot3(initial.linearVel, into) > 1.f, "real collision handles the initial approach");
        rotating.computeSteer(pose, precontact, {}, {}, {}, .016f, 1016, false, {}, false, &hull);
        const auto pressed = rotating.computeSteer(pose, turn, into * -.5f, {}, {}, .016f, 1032, false,
                                                   {}, false, &hull);
        check(pressed.touching && dot3(pressed.linearVel + cross3(pressed.angularVel, contactTip), into) < .08f,
              "rotation at a stationary wrist cannot drive the engaged tip back through a wall");
        // Appui maintenu sans tremblement : une micro-perte de contact de 2 trames reste calme (PressSpeed = 0.12 m/s).
        const auto holdCalm = rotating.computeSteer(pose, precontact, pressed.linearVel, pressed.angularVel, {}, .016f,
                                                    1064, false, {}, false, &hull);
        check(holdCalm.touching && dot3(holdCalm.linearVel, into) <= BladeMotor::PressSpeedMps + .01f,
              "sustained wall press stays calm across brief solver gaps with <= 12 cm/s gentle seating velocity");
        const PxTransform away{qconj(turn.q), pose.p};
        const auto freeTurn = rotating.computeSteer(pose, away, pressed.linearVel, pressed.angularVel, {}, .016f,
                                                     1080, false, {}, false, &hull);
        check(dot3(cross3(freeTurn.angularVel, contactTip), into) < -.5f,
              "turning the tip out of the contacted surface remains free");
    }

    // Appui fort de 70 cm dans un mur ne téléporte PAS la lame de l'autre côté ; > 1.15 m déclenche la téléportation de secours.
    const PxTransform strongPushTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, .70f, 0.f}};
    const auto strongCmd = motor.computeSteer(pose, strongPushTarget, {}, {}, spec.localPose.p, .011f, 1022, false);
    check(!strongCmd.teleport, "heavy wall push (70 cm) never teleports the blade through the wall");
    const PxTransform farTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, 1.25f, 0.f}};
    const auto unstickCmd = motor.computeSteer(pose, farTarget, {}, {}, spec.localPose.p, .011f, 1033, false);
    check(unstickCmd.teleport, "excessive hand-to-blade gap (>1.15m) triggers unstick teleport");

    // 3b. Compensation de marche joueur : en air libre, la vitesse du joueur est portée intégralement (zéro traînée).
    BladeMotor walkMotor;
    const PxTransform walkPose{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f}};
    const PxTransform walkTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, .044f, 0.f}};
    const auto walkCmd = walkMotor.computeSteer(walkPose, walkTarget, {0.f, 4.f, 0.f}, {},
                                                spec.localPose.p, .011f, 1000, false, {0.f, 4.f, 0.f});
    check(!walkCmd.teleport && !walkCmd.touching && walkCmd.linearVel.y >= 3.8f,
          "player walking velocity is carried seamlessly in free air without blade lag");
    auto walking = walkCmd;
    for (uint64_t t = 1011; t <= 1066; t += 11) {
        walking = walkMotor.computeSteer(walkPose, walkTarget, walking.linearVel, walking.angularVel,
                                        {}, .011f, t, false, {0.f, 4.f, 0.f});
        check(!walking.touching && walking.linearVel.y >= 3.8f,
              "several free steps at walking pace never enable VRIK contact");
    }

    // 4. Rétroaction VRIK : air libre (même en sprint avec 15 cm d'écart inter-thread) = 0 tirage sur les bras,
    // engagement INSTANTANÉ au contact réel, levier <= 28°, relâchement doux.
    BladeVrikFilter vrik;
    Vec3 outP{};
    Quat outQ{};
    check(!vrik.computeVrikFeedback(true, false, {1.f, 2.f, 3.f}, {0.f, 0.f, 0.f, 1.f},
                                    {1.f, 1.85f, 3.f}, {0.f, 0.f, 0.f, 1.f}, 1000, outP, outQ),
          "free-air sprint lag (touching=false) never pulls VRIK arms backward");

    const Quat twist60 = qfromAxisAngle({0.f, 0.f, 1.f}, 60.f * 3.14159265f / 180.f);
    check(vrik.computeVrikFeedback(true, true, {0.f, 0.f, 0.f}, {0.f, 0.f, 0.f, 1.f},
                                   {0.f, -.20f, 0.f}, twist60, 1011, outP, outQ)
        && std::abs(outP.y + .20f) < 1e-4f
        && qAngleRad(outQ) <= BladeVrikFilter::MaxVrikLeverRad + .01f && qAngleRad(outQ) > .50f,
          "VRIK feedback engages instantaneously on first contact frame and bounds wall rotation to <= 32 deg");
    // Bande morte anti-tremblement en appui maintenu : un bruit solveur de ±1,8 mm ne fait pas vibrer la main.
    const Vec3 settledP = outP;
    const Quat settledQ = outQ;
    check(vrik.computeVrikFeedback(true, true, {0.f, 0.f, 0.f}, {0.f, 0.f, 0.f, 1.f},
                                   {0.f, -.1985f, 0.f}, twist60, 1027, outP, outQ)
        && len3(outP - settledP) < 1e-5f && qAngleRad(qmul(outQ, qconj(settledQ))) < 1e-4f,
          "VRIK tremor deadband holds the rendered hand dead still during small solver micro-jitter");
    // En mode empalement (`impaling = true`), le levier anti-vrillage s'élargit jusqu'à 65°.
    BladeVrikFilter impaleVrik;
    const Quat twist80 = qfromAxisAngle({0.f, 0.f, 1.f}, 80.f * 3.14159265f / 180.f);
    check(impaleVrik.computeVrikFeedback(true, true, {0.f, 0.f, 0.f}, {0.f, 0.f, 0.f, 1.f},
                                         {0.f, -.05f, 0.f}, twist80, 1000, outP, outQ, true)
        && qAngleRad(outQ) > 1.05f && qAngleRad(outQ) <= BladeVrikFilter::MaxVrikImpaleLeverRad + .01f,
          "impaling VRIK allows up to 65 deg orientation lock so the blade stays frozen in the wound");
    // Pousser la manette plus fort (+5 cm puis +25 cm) dans un mur ne fait PAS bouger la main rendue (filtre espace MONDE).
    BladeVrikFilter pushVrik;
    Vec3 wallOut1{}, wallOut2{}, wallOut3{};
    Quat wallQ1{}, wallQ2{}, wallQ3{};
    const Quat idQ{0.f, 0.f, 0.f, 1.f};
    check(pushVrik.computeVrikFeedback(true, true, {0.f, .05f, 1.f}, idQ, {0.f, 0.f, 1.f}, idQ, 1000,
                                       wallOut1, wallQ1, false, .011f)
        && pushVrik.computeVrikFeedback(true, true, {0.f, .15f, 1.f}, idQ, {0.f, .001f, 1.f}, idQ, 1011,
                                        wallOut2, wallQ2, false, .011f)
        && pushVrik.computeVrikFeedback(true, true, {0.f, .25f, 1.f}, idQ, {0.f, -.001f, 1.f}, idQ, 1022,
                                        wallOut3, wallQ3, false, .011f)
        && len3(wallOut2 - wallOut1) < 1e-5f && len3(wallOut3 - wallOut1) < 1e-5f,
          "pushing controller deeper into a wall never introduces sawtooth jitter on the rendered wrist");
    // Gel intra-frame (dtOverrideSec < 4 ms, ex. passe ombre + caméra principale) : retourne la pose identique.
    Vec3 sameFrameP{};
    Quat sameFrameQ{};
    check(pushVrik.computeVrikFeedback(true, true, {0.f, .26f, 1.f}, idQ, {0.f, .02f, 1.f}, idQ, 1023,
                                       sameFrameP, sameFrameQ, false, .001f)
        && len3(sameFrameP - wallOut3) < 1e-6f,
          "intra-frame VRIK second pass reuses exact cached pose without stepping filter twice");
    // Garde-fou anatomique anti-bras-plus-loin : hors empalement, ne peut JAMAIS envoyer le poignet plus loin de l'épaule que le bras réel.
    BladeVrikFilter reachGuard;
    const Vec3 sh{0.f, 0.f, 1.3f};
    const Vec3 nearRaw{0.f, .30f, 1.3f};
    const Vec3 farSolved{0.f, .65f, 1.3f};
    Vec3 guardedP{};
    Quat guardedQ{};
    check(reachGuard.computeVrikFeedback(true, true, nearRaw, idQ, farSolved, idQ, 2000,
                                         guardedP, guardedQ, false, .011f, &sh)
        && len3(guardedP - sh) <= len3(nearRaw - sh) + .016f,
          "anatomical reach guard never pushes the rendered arm farther from the shoulder than the real arm");
    bool stillActive = true;
    for (uint64_t t = 1211; t <= 1700; t += 11) {
        stillActive = vrik.computeVrikFeedback(false, false, {0.f, 0.f, 0.f}, {0.f, 0.f, 0.f, 1.f},
                                               {0.f, 0.f, 0.f}, {0.f, 0.f, 0.f, 1.f}, t, outP, outQ);
    }
    check(!stillActive, "disabling PhysX smoothly blends VRIK feedback back to zero");

    // 5. Lot 2 : rail d'empalement/brochette PxD6Joint (repères G/D, glisse + friction, filtrage candidats, portage).
    const PxTransform bladeL{{0.f, 0.f, 0.f, 1.f}, {1.f, 2.f, 1.2f}};
    const PxTransform bladeR{{0.f, 0.f, 0.f, 1.f}, {1.f, 2.f, 1.2f}};
    const PxTransform headPose{{0.f, 0.f, 0.f, 1.f}, {1.35f, 2.f, 1.2f}};
    PxTransform bfL{}, tfL{}, bfR{}, tfR{};
    float halfSpanL = 0.f, initSlideL = 0.f, halfSpanR = 0.f, initSlideR = 0.f;
    check(buildBladeRailFrames(0, 1.f, bladeL, headPose, {1.35f, 2.f, 1.2f}, bfL, tfL, halfSpanL, initSlideL)
        && std::abs(halfSpanL - .2565f) < 1e-3f && initSlideL > .115f && initSlideL < .14f,
          "left blade impale rail centers [-0.105..+0.408m] and seats initial tip entry 13 cm inside tip");
    // Un point d'impact flottant loin devant la pointe ou latéralement est refusé (zéro ancre magique dans le vide).
    PxTransform badBf{}, badTf{};
    float badSpan = 0.f, badSlide = 0.f;
    check(!buildBladeRailFrames(0, 1.f, bladeL, headPose, {1.50f, 2.f, 1.2f}, badBf, badTf, badSpan, badSlide)
        && !buildBladeRailFrames(0, 1.f, bladeL, headPose, {1.35f, 2.20f, 1.2f}, badBf, badTf, badSpan, badSlide),
          "impale rail rejects hit points floating past the tip or far off-blade");

    // Lame droite : blade03 +X est inversé -> le repère D6 doit retourner +X vers la pointe (-X monde).
    const PxTransform headPoseR{{0.f, 0.f, 0.f, 1.f}, {0.65f, 2.f, 1.2f}};
    check(buildBladeRailFrames(1, 1.f, bladeR, headPoseR, {0.65f, 2.f, 1.2f}, bfR, tfR, halfSpanR, initSlideR)
        && initSlideR > .115f && initSlideR < .14f,
          "right blade impale rail flips D6 +X toward the right blade tip symmetrically");

    float slideNow = 0.f, perpNow = 0.f, alignCos = 0.f;
    Vec3 axisNow{};
    check(evaluateImpaleSlide(bladeL, bfL, headPose, tfL, slideNow, perpNow, axisNow, &alignCos)
        && std::abs(slideNow - initSlideL) < 1e-4f && perpNow < 1e-4f && axisNow.x > .999f && alignCos > .999f,
          "impale slide evaluation recovers exact axial slide, zero transverse error and unit alignment");
    const PxTransform tiltedBody{qfromAxisAngle({0.f, 0.f, 1.f}, .85f), headPose.p};
    check(evaluateImpaleSlide(bladeL, bfL, tiltedBody, tfL, slideNow, perpNow, axisNow, &alignCos)
        && alignCos < .70f,
          "tilting body 49 deg off the blade reports broken angular alignment");
    ImpaleHandRetreat withdrawal;
    withdrawal.update({1.f, 2.f, 0.f}, {1.f, 0.f, 0.f});
    auto retreat = withdrawal.update({1.f, 2.f, .2f}, {0.f, 0.f, 1.f});
    check(!impaleWithdrawn(.250f, .30f, retreat, .2565f),
          "an anchor drifting toward the tip or wrist lifting along axis cannot fake a withdrawal");
    // Retrait après rotation de 90° de la lame : l'axe courant (+Z) mesure bien le recul vers -Z.
    withdrawal.update({1.f, 2.f, .35f}, {0.f, 0.f, 1.f});
    retreat = withdrawal.update({1.f, 2.f, .24f}, {0.f, 0.f, 1.f});
    check(impaleWithdrawn(.245f, .30f, retreat, .2565f) && !impaleWithdrawn(.10f, .30f, retreat, .2565f),
          "the controller withdraws cleanly along the current rotated blade axis once the anchor reaches the tip");
    // Calcul exact du slide brut sur la lame contrôleur même orientée à 90°.
    const PxTransform handRotated{qfromAxisAngle({0.f, 0.f, 1.f}, 1.5707963f), {1.f, 1.65f, 1.2f}};
    const PxTransform bodyRotated{qfromAxisAngle({0.f, 0.f, 1.f}, 1.5707963f), {1.f, 2.15f, 1.2f}};
    float rawSlideRot = 0.f;
    check(computeRawImpaleSlide(handRotated, bfL, bodyRotated, tfL, rawSlideRot) && rawSlideRot > .265f,
          "computeRawImpaleSlide tracks current hand blade orientation for withdrawal");
    check(impaleEntryDamping(.228f, .26f, 1.f, 5.f) >= 20.f
        && impaleEntryDamping(.228f, .26f, -1.f, 5.f) >= 35.f
        && impaleEntryDamping(.10f, .26f, 1.f, 5.f) >= 35.f,
          "impaled corpse always provides viscous flesh resistance from initial entry onward");

    // Friction chair indépendante de la fréquence (dampImpaleSlide) sur corps libre.
    Vec3 bVel{0.f, 0.f, 0.f}, bodyVel{2.f, 0.f, 0.f};
    check(dampImpaleSlide(bVel, bodyVel, {1.f, 0.f, 0.f}, .65f, 4.f, 6.f, .016f, false, false)
        && bodyVel.x < 1.85f && bodyVel.x > 1.70f && bVel.x == 0.f,
          "impale flesh damping slows sliding limb along blade without kicking the hand motor");

    // Filtrage candidats (tête décapitée ~3.5 kg ok ; véhicule lourd / kinématique / minuscule déchet rejetés).
    float scoreHead = 0.f, scoreBad = 0.f;
    const PxBounds headBox{{1.25f, 1.90f, 1.10f}, {1.45f, 2.10f, 1.30f}};
    const PxBounds tinyBox{{1.34f, 1.99f, 1.19f}, {1.36f, 2.01f, 1.21f}};
    check(scoreImpaleCandidate(3.5f, headBox, false, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f}, {1.35f, 2.f, 1.2f}, .18f, scoreHead)
        && scoreHead < .05f,
          "severed head / ragdoll dynamic actor passes impale candidate filter");
    check(!scoreImpaleCandidate(3.5f, headBox, false, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f},
                                {.91f, 2.f, 1.2f}, .14f, scoreBad),
          "an actor elsewhere on the blade is not selected for an unrelated thrust point");
    check(!scoreImpaleCandidate(3.5f, headBox, true, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f}, {1.35f, 2.f, 1.2f}, .18f, scoreBad)
        && !scoreImpaleCandidate(20.f, headBox, false, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f}, {1.35f, 2.f, 1.2f}, .18f, scoreBad)
        && !scoreImpaleCandidate(80.f, headBox, false, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f}, {1.35f, 2.f, 1.2f}, .18f, scoreBad)
        && !scoreImpaleCandidate(.5f, tinyBox, false, {0.9f, 2.f, 1.2f}, {1.42f, 2.f, 1.2f}, {1.35f, 2.f, 1.2f}, .18f, scoreBad),
          "kinematic bodies, >14kg non-ragdoll actors, heavy vehicles and tiny debris are excluded from impale candidates");

    // Clou : le corps ne saute pas à la création, pend autour de l'axe de la lame, et l'écart se mesure à la plaie.
    const PxTransform torso{qfromAxisAngle(norm3({.3f, -.5f, .8f}), 1.1f), {4.f, -2.f, 1.1f}};
    const Vec3 nail{4.08f, -1.95f, 1.22f}, through = norm3({.1f, 1.f, -.15f});
    PxTransform pinAnchor{}, pinBody{};
    check(corpsePinFrames(torso, nail, through, pinAnchor, pinBody), "a corpse nail builds its two joint frames");
    const Quat jointWorld = qmul(torso.q, pinBody.q);
    check(len3(qrot(pinAnchor.q, {1.f, 0.f, 0.f}) - through) < 1e-4f
        && std::abs(jointWorld.x * pinAnchor.q.x + jointWorld.y * pinAnchor.q.y + jointWorld.z * pinAnchor.q.z + jointWorld.w * pinAnchor.q.w) > .9999f
        && corpsePinGap(pinAnchor, torso, pinBody) < 1e-4f, "the joint starts satisfied, its free axis along the blade");
    const Quat swing = qfromAxisAngle(through, .9f);
    const PxTransform hanging{qmul(swing, torso.q), nail + qrot(swing, torso.p - nail)};
    check(corpsePinGap(pinAnchor, hanging, pinBody) < 1e-4f, "a body swinging round the blade stays on the nail");
    check(std::abs(corpsePinGap(pinAnchor, {torso.q, torso.p + Vec3{0.f, 0.f, -.4f}}, pinBody) - .4f) < 1e-4f,
          "a body torn off the nail shows its distance");
    check(!corpsePinFrames(torso, nail, {0.f, 0.f, 0.f}, pinAnchor, pinBody)
        && !corpsePinFrames({{0.f, 0.f, 0.f, 0.f}, {}}, nail, through, pinAnchor, pinBody), "a nail without axis or body pose is refused");
    // Glissière : le corps coulisse sur la lame, de 30 cm vers la garde et de 10 cm vers le mur.
    const CorpseRail rail{.30f, .10f};
    PxTransform railAnchor{}, railBody{};
    check(corpsePinFrames(torso, nail, through, railAnchor, railBody, rail), "a corpse rail builds its two joint frames");
    check(std::abs(rail.half() - .20f) < 1e-5f && std::abs(rail.mid() + .10f) < 1e-5f && rail.slides()
        && len3(railAnchor.p - (nail - through * .10f)) < 1e-4f, "its limit is centred between the guard and the wall");
    const auto slidTo = [&](float along) { return PxTransform{torso.q, torso.p + through * along}; };
    check(corpsePinGap(railAnchor, torso, railBody, rail) < 1e-4f && std::abs(corpsePinSlide(railAnchor, torso, railBody, rail)) < 1e-4f
        && corpsePinGap(railAnchor, slidTo(-.29f), railBody, rail) < 1e-4f && corpsePinGap(railAnchor, slidTo(.09f), railBody, rail) < 1e-4f
        && std::abs(corpsePinSlide(railAnchor, slidTo(-.29f), railBody, rail) + .29f) < 1e-4f,
          "sliding between them is not being torn off");
    check(std::abs(corpsePinGap(railAnchor, slidTo(.25f), railBody, rail) - .15f) < 1e-4f
        && std::abs(corpsePinGap(railAnchor, {torso.q, torso.p + norm3(cross3(through, {0.f, 0.f, 1.f})) * .4f}, railBody, rail) - .4f) < 1e-4f,
          "past the wall or off the side, it is");
    // Corps rendormi puis réveillé plus loin sur la lame : la plage ne bouge pas avec lui.
    PxTransform laterAnchor{}, laterBody{};
    check(corpsePinFrames(slidTo(-.20f), nail, through, laterAnchor, laterBody, rail, -.20f)
        && len3(laterAnchor.p - railAnchor.p) < 1e-4f && std::abs(corpsePinSlide(laterAnchor, slidTo(-.20f), laterBody, rail) + .20f) < 1e-4f,
          "caught again further along, the rail has not moved");
    const CorpseRail fixed{.002f, .003f}, silly{-3.f, 9.f};
    check(!fixed.slides() && fixed.half() == 0.f && silly.guard == 0.f && silly.wall == CorpseRail::Most, "a blade with no room holds it in place");
    check(corpseRailSpeed(.01f, 1.f / 72.f) == 0.f && corpseRailSpeed(1.f, 1.f / 72.f) < .8f && corpseRailSpeed(1.f, 1.f / 72.f) > .5f
        && corpseRailSpeed(-1.f, 1.f / 72.f) == -corpseRailSpeed(1.f, 1.f / 72.f), "the flesh grips the blade, then lets it slide slowly");
    // Le frottement tient tout le corps, pas le torse seul : 6 kg freinés n'arrêtent pas 70 kg. Il n'ajoute jamais de vitesse.
    check(std::abs(corpseRailBrake(.50f, -.20f) - .30f) < 1e-6f && corpseRailBrake(.10f, -.20f) == 0.f
        && corpseRailBrake(-.40f, -.20f) == -.40f && std::abs(corpseRailBrake(-.40f, .30f) + .10f) < 1e-6f,
          "a limb is slowed along the blade, never pushed");
    {
        const float dt = 1.f / 72.f;
        const auto run = [&](float slope) {
            float v[2]{}, slid = 0.f;                  // torse de 6 kg, reste du corps de 64 kg, liés par les articulations
            for (int i = 0; i < 72; ++i) {
                v[0] += slope * dt, v[1] += slope * dt;
                const float common = (6.f * v[0] + 64.f * v[1]) / 70.f;
                v[0] = v[1] = common;
                slid += common * dt;
                const float change = corpseRailSpeed(v[0], dt) - v[0];
                v[0] += change;
                v[1] = corpseRailBrake(v[1], change);
            }
            return slid;
        };
        check(run(9.81f * .15f) < .03f, "on a blade barely tilted, the corpse stays where it was run through");
        const float steep = run(9.81f * .70f);
        check(steep > .12f && steep < .60f, "on a steep one, it slides down in about a second");
    }
    const PxBounds chestBox{{3.9f, -2.1f, 1.0f}, {4.2f, -1.8f, 1.4f}}, hipBox{{3.9f, -2.1f, .7f}, {4.2f, -1.8f, 1.0f}};
    float nearScore = 0.f, farScore = 0.f, none = 0.f;
    check(scoreCorpseBody(6.f, chestBox, {4.05f, -1.95f, 1.2f}, nail, {4.05f, -1.95f, 1.25f}, .30f, nearScore)
        && scoreCorpseBody(9.f, hipBox, {4.05f, -1.95f, .85f}, nail, {4.05f, -1.95f, 1.25f}, .30f, farScore) && nearScore < farScore,
          "the part of the corpse at the wound wins over its neighbour");
    // La main refermee sur la lame, au ras de la plaie : c'est quand meme le torse qui est cloue.
    const PxBounds handBox{{3.96f, -2.06f, 1.14f}, {4.06f, -1.94f, 1.24f}};
    float handScore = 0.f;
    check(scoreCorpseBody(5.f, handBox, {4.01f, -2.f, 1.19f}, nail, {4.01f, -1.98f, 1.22f}, .30f, handScore)
        && scoreCorpseBody(5.f, chestBox, {4.05f, -1.95f, 1.2f}, nail, {4.01f, -1.98f, 1.22f}, .30f, nearScore) && nearScore < handScore,
          "a hand closed on the blade does not take the nail from the chest");
    // Silhouette de 22 morceaux, bras gauche tendu vers la lame : sa boite est aussi grosse que le torse, mais ce n'est pas lui.
    struct Part { Vec3 at; Vec3 size; };
    const Part body[]{{{0.f, 0.f, .95f}, {.32f, .22f, .20f}}, {{0.f, 0.f, 1.10f}, {.28f, .20f, .16f}}, {{0.f, 0.f, 1.28f}, {.32f, .24f, .24f}},
        {{0.f, 0.f, 1.48f}, {.12f, .12f, .10f}}, {{0.f, -.02f, 1.64f}, {.18f, .22f, .24f}}, {{.10f, 0.f, 1.42f}, {.16f, .12f, .10f}},
        {{-.10f, 0.f, 1.42f}, {.16f, .12f, .10f}}, {{.30f, -.10f, 1.34f}, {.34f, .17f, .31f}}, {{-.24f, 0.f, 1.25f}, {.12f, .12f, .30f}},
        {{.50f, -.25f, 1.20f}, {.26f, .20f, .12f}}, {{-.26f, 0.f, 1.00f}, {.10f, .10f, .26f}}, {{.62f, -.38f, 1.15f}, {.12f, .14f, .08f}},
        {{-.26f, 0.f, .82f}, {.09f, .10f, .16f}}, {{.10f, 0.f, .70f}, {.17f, .18f, .44f}}, {{-.10f, 0.f, .70f}, {.17f, .18f, .44f}},
        {{.10f, 0.f, .30f}, {.13f, .14f, .42f}}, {{-.10f, 0.f, .30f}, {.13f, .14f, .42f}}, {{.10f, -.05f, .06f}, {.10f, .22f, .10f}},
        {{-.10f, -.05f, .06f}, {.10f, .22f, .10f}}, {{.10f, -.16f, .03f}, {.10f, .10f, .06f}}, {{-.10f, -.16f, .03f}, {.10f, .10f, .06f}},
        {{0.f, 0.f, 1.19f}, {.26f, .18f, .12f}}};
    constexpr uint32_t Parts = static_cast<uint32_t>(std::size(body));
    const auto seenAs = [&](const Quat& q, float lift, Vec3& rise) {
        Vec3 middle[Parts]{};
        PxBounds box[Parts]{};
        for (uint32_t i = 0; i < Parts; ++i) {
            middle[i] = qrot(q, body[i].at) + Vec3{5.f, -3.f, 2.f};
            const Vec3 h = body[i].size * .5f;
            const Vec3 x = qrot(q, {h.x, 0.f, 0.f}), y = qrot(q, {0.f, h.y, 0.f}), z = qrot(q, {0.f, 0.f, h.z});
            const float r[3]{std::abs(x.x) + std::abs(y.x) + std::abs(z.x), std::abs(x.y) + std::abs(y.y) + std::abs(z.y),
                             std::abs(x.z) + std::abs(y.z) + std::abs(z.z)};
            const float m[3]{middle[i].x, middle[i].y, middle[i].z};
            for (int k = 0; k < 3; ++k) box[i].lo[k] = m[k] - r[k], box[i].hi[k] = m[k] + r[k];
        }
        const CorpseShape shape = CorpseShape::of(middle, Parts);
        rise = shape.up;
        return corpsePart(box, middle, Parts, shape, lift);
    };
    Vec3 rise{};
    check(seenAs({}, .38f, rise) == 2 && rise.z > .97f, "the torso takes the nail, not an arm stretched across the blade");
    check(humanCorpsePart(.38f) == 9 && humanCorpsePart(.75f) == 15 && humanCorpsePart(.10f) == 3 && humanCorpsePart(.60f) == 12
        && !humanLimb(9) && !humanLimb(15) && !humanLimb(6) && humanLimb(13) && humanLimb(17) && humanLimb(21), "human ragdolls are read by number");
    check(seenAs({}, .75f, rise) == 4 && seenAs({}, .10f, rise) == 0, "a head or a belly wound is nailed where it is");
    const Quat onBack = qfromAxisAngle(norm3({1.f, .4f, 0.f}), 1.5f);
    check(seenAs(onBack, .38f, rise) == 2 && len3(rise - qrot(onBack, {0.f, 0.f, 1.f})) < .25f, "and the same torso is found when he lies down");
    // Corps mou cree a cote de la lame : il glisse jusqu'a elle, la plaie reste a quatre centimetres pres.
    const Vec3 blade{0.f, 1.f, 0.f}, hole{4.f, -2.f, 1.2f};
    check(len3(corpseSlide({4.02f, -2.03f, 1.22f}, hole, blade)) < 1e-5f, "a body already on the blade is not moved");
    const Vec3 apart{4.4f, -2.3f, 1.2f}, slid = apart + corpseSlide(apart, hole, blade);
    check(std::abs(slid.x - 4.04f) < 1e-4f && std::abs(slid.y + 2.04f) < 1e-4f && std::abs(slid.z - 1.2f) < 1e-4f,
          "a body created beside the blade slides onto it and no further");
    check(!scoreCorpseBody(9.f, hipBox, {4.05f, -1.95f, .85f}, {4.f, -2.f, 1.5f}, {4.f, -2.f, 1.5f}, .30f, none)
        && !scoreCorpseBody(.02f, chestBox, {4.f, -2.f, 1.2f}, nail, nail, .30f, none), "a distant or weightless part is not nailed");

    // Rappel : le cadavre reposé au sol par le jeu revient à sa pose d'avant la mort, sans changer la forme du corps.
    const Quat fell = qfromAxisAngle(norm3({1.f, .2f, .1f}), -1.45f);
    const Vec3 wasAt{4.05f, -1.95f, 1.25f}, nowAt{4.7f, -2.3f, .18f};
    const CorpseRecall recall{nowAt, wasAt, qconj(fell)};
    const PxTransform hipsWas{qfromAxisAngle({0.f, 0.f, 1.f}, .3f), {4.02f, -1.93f, .95f}};
    const PxTransform torsoDown{qmul(fell, torso.q), nowAt + qrot(fell, torso.p - wasAt)};
    const PxTransform hipsDown{qmul(fell, hipsWas.q), nowAt + qrot(fell, hipsWas.p - wasAt)};
    const PxTransform torsoBack = recall.apply(torsoDown), hipsBack = recall.apply(hipsDown);
    check(recall.valid() && len3(torsoBack.p - torso.p) < 1e-4f && len3(hipsBack.p - hipsWas.p) < 1e-4f
        && len3(qrot(torsoBack.q, {1.f, 0.f, 0.f}) - qrot(torso.q, {1.f, 0.f, 0.f})) < 1e-4f,
          "a corpse dropped by the game goes back to the blade in one piece");
    check(!CorpseRecall{wasAt + Vec3{3.f, 0.f, 0.f}, wasAt, {}}.valid() && !CorpseRecall{{NAN, 0.f, 0.f}, wasAt, {}}.valid(),
          "a body too far or unread is not moved");
    // Couché par le jeu dans n'importe quel sens : debout, pieds sous la plaie et un peu en avant du mur, même cap qu'avant.
    const Vec3 intoWall{0.f, 1.f, 0.f};
    bool stands = true, faces = true;
    for (const float around : {0.f, .9f, 1.8f, 2.7f, -1.2f, -2.4f}) {
        for (const float tilt : {1.2f, 1.57f, 1.9f, 3.1f}) {
            // Vivant : jambes vers le bas, visage vers le joueur (-y), buste penché de 0,5 rad en plus.
            const Quat laid = qmul(qfromAxisAngle({0.f, 0.f, 1.f}, around), qfromAxisAngle({1.f, 0.f, 0.f}, tilt));
            const Quat up = corpseUpright(qrot(laid, {0.f, 0.f, -1.2f}), intoWall, qmul(qfromAxisAngle({1.f, 0.f, 0.f}, .5f), qconj(laid)));
            const Vec3 legsNow = qrot(up, qrot(laid, {0.f, 0.f, -1.f})), face = qrot(up, qrot(laid, {0.f, -1.f, 0.f}));
            stands = stands && legsNow.z < -.98f;
            faces = faces && face.y < -.90f;
        }
    }
    check(stands, "a body laid down by the game stands back up under the wound");
    check(faces, "and keeps facing the way it did alive, however the torso was bent");
    check(len3(qrot(corpseUpright({0.f, 0.f, 1.f}, intoWall, {}), {0.f, 0.f, 1.f}) - norm3({0.f, -.12f, -1.f})) < 1e-3f,
          "even upside down");

    // Moteur en mode portage (`carrying = true`, `ImpaleDrive`) : forte résistance visqueuse axiale dans la chair
    // (<= 0.95 m/s) + couplage latéral/angulaire pesant permettant de déplacer/soulever le cadavre, et JAMAIS de
    // faux mode mur même sous forte résistance du joint D6 (dl = 1.5 m/s).
    BladeMotor carryMotor;
    const BladeMotor::ImpaleDrive heavyDrive{true, true, {1.f, 0.f, 0.f}};
    const PxTransform sideTarget{qfromAxisAngle({0.f, 0.f, 1.f}, .5f), {.05f, .10f, 0.f}};
    const auto c1 = carryMotor.computeSteer(pose, sideTarget, {}, {}, spec.localPose.p, .016f, 2000, false,
                                            {}, true, nullptr, &heavyDrive);
    const auto c2 = carryMotor.computeSteer(pose, sideTarget, c1.linearVel - Vec3{0.f, 1.50f, 0.f}, c1.angularVel,
                                            spec.localPose.p, .016f, 2016, false, {}, true, nullptr, &heavyDrive);
    check(!c2.touching && !carryMotor.detectStopImmediate({}, {}, true)
        && c1.linearVel.x <= 1.20f && c1.linearVel.y > c1.linearVel.x && len3(c1.angularVel) <= 6.6f,
          "impale drive applies axial flesh drag while staying immune to false wall-touch triggers from D6 joint load");

    // Poussée murale sur le corps de V (`computeWallBodyPush`) : 0 sur sol/air/empalement/zone morte,
    // repoussement horizontal proportionnel et borné (<= 1.50 m/s) sur appui fort contre mur vertical.
    const Vec3 pushFloor = BladeMotor::computeWallBodyPush(true, false, {0.f, 0.f, 0.f}, {0.f, 0.f, -.25f}, {0.f, 0.f, 1.f});
    const Vec3 pushDead = BladeMotor::computeWallBodyPush(true, false, {0.f, 0.f, 0.f}, {0.f, .02f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 pushImpale = BladeMotor::computeWallBodyPush(true, true, {0.f, 0.f, 0.f}, {0.f, .25f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 pushWall = BladeMotor::computeWallBodyPush(true, false, {0.f, 0.f, 0.f}, {0.f, .25f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 pushHeavy = BladeMotor::computeWallBodyPush(true, false, {0.f, 0.f, 0.f}, {0.f, .80f, 0.f}, {0.f, -1.f, 0.f});
    check(len3(pushFloor) == 0.f && len3(pushDead) == 0.f && len3(pushImpale) == 0.f
        && pushWall.y < -.80f && pushWall.y > -1.10f && pushWall.z == 0.f
        && std::abs(pushHeavy.y + BladeMotor::BodyPushMaxSpeedMps) < 1e-4f,
          "wall body_push repels player horizontally on heavy vertical wall press and stays silent on floors/deadzone/impale");

    // Blocage joystick mural (`computeWallBlockNormal`) : dès 4 mm d'appui sur mur vertical, fournit la normale
    // horizontale unitaire sortante pour annuler l'avance joystick dans le mur ; reste nul sur sol/air/empalement.
    const Vec3 blkFloor = BladeMotor::computeWallBlockNormal(true, false, {0.f, 0.f, 0.f}, {0.f, 0.f, -.05f}, {0.f, 0.f, 1.f});
    const Vec3 blkDead = BladeMotor::computeWallBlockNormal(true, false, {0.f, 0.f, 0.f}, {0.f, .002f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 blkImpale = BladeMotor::computeWallBlockNormal(true, true, {0.f, 0.f, 0.f}, {0.f, .05f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 blkWall = BladeMotor::computeWallBlockNormal(true, false, {0.f, 0.f, 0.f}, {0.f, .012f, 0.f}, {0.f, -1.f, 0.f});
    const Vec3 blkDiag = BladeMotor::computeWallBlockNormal(true, false, {0.f, 0.f, 0.f}, {-.05f, .05f, 0.f}, {.6f, -.6f, .529f});
    check(len3(blkFloor) == 0.f && len3(blkDead) == 0.f && len3(blkImpale) == 0.f
        && std::abs(blkWall.y + 1.f) < 1e-4f && blkWall.z == 0.f
        && std::abs(len3(blkDiag) - 1.f) < 1e-4f && blkDiag.z == 0.f && blkDiag.x > .70f && blkDiag.y < -.70f,
          "wall block normal activates at 4mm on vertical walls and stays silent on floor/deadzone/impale");

    // Marche au joystick vers un mur lame tendue (`playerPace = {0, +3.5 m/s, 0}`) :
    // le moteur ne doit JAMAIS injecter la composante entrante du joystick dans le mur !
    BladeMotor joyWall;
    const PxTransform joyWallPose{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f}};
    const PxTransform joyWallTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, .16f, 0.f}};
    joyWall.computeSteer(joyWallPose, joyWallTarget, {}, {}, {}, .016f, 4000, false, {0.f, 3.5f, 0.f});
    const auto joyWallHit = joyWall.computeSteer(joyWallPose, joyWallTarget, {0.f, 0.f, 0.f}, {}, {}, .016f, 4016, false, {0.f, 3.5f, 0.f});
    const auto joyWallHeld = joyWall.computeSteer(joyWallPose, joyWallTarget, {0.f, 0.f, 0.f}, {}, {}, .016f, 4032, false, {0.f, 3.5f, 0.f});
    check(joyWallHit.touching && joyWallHeld.touching
        && joyWallHit.linearVel.y <= BladeMotor::PressSpeedMps + 1e-3f
        && joyWallHeld.linearVel.y <= BladeMotor::PressSpeedMps + 1e-3f,
          "walking via joystick toward a wall with extended blade never injects joystick forward speed into the wall");

    // Détachement slid_off_tip : jamais avant 1400 ms ; oui si lame pointée franchement vers le bas (> 51°) ou secouement fort.
    check(!shouldDetachSlidOffTip(1000, .257f, .2565f, 1.20f, -.85f, 0.0f),
          "slid_off_tip never detaches prematurely before 1400 ms");
    check(!shouldDetachSlidOffTip(1500, .250f, .2565f, .95f, -0.40f, 0.0f),
          "horizontal or mildly tilted blade does not drop an impaled body on solver drift alone");
    check(shouldDetachSlidOffTip(1500, .250f, .2565f, 1.20f, -.85f, 0.0f),
          "steep downward-pointing blade lets gravity slide an impaled body off the tip after 1400 ms");
    check(shouldDetachSlidOffTip(1500, .250f, .2565f, 2.75f, 0.10f, 0.0f),
          "strong axial flick along the blade launches an impaled body off the tip");

    // Appui mural prolongé sur 500 ms : tant que le mur bloque les 0.075 m/s d'appui (v_after=0), le contact
    // reste vivant à chaque step SANS persistance artificielle ; dès que le mur disparaît (v_after==v_given),
    // le contact se libère proprement en ~70 ms (zéro faux contact en air libre !).
    BladeMotor calmWall;
    const PxTransform wallPose{{0.f, 0.f, 0.f, 1.f}, {0.f, 0.f, 0.f}};
    const PxTransform pressedTarget{{0.f, 0.f, 0.f, 1.f}, {0.f, .18f, 0.f}};
    calmWall.computeSteer(wallPose, pressedTarget, {}, {}, {}, .016f, 3000, false);
    check(calmWall.detectStopImmediate({0.f, 0.f, 0.f}, {}, false),
          "detectStopImmediate flags wall stop on the very first fetchResults step with zero latency");
    const auto firstWall = calmWall.computeSteer(wallPose, pressedTarget, {0.f, -0.8f, 0.f}, {}, {}, .016f, 3016, false);
    check(firstWall.touching && firstWall.newContact, "first wall step triggers contact cleanly");
    BladeMotor::SteerCommand lastWall = firstWall;
    for (uint64_t t = 3032; t <= 3528; t += 16) {
        lastWall = calmWall.computeSteer(wallPose, pressedTarget, {0.f, 0.f, 0.f}, {}, {}, .016f, t, false);
        check(lastWall.touching && !lastWall.newContact
            && lastWall.linearVel.y >= .045f && lastWall.linearVel.y <= BladeMotor::PressSpeedMps + 1e-3f,
              "sustained heavy wall press stays locked across 500 ms via real solver resistance");
    }
    // Mur disparu (air libre : v_after == v_given) -> libère proprement après TouchHoldMs (70 ms) !
    BladeMotor::SteerCommand clearAir = lastWall;
    for (uint64_t t = 3544; t <= 3640; t += 16) {
        clearAir = calmWall.computeSteer(wallPose, pressedTarget, clearAir.linearVel, clearAir.angularVel, {}, .016f, t, false);
    }
    check(!clearAir.touching && clearAir.linearVel.y > 2.0f,
          "clearing past a wall edge releases contact cleanly within ~70 ms with zero stuck air-contact");
}
void finisherDash() {
    // Micro-dash avant (mode 6) : accepte dès 8 cm, élimine la zone morte 0,85..1,30 m, arrive à <= 6 cm sans envol.
    t::FinisherApproach dash;
    check(!dash.beginDash({0, 0, 0}, {0, .05f, 0}, false), "sub-8cm micro-dash is refused");
    check(dash.beginDash({0, 0, 0}, {0, .30f, 0}, false), "30cm forward micro-dash starts cleanly");
    t::Vector pos{0, 0, 0};
    float maxSpeed = 0.f, maxUp = 0.f;
    for (int i = 0; i < 40 && dash.phase == t::FinisherApproach::Moving; ++i) {
        if (auto vel = dash.tick(pos, .016f)) {
            maxSpeed = std::max(maxSpeed, t::length(*vel));
            maxUp = std::max(maxUp, vel->z);
            pos = pos + (*vel) * .016f;
        }
    }
    check(dash.phase == t::FinisherApproach::Arrived && std::abs(pos.y - .30f) <= .06f
        && maxSpeed <= 9.05f && maxUp <= .151f,
          "forward micro-dash arrives accurately within tolerance without vertical launch");

    // Micro-recul doux (mode 7) : vitesse plafonnée <= 3,6 m/s (confort VR) et blocage court (<= 0,14 s) dos au mur.
    t::FinisherApproach retreat;
    check(retreat.beginDash({0, 0, 0}, {0, -.32f, 0}, true), "32cm retreat micro-dash starts cleanly");
    pos = {0, 0, 0};
    maxSpeed = 0.f;
    for (int i = 0; i < 40 && retreat.phase == t::FinisherApproach::Moving; ++i) {
        if (auto vel = retreat.tick(pos, .016f)) {
            maxSpeed = std::max(maxSpeed, t::length(*vel));
            pos = pos + (*vel) * .016f;
        }
    }
    check(retreat.phase == t::FinisherApproach::Arrived && std::abs(pos.y + .32f) <= .06f && maxSpeed <= 3.65f,
          "retreat micro-dash stays gentle (<= 3.6 m/s) and reaches target spacing");

    t::FinisherApproach blockedRetreat;
    check(blockedRetreat.beginDash({0, 0, 0}, {0, -.30f, 0}, true), "blocked retreat starts");
    int ticks = 0;
    while (blockedRetreat.phase == t::FinisherApproach::Moving && ticks < 25) {
        blockedRetreat.tick({0, 0, 0}, .016f);
        ++ticks;
    }
    check(blockedRetreat.phase == t::FinisherApproach::Blocked && ticks <= 12,
          "retreat against a wall behind V aborts swiftly (~0.14 s)");

    // Suivi dynamique de cible en vol (`retarget`) : un PNJ qui recule ou avance pendant un lunge de 3,5 m
    // laisse V atterrir exactement à la distance voulue (<= 8 cm), sans overshoot ni arrivée hors portée.
    for (const float targetDrift : {+.42f, -.38f}) {
        t::FinisherApproach tracked;
        check(tracked.begin({0, 0, 0}, {0, 3.50f, 0}), "tracked lunge starts");
        t::Vector p{0, 0, 0};
        float peakV = 0.f;
        for (int i = 0; i < 60 && tracked.phase == t::FinisherApproach::Moving; ++i) {
            const float u = std::min(1.f, static_cast<float>(i) / 20.f);
            tracked.retarget({0, 3.50f + targetDrift * u, 0});
            if (auto vel = tracked.tick(p, .016f)) {
                peakV = std::max(peakV, t::length(*vel));
                p = p + (*vel) * .016f;
            }
        }
        check(tracked.phase == t::FinisherApproach::Arrived
            && std::abs(p.y - (3.50f + targetDrift)) <= .08f && peakV <= 14.05f,
              "tracked lunge retargets smoothly onto a moving enemy with zero overshoot");
    }

    // Plongeon aérien 3D ciblé VR (mode 8) : depuis un toit (+5,5 m) à 6 m horizontalement vers un ennemi qui bouge.
    t::FinisherApproach dive;
    check(!dive.beginAirDive({0, 0, 0}, {0, 2.f, 4.f}), "air dive rejects upward target > 1.5m");
    check(!dive.beginAirDive({0, 0, 5.f}, {0, 15.f, 0}), "air dive rejects target > 13m horizontally");
    check(dive.beginAirDive({0, 0, 5.5f}, {0, 6.0f, 0.04f}), "3D downward air dive starts cleanly");
    t::Vector dp{0, 0, 5.5f};
    float minVz = 0.f;
    for (int i = 0; i < 80 && dive.phase == t::FinisherApproach::Moving; ++i) {
        const float u = std::min(1.f, static_cast<float>(i) / 30.f);
        dive.retarget({0.6f * u, 6.0f + 0.8f * u, 0.04f});
        if (auto vel = dive.tick(dp, .016f)) {
            minVz = std::min(minVz, vel->z);
            dp = dp + (*vel) * .016f;
        }
    }
    check(dive.phase == t::FinisherApproach::Arrived
        && std::hypot(dp.x - 0.6f, dp.y - 6.8f) <= .25f && std::abs(dp.z - 0.04f) <= .46f
        && minVz < -4.0f,
          "3D air dive descends smoothly, retargets a moving enemy in flight, and lands within strike tolerance");
}

void wallJumpButton() {
    // 1. Saut volontaire (bouton Saut) pendant un wall run : détache la prise, projette hors du mur + haut + tangente.
    t::Climber climber;
    auto frame = approach();
    frame.dt = .02f;
    frame.grounded = false;
    frame.capsule = t::Vector{};
    frame.bodyVelocity = {5.5f, .4f, -1.0f};
    frame.hands[1].velocity = {};
    frame.hands[1].grip = true;
    frame.hands[1].slideRequested = true;
    auto out = climber.update(frame);
    check(out.runningCatch && out.anchors[1], "wallJump fixture catches wall run");
    // Une frame en course avant d'appuyer sur Saut.
    frame.bodyVelocity = *out.bodyVelocity;
    auto next = *out.anchors[1];
    next.point = next.point + out.scrape * frame.dt;
    frame.hands[1].slideSurface = next;
    frame.hands[1].freeTip = next.point;
    out = climber.update(frame);
    check(out.anchors[1] && out.wallSpeed > 3.0f, "wall run running before jump");
    // Pression du bouton Saut : doit projeter hors du mur (normal y = -1) + vers le haut + conserver +X.
    frame.jumpRequested = true;
    out = climber.update(frame);
    check(out.wallJump && !out.backflip && !out.runRelease && out.launch
        && out.actions[1] == t::Action::PullOut && !out.anchors[1] && !out.bodyVelocity,
        "Jump button detaches wall run and emits wallJump launch");
    check(t::dot(*out.launch, Wall.normal) > 3.0f && out.launch->z > 4.0f && out.launch->x > 3.5f,
        "wallJump combines outward normal, upward lift and wall-run tangent");
    // Pendant le verrou de 0,26 s, garder le grip serré ne ré-accroche pas immédiatement au même mur.
    frame.jumpRequested = false;
    frame.hands[1].impact = Wall;
    frame.hands[1].velocity = {0, 1.5f, 0};
    for (int i = 0; i < 10; ++i) {
        const auto air = climber.update(frame);
        check(!air.anchors[1] && !air.launch, "wallJump lockout prevents instant re-grab while grip stays held");
    }
    // Passé le verrou (0,26 s), on peut de nouveau accrocher un autre mur (enchaînement mur à mur).
    for (int i = 0; i < 6; ++i) out = climber.update(frame);
    check(out.anchors[1].has_value(), "after jump lockout the hand can catch another wall");

    // 2. Saut volontaire depuis une prise fixe en l'air (sans wall run) : projette hors du mur + haut.
    t::Climber holdClimber;
    auto holdFrame = approach();
    holdFrame.grounded = false;
    holdClimber.update(holdFrame);
    holdFrame.hands[1].grip = true;
    check(holdClimber.update(holdFrame).anchors[1].has_value(), "stationary hold planted");
    holdFrame.hands[1].impact.reset();
    holdFrame.jumpRequested = true;
    const auto jumpOut = holdClimber.update(holdFrame);
    check(jumpOut.wallJump && jumpOut.launch && t::dot(*jumpOut.launch, Wall.normal) > 3.5f && jumpOut.launch->z > 4.5f,
        "Jump button launches from stationary airborne wall hold");

    // 3. Au sol, Jump ne déclenche pas un wallJump (le saut natif du jeu s'applique).
    t::Climber groundClimber;
    auto groundFrame = approach();
    groundFrame.grounded = true;
    groundClimber.update(groundFrame);
    groundFrame.hands[1].grip = true;
    check(groundClimber.update(groundFrame).anchors[1].has_value(), "grounded hold planted");
    groundFrame.jumpRequested = true;
    check(!groundClimber.update(groundFrame).wallJump, "grounded jump does not emit a wallJump");
}
}

int main() {
    climb();
    jump();
    staggeredRelease();
    contactTiming();
    pullLagAndGroundDash();
    slide();
    wallRunning();
    lateralAndWallPushLaunch();
    backflip();
    ceiling();
    feet();
    alternatingFeet();
    feetDuringAscent();
    plantedAnkleDoesNotSlide();
    ledgeMount();
    finisherApproach();
    finisherDash();
    finisherAirAssist();
    slopedWallLaunch();
    {
        pco::climb_ik::HandleGrip grip;
        const pco::climb_ik::Quaternion baseRot{0,0,0,1};
        t::Vector wrist{};
        auto rotation=baseRot;
        check(!grip.resolve({},baseRot,wrist,rotation),"no uncalibrated wrist snap");
        check(!grip.capture({},baseRot,{1,0,0},baseRot),"reject distant calibration");
        check(grip.capture({1,1,1},baseRot,{1.08f,1,1},baseRot),"initial handle frame");
        check(grip.resolve({.2f,.3f,1},{0,0,.7071068f,.7071068f},wrist,rotation)
            && t::length(wrist-t::Vector{.2f,.38f,1})<.001f && rotation[2]>.7f,"wrist follows an angled stuck blade");
        pco::climb_ik::PairedWrist link;
        const pco::climb_ik::Quaternion id{0,0,0,1};
        auto q=id;
        t::Vector p{.2f,.2f,1};
        for (int i=0;i<9;++i) {
            check(!link.follow(1,10+20*i,{.2f,0,1},id,p,q),"wait for settled grasp");
        }
        check(link.follow(1,190,{.2f,0,1},id,p,q),"support calibrated");
        p = {.35f,.2f,.97f};
        check(link.follow(1,211,{.2f,0,1.1f},{0,0,.7071068f,.7071068f},p,q)
            && t::length(p-t::Vector{0,0,1.1f})<.001f && q[2]>.70f,"support follows lift and twist");
        check(!link.follow(1,490,{.2f,0,1},id,p,q),"stale grasp");
        check(!link.follow(0,510,{.2f,0,1},id,p,q),"change of hand");
        // Prise choisie par les scripts : le poignet vu de l'arme, sans capture. Aussi loin que la pointe d'un katana.
        pco::climb_ik::HandleGrip chosen;
        check(!chosen.set({0,0,1.4f},baseRot) && !chosen.set({0,0,.1f},{0,0,0,0}),"reject an impossible hold");
        check(chosen.set({0,.05f,.7f},{0,0,.7071068f,.7071068f}),"hold a blade far from its handle");
        check(chosen.resolve({1,2,3},{0,0,.7071068f,.7071068f},wrist,rotation)
            && t::length(wrist-t::Vector{.95f,2,3.7f})<.001f && std::abs(rotation[2])>.999f,"wrist placed by the chosen hold");
        // La deuxième main a une place calculée : elle y vient en douceur, même si le port l'a posée à côté du manche.
        pco::climb_ik::PairedWrist seat;
        const pco::climb_ik::Quaternion half{0,0,1,0};
        t::Vector s{.45f,.1f,1};
        auto sq=id;
        check(seat.sit(1,1000,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && t::length(s-t::Vector{.45f,.1f,1})<.001f,"no jump when it starts");
        s={.45f,.1f,1}; sq=id;
        check(seat.sit(1,1060,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && s.x<.40f && s.x>.22f,"half way");
        s={.45f,.1f,1}; sq=id;
        check(seat.sit(1,1130,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && t::length(s-t::Vector{.2f,-.1f,1})<.001f
            && std::abs(sq[2])>.999f,"then on the handle");
        s={.45f,.1f,1}; sq=id;
        check(seat.sit(1,1140,{0,-.1f,0},half,{.2f,0,1},{0,0,.7071068f,.7071068f},s,sq)
            && t::length(s-t::Vector{.3f,0,1})<.001f,"and it turns with the leading hand");
        s={.9f,.1f,1}; sq=id;
        check(!seat.sit(1,1150,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && t::length(s-t::Vector{.9f,.1f,1})<.001f,"too far to hold");
        s={.45f,.1f,1}; sq=id;
        check(seat.sit(1,1160,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && s.x>.44f,"coming back is smooth too");
        // Une rotation illisible en cours de prise ne doit pas compter dans la
        // durée de fermeture ni provoquer un saut au retour du suivi.
        s={.45f,.1f,1}; sq=id;
        check(!seat.sit(1,1220,{0,-.1f,0},{0,0,0,0},{.2f,0,1},id,s,sq),"reject a lost support pose");
        check(seat.sit(1,1290,{0,-.1f,0},half,{.2f,0,1},id,s,sq) && s.x>.44f,"support recovers without snapping");
        check(seat.sit(0,1320,{0,.1f,0},half,{.2f,0,1},id,s,sq) && s.x>.44f,"hand transfer restarts the blend");
        for (int i=1;i<=360;++i) {
            const float twist=i*0.00872664626f;
            const pco::climb_ik::Quaternion hand{0,0,std::sin(twist),std::cos(twist)};
            const t::Vector origin{.20f,.1f,1.f+.25f*std::sin(2*twist)};
            const t::Vector goal=origin+t::Vector{-.13f*std::sin(2*twist),.13f*std::cos(2*twist),0};
            s=goal+t::Vector{.03f,0,-.07f}; sq=id;
            check(seat.sit(0,1320+11*i,{0,.13f,0},id,origin,hand,s,sq),"continuous support during a full turn");
            if (i>=11) check(t::length(s-goal)<.0001f,"support stays on the rotating hilt");
        }
        const t::Vector a{0,.3f,0},b{0,0,-.25f},goal{-.12f,.33f,-.2f};
        auto aim=pco::climb_ik::alignSupport({},a,a+b,goal,0);
        check(aim && t::length(pco::climb_ik::rotated((*aim)[0].data(),a)
              +pco::climb_ik::rotated((*aim)[1].data(),b)-goal)<.001f,"bend elbow to reach pommel");
        auto pull=pco::climb_ik::alignSupport({},a,a+b,{.1f,.26f,-.41f},1);
        check(pull && t::length(pco::climb_ik::rotated((*pull)[0].data(),a)
              +pco::climb_ik::rotated((*pull)[1].data(),b)-t::Vector{.1f,.26f,-.41f})<.001f,"grip a low knife");
        auto limit=pco::climb_ik::alignSupport({},a,a+b,{0,0,-.7f},1);
        check(limit && t::length(pco::climb_ik::rotated((*limit)[0].data(),a)
              +pco::climb_ik::rotated((*limit)[1].data(),b))<.55f,"never stretch the arm during a pull");
        check(!pco::climb_ik::alignSupport({},a,a+b,{1,2,3},1),"reject unreachable target");
    }
    bladeConstraint();
    physxProbe();
    physxBladeMath();
    wallJumpButton();
    std::puts("Mantis traversal model: grip, traction, slide, launch, foot targets, ledge mounting, blade holds, combo micro-dashes and PhysX Phase 1 math passed.");
}
