#include "wall_pose.hpp"
#include "call_relay.hpp"

#include <cstdio>
#include <cstdlib>
#include <span>
#include <string_view>

// Les poses exportées sont écrites comme de simples tableaux : `std::array` y désigne ici un tableau C.
namespace pco::victim {
struct JointPose { float position[3]; float rotation[4]; };
namespace std { template<typename T, size_t N> using array = T[N]; }
}
#include "Anim/PcoVictimTracks.generated.hpp"

namespace b = pco::body;
namespace tr = pco::victim::tracks;
using pco::Bone;
using b::Vector;
namespace {
void check(bool ok, const char* message) {
    if (ok) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}
float apart(Vector a, Vector c) { return pco::traversal::length(a-c); }
float turned(const b::Quaternion& a, const b::Quaternion& c) {
    const float d = std::abs(a[0]*c[0]+a[1]*c[1]+a[2]*c[2]+a[3]*c[3]);
    return 2.f*std::acos(std::min(1.f, d));
}

// Vraies poses du jeu (homme, homme costaud, femme), avec la racine devant.
b::Skeleton skeleton() {
    b::Skeleton rig;
    rig.parents.push_back(-1);
    const auto find = [](std::string_view name) {
        if (name == "Root") return 0;
        for (size_t i = 0; i < tr::JointCount; ++i) if (name == tr::Joints[i]) return static_cast<int>(i)+1;
        return -1;
    };
    for (const char* parent : tr::Parents) rig.parents.push_back(static_cast<int16_t>(find(parent)));
    const char* names[] = {"Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"};
    for (size_t i = 0; i < b::TouchedBones; ++i) rig.touched[i] = find(names[i]);
    return rig;
}
std::vector<Bone> pose(const tr::Frame& frame) {
    std::vector<Bone> bones(tr::JointCount+1);
    for (auto& bone : bones) bone = {{0,0,0,0}, {0,0,0,1}, {1,1,1,1}};
    for (size_t i = 0; i < tr::JointCount; ++i) {
        std::ranges::copy(frame[i].position, bones[i+1].position);
        std::ranges::copy(frame[i].rotation, bones[i+1].rotation);
    }
    return bones;
}
Vector at(const b::Skeleton& rig, const std::vector<Bone>& bones, int bone) { return b::placeOf(rig, bones.data(), bone)->p; }

void wallPoses() {
    const auto rig = skeleton();
    b::WallRig wall;
    wall.find([&](const char* name) {
        for (size_t i = 0; i < tr::JointCount; ++i) if (std::string_view(tr::Joints[i]) == name) return static_cast<int>(i)+1;
        return -1;
    });
    check(wall.valid(rig), "upper chains found");
    // Mêmes repères sur les poses du jeu. Une pose en garde ne doit pas
    // transmettre sa torsion au coude quand la main vient prendre le katana.
    // `turn` : corps de face, puis presque de profil des deux côtés.
    const std::span<const tr::Frame> clips[]={tr::MAHit,tr::MBHit,tr::WAHit};
    size_t tested=0,released=0;
    float worst=0.f;
    for(const float body:{0.f,1.4f,-1.4f}) for(const auto clip:clips) for(const auto& frame:clip) {
        auto initial=pose(frame);
        auto& hips=initial[static_cast<size_t>(rig.hips())].rotation;
        const float turn[4]={0,0,std::sin(body*.5f),std::cos(body*.5f)};
        std::ranges::copy(pco::multiply(turn,hips),hips);
        for(const float angle:{-.70f,0.f,.70f}) for(const float effort:{0.f,1.f}) {
            auto bones=initial;
            const auto chest=at(rig,bones,wall.index[1]);
            const Vector axis{std::sin(angle),std::cos(angle),0};
            const b::WallCommand cmd{chest+axis*(.19f+.035f*effort),axis,{1,1},.7f,effort};
            b::WallMemory mem;
            const auto gaps=mem.apply(rig,wall,bones.data(),cmd,1.f);
            for(size_t j=0;j<2;++j) {
                const auto& fore=bones[static_cast<size_t>(wall.index[4+4*j])];
                const auto& hand=bones[static_cast<size_t>(wall.index[5+4*j])];
                ++tested;
                if(gaps[j]<0.f) {++released;check(body!=0.f,"a body facing the blade keeps both hands on it");continue;}
                check(std::isfinite(gaps[j]),"finite palm measurement");
                worst=std::max(worst,gaps[j]);
                if(gaps[j]>.02f) continue;   // main en train de lâcher : mélange avec l'animation
                check(std::hypot(fore.rotation[0],fore.rotation[1])<.001f && fore.rotation[2]<=0.f
                      && fore.rotation[3]>=.34f, "elbow bends only on local -Z, below 141 degrees");
                check(pco::climb_ik::rotated(hand.rotation,{1,0,0}).x>.55f,"wrist deflection under 57 degrees");
                check(std::abs(std::atan(hand.rotation[0]/hand.rotation[3]))<.78f,"bounded wrist twist");
            }
            if(gaps[0]<0.f && gaps[1]<0.f) check(false,"at least one hand stays on the blade");
            mem.restore(wall,bones.data());
            check(std::memcmp(bones.data(),initial.data(),bones.size()*sizeof(Bone))==0,"release gives back every bone");
        }
    }
    std::printf("Wall: %zu hands, %zu released, max palm residual %.2f cm\n",tested,released,worst*100.f);
    for (const auto* frame : {&tr::MAHit[0], &tr::MBHit[0], &tr::WAHit[0]}) {
        auto bones=pose(*frame);
        auto rest=bones;
        const auto chest=at(rig,rest,wall.index[1]);
        b::WallCommand cmd{chest+Vector{0,.17f,0}, {0,1,0}, {1,1}, .9f,.6f};
        b::WallMemory mem;
        auto gaps=mem.apply(rig,wall,bones.data(),cmd,1.f);
        check(gaps[0]>=0 && gaps[1]>=0 && gaps[0]<.16f && gaps[1]<.16f, "both palms reach a nearby blade");
        const auto once=bones;
        for(int i=0;i<60;++i) mem.apply(rig,wall,bones.data(),cmd,1.f);
        check(std::memcmp(once.data(),bones.data(),bones.size()*sizeof(Bone))==0,"no wall drift");
        mem.restore(wall,bones.data());
        check(std::memcmp(rest.data(),bones.data(),bones.size()*sizeof(Bone))==0,"wall release restores pose");
        cmd.grip[0]=0;
        mem.apply(rig,wall,bones.data(),cmd,1.f);
        check(std::memcmp(&rest[static_cast<size_t>(wall.index[4])],&bones[static_cast<size_t>(wall.index[4])],sizeof(Bone))==0,"left arm spared");
        check(std::abs(apart(at(rig,rest,wall.index[7]),at(rig,rest,wall.index[8]))-
                       apart(at(rig,bones,wall.index[7]),at(rig,bones,wall.index[8])))<.001f,"right arm not stretched");
        cmd.point.x=NAN;
        check(!cmd.valid(),"nonfinite wall request refused");
    }
}

void poses() {
    const auto rig = skeleton();
    check(rig.valid(), "the captured human skeleton is accepted");
    auto wrong = rig;
    std::swap(wrong.touched[2], wrong.touched[5]);
    check(!wrong.valid(), "crossed legs in the bone list are refused");

    const std::span<const tr::Frame> clips[] = {tr::MAHit, tr::MBHit, tr::WAHit};
    const b::Command moves[] = {
        {{.12f,0,0}, {}}, {{-.20f,.05f,0}, {}}, {{0,-.25f,0}, {}}, {{0,.18f,-.12f}, {}}, {{0,0,-.30f}, {}},
        {{.08f,0,0}, {{{-.25f,0,0}, {0,0,0}}}}, {{0,-.05f,0}, {{{0,.22f,0}, {0,-.08f,.10f}}}},
    };
    for (const auto clip : clips) for (size_t f = 0; f < clip.size(); f += 9) for (const auto& move : moves) {
        const auto rest = pose(clip[f]);
        auto bones = rest;
        const auto lowered = b::solve(rig, bones.data(), move);
        check(lowered.has_value(), "a standing pose can be moved");
        const auto hipsWas = at(rig, rest, rig.hips()), hips = at(rig, bones, rig.hips());
        check(std::abs(hips.x-hipsWas.x-move.hips.x) < 1e-3f && std::abs(hips.y-hipsWas.y-move.hips.y) < 1e-3f,
              "the hips go where they are sent");
        check(hips.z <= hipsWas.z+1e-3f && hips.z >= hipsWas.z-b::MaxHipDrop-1e-3f && std::abs(hipsWas.z-hips.z-*lowered) < 1e-3f,
              "they only go down, and no further than bent knees");
        for (int side = 0; side < 2; ++side) {
            const auto foot = at(rig, bones, rig.foot(side));
            const auto wanted = at(rig, rest, rig.foot(side))+move.feet[static_cast<size_t>(side)];
            check(apart(foot, wanted) < .012f, "the feet stay planted, or go where the step puts them");
            check(turned(b::placeOf(rig, bones.data(), rig.foot(side))->q, b::placeOf(rig, rest.data(), rig.foot(side))->q) < .01f,
                  "the soles stay flat");
            check(std::abs(apart(at(rig, bones, rig.upper(side)), at(rig, bones, rig.shin(side)))
                          -apart(at(rig, rest, rig.upper(side)), at(rig, rest, rig.shin(side)))) < 1e-3f, "bones keep their length");
        }
        for (size_t i = 0; i < bones.size(); ++i) {
            const bool ours = std::find(rig.touched.begin(), rig.touched.end(), static_cast<int>(i)) != rig.touched.end();
            if (!ours) check(std::memcmp(&bones[i], &rest[i], sizeof(Bone)) == 0, "no other bone is written");
        }
    }
    // Sans demande, la pose du jeu ne bouge pas de façon visible.
    for (const auto clip : clips) {
        const auto rest = pose(clip[0]);
        auto bones = rest;
        check(b::solve(rig, bones.data(), {}).has_value(), "a null move is accepted");
        for (int side = 0; side < 2; ++side)
            check(apart(at(rig, bones, rig.shin(side)), at(rig, rest, rig.shin(side))) < .02f, "a null move leaves the knees");
    }
    // Le genou plie vers l'avant, sans à-coup d'une image à l'autre.
    const auto rest = pose(tr::MAHit[0]);
    Vector previous[2]{at(rig, rest, rig.shin(0)), at(rig, rest, rig.shin(1))};
    for (int i = 1; i <= 60; ++i) {
        auto bones = rest;
        check(b::solve(rig, bones.data(), {{0,0,-.005f*static_cast<float>(i)}, {}}).has_value(), "a crouch is accepted");
        for (int side = 0; side < 2; ++side) {
            const auto knee = at(rig, bones, rig.shin(side));
            check(apart(knee, previous[side]) < .05f, "the knee never jumps");
            previous[side] = knee;
        }
    }
    // Corps un peu plus grand ou plus petit : mêmes pieds plantés. Os déformé : refusé.
    for (const float size : {.94f, 1.08f}) {
        auto tall = rest;
        for (int k = 0; k < 3; ++k) tall[0].scale[k] = size;
        const auto before = tall;
        check(b::solve(rig, tall.data(), {{.12f,-.05f,-.08f}, {}}).has_value(), "a scaled body can be moved");
        check(std::abs(at(rig, tall, rig.hips()).x-at(rig, before, rig.hips()).x-.12f) < 1e-3f
              && apart(at(rig, tall, rig.foot(0)), at(rig, before, rig.foot(0))) < .012f
              && apart(at(rig, tall, rig.foot(1)), at(rig, before, rig.foot(1))) < .012f, "a scaled body keeps its feet");
    }
    auto flat = rest;
    flat[static_cast<size_t>(rig.hips())].scale[1] = .4f;
    check(!b::solve(rig, flat.data(), {{.1f,0,0}, {}}), "a squashed bone is refused");
    // Pose corrompue : refusée et laissée telle quelle.
    auto bad = rest;
    bad[static_cast<size_t>(rig.upper(0))].rotation[0] = std::nanf("");
    const auto copy = bad;
    check(!b::solve(rig, bad.data(), {{.1f,0,0}, {}}) && std::memcmp(bad.data(), copy.data(), bad.size()*sizeof(Bone)) == 0,
          "a broken pose is left alone");
}

// Ennemi soulevé : tout le corps monte du même pas, et les jambes pendent sans s'allonger.
void lifted() {
    const auto rig = skeleton();
    const std::span<const tr::Frame> clips[] = {tr::MAHit, tr::MBHit, tr::WAHit};
    for (const auto clip : clips) for (size_t f = 0; f < clip.size(); f += 9) {
        const auto rest = pose(clip[f]);
        for (const float hang : {0.f, .4f, 1.f}) for (const float lift : {.12f, .30f, .50f}) {
            auto bones = rest;
            const b::Command move{{.30f,-.35f,lift}, {{{.30f,-.30f,lift}, {.30f,-.30f,lift}}}, hang};
            const auto lowered = b::solve(rig, bones.data(), move);
            check(lowered.has_value() && *lowered < .12f, "a lifted body does not sink");
            const auto was = at(rig, rest, rig.hips()), hips = at(rig, bones, rig.hips());
            check(std::abs(hips.z-was.z-lift+*lowered) < 1e-3f && std::abs(hips.x-was.x-.30f) < 1e-3f, "the hips rise by the lift");
            for (int side = 0; side < 2; ++side) {
                const auto foot = at(rig, bones, rig.foot(side)), ground = at(rig, rest, rig.foot(side));
                check(foot.z > ground.z+.05f, "both feet leave the ground");
                check(std::abs(apart(at(rig, bones, rig.upper(side)), at(rig, bones, rig.shin(side)))
                              -apart(at(rig, rest, rig.upper(side)), at(rig, rest, rig.shin(side)))) < 1e-3f, "a hanging leg keeps its length");
                if (hang == 1.f && lift >= .25f) {
                    const auto hip = at(rig, bones, rig.upper(side));
                    check(std::hypot(foot.x-hip.x, foot.y-hip.y) < .32f && foot.z < hip.z-.45f, "a hanging leg is under its hip");
                    const auto tip = turned(b::placeOf(rig, bones.data(), rig.foot(side))->q, b::placeOf(rig, rest.data(), rig.foot(side))->q);
                    check(std::abs(tip-b::ToeDrop) < .01f, "its toes point down");
                }
            }
        }
    }
    const auto one = b::limited({{0,0,.5f}, {{{0,0,.5f}, {0,0,0}}}, 1.f});
    check(one.feet[0].z == b::MaxFootLift && one.hips.z == 0.f && one.hang == 0.f, "one foot up is a step, not a lift");
    const auto high = b::limited({{0,0,3}, {{{0,0,3}, {0,0,3}}}, 4.f});
    check(high.hips.z == b::MaxLift && high.feet[0].z == b::MaxLift && high.hang == 1.f, "the lift is bounded");
    const auto walked = b::limited({{.9f,0,0}, {{{.5f,0,0}, {.5f,0,0}}}});
    check(std::abs(walked.hips.x-.8f) < 1e-4f, "after a step the hips lean from the new stance");
}

void retained() {
    const auto rig = skeleton();
    const auto rest = pose(tr::MAHit[0]), later = pose(tr::MAHit[9]);
    const b::Command move{{.10f,0,0}, {}}, further{{.16f,0,0}, {}};
    b::Retained memory;
    auto bones = rest;
    check(memory.apply(rig, bones.data(), move).has_value(), "first pass");
    const auto once = bones;
    for (int i = 0; i < 5; ++i) check(memory.apply(rig, bones.data(), move).has_value(), "the same pose again");
    check(std::memcmp(bones.data(), once.data(), bones.size()*sizeof(Bone)) == 0, "a pose served again is not moved twice");
    check(memory.apply(rig, bones.data(), further).has_value(), "a new demand on the same pose");
    check(std::abs(at(rig, bones, rig.hips()).x-at(rig, rest, rig.hips()).x-.16f) < 1e-3f, "it starts again from the game's pose");
    auto elsewhere = bones;
    check(memory.apply(rig, elsewhere.data(), move).has_value()
          && std::abs(at(rig, elsewhere, rig.hips()).x-at(rig, rest, rig.hips()).x-.10f) < 1e-3f, "also once copied to another buffer");
    // Animation fraîche sur une seule jambe : le reste est rendu, la nouveauté gardée.
    const auto fresh = static_cast<size_t>(rig.shin(0));
    bones[fresh] = later[fresh];
    memory.restore(rig, bones.data());
    for (const int bone : rig.touched) {
        const auto i = static_cast<size_t>(bone);
        check(std::memcmp(bones[i].rotation, (i == fresh ? later : rest)[i].rotation, sizeof(bones[i].rotation)) == 0,
              "a partly refreshed pose keeps what is new");
    }
    bones = later;
    memory.restore(rig, bones.data());
    check(std::memcmp(bones.data(), later.data(), bones.size()*sizeof(Bone)) == 0, "a new pose is never replaced by an old one");

    check(b::fade(1000, 990, 0) == 1.f && b::fade(1250, 990, 0) == 1.f, "a command holds between two script frames");
    check(b::fade(1400, 1000, 0) < 1.f && b::fade(1600, 1000, 0) == 0.f, "a silent script lets go by itself");
    check(b::fade(1100, 1000, 1000) < .6f && b::fade(1200, 1000, 1000) == 0.f, "a release takes two tenths of a second");
}

void* seenFirst; void* seenSecond; void* seenReturn; int worked;
void work(void* first, void* second) { seenFirst = first; seenSecond = second; ++worked; }

// Un faux appel du jeu, et un autre mod qui contrôle l'adresse de retour comme le port.
void callRelay() {
    auto* code = static_cast<uint8_t*>(VirtualAlloc(nullptr, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_EXECUTE_READWRITE));
    check(code != nullptr, "executable test page");
    const uint8_t target[] = {0x48,0x8b,0x04,0x24, 0x48,0xb9,0,0,0,0,0,0,0,0, 0x48,0x89,0x01, 0x48,0x8b,0xc2, 0xc3}; // rax=[rsp]; mov rcx,&seenReturn; mov [rcx],rax; mov rax,rdx; ret
    std::memcpy(code+256, target, sizeof(target));
    void* slot = &seenReturn;
    std::memcpy(code+256+6, &slot, sizeof(slot));
    // Même alignement que dans le jeu : l'instruction commence à 2 modulo 8.
    uint8_t* site = code+64+10;
    const uint8_t enter[] = {0x48,0x83,0xec,0x28}, leave[] = {0x48,0x83,0xc4,0x28,0xc3};
    std::memcpy(site-sizeof(enter), enter, sizeof(enter));
    site[0] = 0xe8;
    const auto displacement = static_cast<int32_t>(code+256-(site+5));
    std::memcpy(site+1, &displacement, sizeof(displacement));
    std::memcpy(site+5, leave, sizeof(leave));
    const auto call = reinterpret_cast<void* (*)(void*, void*)>(site-sizeof(enter));
    int a = 0, c = 0;
    check(call(&a, &c) == &c && seenReturn == site+5 && worked == 0, "the call before the relay");
    pco::CallRelay relay;
    check(!relay.install(site, code+300, &work) && !relay.install(site+1, code+256, &work), "another target or site is refused");
    check(relay.install(site, code+256, &work) && relay.installed(), "the relay is installed");
    check(call(&a, &c) == &c && worked == 1 && seenFirst == &a && seenSecond == &c, "our work runs with the game's arguments");
    check(seenReturn == site+5, "the game's return address is untouched");
    check(relay.remove() && call(&c, &a) == &a && worked == 1, "removal gives the call back");
    uint8_t* crossing = code+512+5;
    crossing[0] = 0xe8;
    const auto reach = static_cast<int32_t>(code+256-(crossing+5));
    std::memcpy(crossing+1, &reach, sizeof(reach));
    check(!relay.install(crossing, code+256, &work), "a call that cannot change in one write is refused");
}
}

int main() {
    wallPoses();
    poses();
    lifted();
    retained();
    callRelay();
    std::puts("Enemy hips: planted feet, bent knees, lifted bodies, reused poses and the call relay passed.");
}
