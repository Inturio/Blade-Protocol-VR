#pragma once
#include "body_pose.hpp"

namespace pco::body {
// Repère du personnage, Y vers l'avant. Les deux poignets visent des points distincts.
struct WallCommand {
    Vector point{}, out{};
    std::array<float,2> grip{};
    float look{}, effort{};
    bool valid() const {
        return traversal::finite(point) && traversal::length(point)<4.f && traversal::finite(out)
            && std::abs(traversal::length(out)-1.f)<.02f && std::isfinite(look) && std::isfinite(effort)
            && std::isfinite(grip[0]) && std::isfinite(grip[1]);
    }
};

struct WallRig {
    // tête, thorax (repère), deux groupes clavicule / bras / avant-bras / main et phalanges
    static constexpr size_t Count=35;
    std::array<int,Count> index{};
    template<class Find> void find(Find get) {
        constexpr const char* names[Count]={
            "Head","Spine3","LeftShoulder","LeftArm","LeftForeArm","LeftHand",
            "RightShoulder","RightArm","RightForeArm","RightHand",
            "LeftHandIndex1","LeftHandIndex2","LeftHandIndex3","LeftHandMiddle1","LeftHandMiddle2","LeftHandMiddle3",
            "LeftHandRing1","LeftHandRing2","LeftHandRing3","LeftHandPinky1","LeftHandPinky2","LeftHandPinky3",
            "RightHandIndex1","RightHandIndex2","RightHandIndex3","RightHandMiddle1","RightHandMiddle2","RightHandMiddle3",
            "RightHandRing1","RightHandRing2","RightHandRing3","RightHandPinky1","RightHandPinky2","RightHandPinky3","Spine1"};
        for(size_t i=0;i<Count;++i) index[i]=get(names[i]);
    }
    bool valid(const Skeleton& rig) const {
        for(size_t i=0;i<Count;++i) {
            if(index[i]<0 && i>=10 && i<34) continue;
            if(index[i]<0 || static_cast<size_t>(index[i])>=rig.parents.size()) return false;
            if(i>=10 && i<34 && !rig.below(index[i],index[i<22?5:9])) return false;
        }
        for(size_t i=2;i<10;++i)
            if(!rig.below(index[i],index[i==2 || i==6 ? 1 : i-1])) return false;
        return rig.below(index[0],index[1]) && rig.below(index[1],index[34]);
    }
};

// Le coude des trois squelettes de référence ne fléchit que sur -Z local.
// Construire le repère du bras à partir de la direction ET du plan de flexion.
inline Vector wallUnit(Vector v,Vector fallback) {
    const auto len=traversal::length(v);
    return len>.0001f ? v*(1.f/len) : fallback;
}

inline Quaternion wallFrame(Vector x, Vector z) {
    const auto q=climb_ik::turnBetween({1,0,0},x);
    const auto current=climb_ik::rotated(q.data(),{0,0,1});
    const float a=.5f*std::atan2(traversal::dot(x,traversal::cross(current,z)),traversal::dot(current,z));
    const Quaternion roll{std::sin(a),0,0,std::cos(a)};
    return multiply(q.data(),roll.data());
}

inline Quaternion wallWrist(Quaternion q) {
    // Séparer la rotation autour de l'avant-bras de la déviation du poignet.
    if(q[3]<0.f) for(auto& k:q) k=-k;
    const float half=std::atan2(q[0],q[3]);
    const Quaternion undo{-std::sin(half),0,0,std::cos(half)};
    auto swing=multiply(q.data(),undo.data());
    constexpr float maxHalf=.49f;
    if(swing[3]<std::cos(maxHalf)) {
        const float k=std::sin(maxHalf)/std::max(.0001f,std::hypot(swing[1],swing[2]));
        swing={0,swing[1]*k,swing[2]*k,std::cos(maxHalf)};
    }
    const float t=std::clamp(half,-.77f,.77f);
    const Quaternion twist{std::sin(t),0,0,std::cos(t)};
    return multiply(swing.data(),twist.data());
}

struct WallArm {
    Quaternion arm{},fore{},hand{};
    float gap{};   // m : ce qui manque à la paume pour toucher la lame
    bool valid{};
};

// Centre de prise entre les métacarpiens. Le décalage longitudinal du socket
// WeaponLeft/Right dépend de l'arme et ne correspond pas au milieu de la paume.
inline Vector wallPalm(float sign) { return {-sign*.080f,0,sign*.023f}; }

// Distance épaule-poignet au coude plié à fond (139 degrés).
inline float wallLeastSpan(float l,float r) { return std::sqrt(l*l+r*r+2.f*l*r*std::cos(2.43f)); }

inline WallArm wallArm(Vector shoulder,Vector contact,Vector out,Vector right,float sign,float l,float r) {
    using namespace traversal;
    WallArm result{};
    const auto exterior=right*sign;
    const auto localPalm=wallPalm(sign);
    const auto fingers=wallUnit(onPlane(Up-exterior*.58f,out),exterior*(-1.f));
    auto palm=fingers*.080f+cross(fingers,out)*(.023f*sign);
    const float minSpan=wallLeastSpan(l,r);
    // Résoudre d'abord le poignet, puis réinjecter son orientation contrainte
    // dans la cible. Aucun déplacement de la main hors de la chaîne du bras.
    for(int pass=0;pass<4;++pass) {
        const auto delta=contact-palm-shoulder;
        const float d=length(delta);
        if(d<.01f) return {};
        const auto dir=delta*(1.f/d);
        const float span=std::clamp(d,minSpan,.985f*(l+r));
        const auto target=dir*span;
        const auto pole=wallUnit(onPlane(exterior*.82f-Up-out*.25f,dir),wallUnit(onPlane(exterior,dir),{}));
        if(length(pole)<.5f) return {};
        const float mid=(l*l-r*r+span*span)/(2.f*span);
        const auto elbow=dir*mid+pole*std::sqrt(std::max(0.f,l*l-mid*mid));
        const auto upper=elbow*(1.f/l);
        const auto fore=(target-elbow)*(1.f/r);
        const auto z=wallUnit(cross(fore,upper),{});
        if(length(z)<.5f) return {};
        result.arm=wallFrame(upper*(-sign),z);
        const float angle=-.5f*std::acos(std::clamp(dot(upper,fore),-1.f,1.f));
        result.fore={0,0,std::sin(angle),std::cos(angle)};
        const auto foreWorld=multiply(result.arm.data(),result.fore.data());
        const auto distal=wallUnit(onPlane(fore+fingers*.65f,out),fingers);
        const auto handWorld=wallFrame(distal*(-sign),cross(distal,out));
        result.hand=wallWrist(multiply(inverse(foreWorld.data()).data(),handWorld.data()));
        const auto wrist=multiply(foreWorld.data(),result.hand.data());
        palm=climb_ik::rotated(wrist.data(),localPalm);
        result.gap=length(target+palm-(contact-shoulder));
    }
    result.valid=true;
    return result;
}

// Place de la main le long de la lame : celle voulue si la paume y arrive, sinon la plus proche
// que le bras atteint sans s'allonger ni plier le coude plus qu'un vrai.
inline float wallPlace(Vector shoulder,const WallCommand& cmd,Vector right,float sign,float l,float r,float wanted) {
    const auto missing=[&](float at) {
        const auto arm=wallArm(shoulder,cmd.point+cmd.out*at,cmd.out,right,sign,l,r);
        return arm.valid ? arm.gap : 1.f;
    };
    constexpr float Touch=.008f, Step=.03f;
    if(missing(wanted)<=Touch) return wanted;
    float best=wanted, shift=1.f;
    for(const float way:{1.f,-1.f}) {
        const float limit=way>0.f ? .18f : .09f;
        for(float d=Step;d<=limit+.001f;d+=Step) {
            if(missing(wanted+way*d)>Touch) continue;
            float no=d-Step, yes=d;
            for(int i=0;i<5;++i) {const float mid=(no+yes)*.5f;(missing(wanted+way*mid)<=Touch ? yes : no)=mid;}
            if(yes<shift) {shift=yes;best=wanted+way*yes;}
            break;
        }
    }
    return best;
}

// Ne conserver que les rotations écrites. Jamais de déplacement des os ni de correction des longueurs.
struct WallMemory {
    struct Frame {
        bool used{};
        std::array<Quaternion,WallRig::Count> before{},after{};
    };
    std::array<Frame,4> history{};
    size_t cursor{};
    void restore(const WallRig& wall,Bone* bones) const {
        for(size_t i=0;i<WallRig::Count;++i) {
            if(wall.index[i]<0) continue;
            auto& rot=bones[wall.index[i]].rotation;
            for(size_t n=1;n<=history.size();++n) {
                const auto& f=history[(cursor+history.size()-n)%history.size()];
                if(f.used && std::memcmp(rot,f.after[i].data(),sizeof(rot))==0) {
                    std::memcpy(rot,f.before[i].data(),sizeof(rot));
                    break;
                }
            }
        }
    }
    std::array<float,2> apply(const Skeleton& rig,const WallRig& wall,Bone* bones,const WallCommand& cmd,float weight) {
        using traversal::length;
        using climb_ik::turnBetween;
        std::array<float,2> gaps{-1,-1};
        if(!cmd.valid() || !wall.valid(rig)) return gaps;
        restore(wall,bones);
        auto& f=history[cursor++%history.size()];
        f.used=false;
        const auto& id=wall.index;
        auto save=[&](auto& dest) {
            for(size_t i=0;i<id.size();++i) if(id[i]>=0)
                std::memcpy(dest[i].data(),bones[id[i]].rotation,sizeof(bones[0].rotation));
        };
        save(f.before);
        auto turn=[&](size_t i,const Quaternion& world,float t) {
            const auto parent=placeOf(rig,bones,rig.parents[static_cast<size_t>(id[i])]);
            if(!parent) return;
            const auto q=multiply(inverse(parent->q.data()).data(),world.data());
            if(!climb_ik::unitRotation(q)) return;
            Pose a{},b{};
            std::ranges::copy(f.before[i],a.rotation);
            std::ranges::copy(q,b.rotation);
            const auto result=blend(a,b,std::clamp(t,0.f,1.f));
            std::ranges::copy(result.rotation,bones[id[i]].rotation);
        };
        const auto at=[&](size_t i){return placeOf(rig,bones,id[i]);};
        const float effort=std::clamp(cmd.effort,0.f,1.f);
        // Redresser la colonne par rapport à la verticale avant de résoudre les deux bras.
        if(const auto spine=at(34)) {
            if(const auto chest=at(1)) {
                const Vector upright{.026f*effort,.08f+.16f*effort,1.f};
                auto straighten=turnBetween(chest->p-spine->p,upright);
                const float amount=std::min(1.f, .32f/std::max(.01f,std::acos(std::clamp(straighten[3],0.f,1.f))));
                turn(34,multiply(straighten.data(),spine->q.data()),amount*weight*ease(cmd.look*2.f+cmd.grip[0]+cmd.grip[1]));
            }
        }
        // Garder le torse face à la lame même lorsqu'une animation de tir
        // passe de profil. Le lacet ne s'annule plus à 90 degrés.
        const auto ls=at(3), rs=at(7), pivot=at(34);
        if(ls && rs && pivot) {
            const auto across=rs->p-ls->p;
            const auto toward=cmd.point+cmd.out*.32f-(ls->p+rs->p)*.5f;
            const float facing=across.x*toward.y-across.y*toward.x;
            const float lateral=across.x*toward.x+across.y*toward.y;
            const float yaw=std::atan2(-lateral,facing);
            const float gain=ease(std::hypot(toward.x,toward.y)/.18f)*weight*ease(cmd.grip[0]+cmd.grip[1]);
            const float angle=std::clamp(yaw,-1.22f,1.22f)*gain;
            // Répartir la torsion entre la taille et le thorax, comme un vrai dos.
            const auto twist=[](float a){return Quaternion{0,0,std::sin(a*.5f),std::cos(a*.5f)};};
            turn(34,multiply(twist(angle*.55f).data(),pivot->q.data()),1.f);
            if(const auto thorax=at(1)) turn(1,multiply(twist(angle*.45f).data(),thorax->q.data()),1.f);
        }
        if(const auto head=at(0)) {
            const Vector aim=cmd.point-head->p;
            const float pitch=std::clamp(std::atan2(aim.z,std::max(.10f,std::hypot(aim.x,aim.y))),-.63f,.12f);
            const Vector gaze{std::clamp(aim.x,-.20f,.20f),std::cos(pitch),std::sin(pitch)};
            const auto tilt=turnBetween({0,1,0},gaze);
            turn(0,multiply(tilt.data(),head->q.data()),cmd.look*weight);
        }
        const auto a=at(3), b=at(7);
        if(!a || !b || length(b->p-a->p)<.1f) {save(f.after);f.used=true;return gaps;}
        const Vector right=(b->p-a->p)*(1.f/length(b->p-a->p));
        float firstHand=0.f,firstGrip=0.f;
        for(size_t side=0;side<2;++side) {
            float g=std::clamp(cmd.grip[side]*weight,0.f,1.f);
            if(g<=0.f) continue;
            const size_t j=2+side*4;
            const float sign=side?1.f:-1.f;
            const auto shoulder=at(j), origin=at(j+1);
            if(!shoulder || !origin) continue;
            const auto reach=origin->p-shoulder->p;
            const auto shrug=turnBetween(reach,reach+Vector{0,.028f+.027f*effort,.024f*effort});
            turn(j,multiply(shrug.data(),shoulder->q.data()),g);
            const auto u=at(j+1), e=at(j+2), h=at(j+3);
            if(!u || !e || !h) continue;
            const float l=length(e->p-u->p),r=length(h->p-e->p);
            if(l<.12f || r<.12f || l>.65f || r>.65f) continue;
            // La main droite se tient devant la gauche, vers la garde.
            const float wanted=side ? std::max(.108f,(firstHand+.095f)*firstGrip) : 0.f;
            const float place=wallPlace(u->p,cmd,right,sign,l,r,wanted);
            if(!side) {firstHand=place;firstGrip=ease(g);}
            const auto contact=cmd.point+cmd.out*place;
            const auto arm=wallArm(u->p,contact,cmd.out,right,sign,l,r);
            if(!arm.valid) continue;
            // Main hors d'atteinte (corps presque de dos) : elle lâche la lame au lieu de flotter à côté.
            const float reachable=1.f-ease((arm.gap-.025f)/.055f);
            g*=reachable;
            if(g<=0.f) continue;
            const auto parent=placeOf(rig,bones,rig.parents[static_cast<size_t>(id[j+1])]);
            if(!parent) continue;
            const Quaternion local[]={multiply(inverse(parent->q.data()).data(),arm.arm.data()),arm.fore,arm.hand};
            for(size_t n=0;n<3;++n) {
                const size_t i=j+1+n;
                Pose old{},goal{};
                std::ranges::copy(f.before[i],old.rotation);
                std::ranges::copy(local[n],goal.rotation);
                std::ranges::copy(blend(old,goal,g).rotation,bones[id[i]].rotation);
            }
            const float close=ease((g-.66f)/.34f);
            for(size_t n=0;n<12;++n) {
                const size_t i=10+12*side+n;
                if(id[i]<0) continue;
                const float angle=-.5f*(n%3==0?.97f:n%3==1?1.25f:.68f)-.025f*static_cast<float>(n/3);
                Pose old{},goal{};
                std::ranges::copy(f.before[i],old.rotation);
                goal.rotation[2]=std::sin(angle);goal.rotation[3]=std::cos(angle);
                if(n%3==0) {
                    const float spread=.032f*(static_cast<float>(n/3)-1.5f)*sign;
                    const Quaternion fan{0,std::sin(spread),0,std::cos(spread)};
                    std::ranges::copy(multiply(fan.data(),goal.rotation),goal.rotation);
                }
                std::ranges::copy(blend(old,goal,close).rotation,bones[id[i]].rotation);
            }
            if(const auto actual=at(j+3); actual && reachable>.5f) gaps[side]=length(actual->p+climb_ik::rotated(actual->q.data(),wallPalm(sign))-contact);
        }
        save(f.after);f.used=true;
        return gaps;
    }
};
}

