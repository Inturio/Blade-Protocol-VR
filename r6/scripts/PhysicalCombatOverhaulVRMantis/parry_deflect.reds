// Pont Redscript Lot 3 pour Physical Combat Overhaul VR (Mantis Blades) :
// 1. Parade & blocage physiques 3D en mêlée (bras gauche / droit / garde croisée en X) via DamageSystem.
// 2. Parade, blocage & renvoi de balles 3D depuis la géométrie réelle des lames (hybride lame + tireur, physique pure ou auto).
// 3. Désactivation du faux blocage bouton plat (LT / MeleeBlockDecisions) quand nos Mantis 3D gèrent la garde.
// 4. File d'événements sans allocation vers Lua (étincelles 3D exactes sur la lame, haptique latéralisé, ImpactDrag).

public class PCOMantisParryState {
  public let flags: Int32;
  public let aimMode: Int32;
  public let updatedAt: Float;
  public let leftBase: Vector4;
  public let leftTip: Vector4;
  public let leftNorm: Vector4;
  public let leftSpeed: Float;
  public let rightBase: Vector4;
  public let rightTip: Vector4;
  public let rightNorm: Vector4;
  public let rightSpeed: Float;
  public let staminaEnabled: Bool;

  public let handledHit: wref<gameHitEvent>;
  public let handledKind: Int32;
  public let handledSide: Int32;
  public let handledCross: Bool;
  public let handledPos: Vector4;
  public let handledDir: Vector4;

  public let lastSoundAt: Float;
  public let lastReflectAt: Float;
  public let reflectBurst: Int32;
  public let events: array<Vector4>;
}

@addField(PlayerPuppet)
private let pcoParryState: ref<PCOMantisParryState>;

private func PCOMantisHasFlag(flags: Int32, mask: Int32) -> Bool {
  return (flags & mask) != 0;
}

private func PCOMantisActiveMantis(player: wref<PlayerPuppet>) -> wref<WeaponObject> {
  if !IsDefined(player) {
    return null;
  };
  let weapon = GameObject.GetActiveWeapon(player);
  if !IsDefined(weapon) || (!weapon.IsMantisBlades()
    && !WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Katana)) {
    return null;
  };
  return weapon;
}

@addMethod(PlayerPuppet)
public final func PCOMantisOwnsParry() -> Bool {
  let state = this.pcoParryState;
  if !IsDefined(state) || !PCOMantisHasFlag(state.flags, 1) {
    return false;
  };
  let now = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
  if now - state.updatedAt > 0.30 {
    return false;
  };
  return IsDefined(PCOMantisActiveMantis(this)) || ItemID.IsValid(this.PCOMantisGetInstalledArmsItem());
}

@addMethod(PlayerPuppet)
public final func PCOMantisSetGuardState(
  flags: Int32,
  aimMode: Int32,
  leftBase: Vector4,
  leftTip: Vector4,
  leftNorm: Vector4,
  rightBase: Vector4,
  rightTip: Vector4,
  rightNorm: Vector4
) -> Void {
  let state = this.pcoParryState;
  if !IsDefined(state) {
    state = new PCOMantisParryState();
    this.pcoParryState = state;
  };
  state.flags = flags;
  state.aimMode = Clamp(aimMode, 0, 2);
  state.updatedAt = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
  state.leftBase = new Vector4(leftBase.X, leftBase.Y, leftBase.Z, 1.0);
  state.leftSpeed = leftBase.W;
  state.leftTip = new Vector4(leftTip.X, leftTip.Y, leftTip.Z, 1.0);
  state.staminaEnabled = leftTip.W >= 0.5;
  state.leftNorm = new Vector4(leftNorm.X, leftNorm.Y, leftNorm.Z, 0.0);
  state.rightBase = new Vector4(rightBase.X, rightBase.Y, rightBase.Z, 1.0);
  state.rightSpeed = rightBase.W;
  state.rightTip = new Vector4(rightTip.X, rightTip.Y, rightTip.Z, 1.0);
  state.rightNorm = new Vector4(rightNorm.X, rightNorm.Y, rightNorm.Z, 0.0);
}

@addMethod(PlayerPuppet)
public final func PCOMantisClearGuardState() -> Void {
  let state = this.pcoParryState;
  if !IsDefined(state) {
    return;
  };
  state.flags = 0;
  state.handledHit = null;
}

@addMethod(PlayerPuppet)
public final func PCOMantisParryEventCount() -> Int32 {
  let state = this.pcoParryState;
  if !IsDefined(state) {
    return 0;
  };
  return ArraySize(state.events) / 2;
}

@addMethod(PlayerPuppet)
public final func PCOMantisPopParryEvents() -> array<Vector4> {
  let empty: array<Vector4>;
  let state = this.pcoParryState;
  if !IsDefined(state) || ArraySize(state.events) == 0 {
    return empty;
  };
  let out = state.events;
  ArrayClear(state.events);
  return out;
}

private func PCOMantisPushParryEvent(
  state: ref<PCOMantisParryState>,
  hitPos: Vector4,
  kind: Int32,
  side: Int32,
  outDir: Vector4,
  strength: Float
) -> Void {
  if ArraySize(state.events) >= 16 {
    return;
  };
  let code = Cast<Float>(kind * 10 + side);
  ArrayPush(state.events, new Vector4(hitPos.X, hitPos.Y, hitPos.Z, code));
  ArrayPush(state.events, new Vector4(outDir.X, outDir.Y, outDir.Z, ClampF(strength, 0.1, 1.0)));
}

// Empêche la gâchette gauche (utilisée pour ouvrir/fermer/glisser aux Mantis) de lancer un faux blocage bouton plat.
@wrapMethod(MeleeDeflectDecisions)
protected const func EnterCondition(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>) -> Bool {
  let player = scriptInterface.owner as PlayerPuppet;
  if IsDefined(player) && player.PCOMantisOwnsParry() {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface);
}

@wrapMethod(MeleeBlockDecisions)
protected const func EnterCondition(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>) -> Bool {
  let player = scriptInterface.owner as PlayerPuppet;
  if IsDefined(player) && player.PCOMantisOwnsParry() {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface);
}

private func PCOMantisHorizNorm(v: Vector4) -> Vector4 {
  let h = new Vector4(v.X, v.Y, 0.0, 0.0);
  let len = Vector4.Length(h);
  if len < 0.001 {
    return new Vector4(0.0, 1.0, 0.0, 0.0);
  };
  return h / len;
}

// Distance minimale entre deux segments 3D [p1,q1] et [p2,q2] (Ericson §5.1.9) ; retourne le point le plus proche sur [p2,q2].
private func PCOMantisClosestSegments(
  p1: Vector4,
  q1: Vector4,
  p2: Vector4,
  q2: Vector4,
  out closestOn2: Vector4
) -> Float {
  let d1 = q1 - p1;
  d1.W = 0.0;
  let d2 = q2 - p2;
  d2.W = 0.0;
  let r = p1 - p2;
  r.W = 0.0;
  let a = Vector4.Dot(d1, d1);
  let e = Vector4.Dot(d2, d2);
  let f = Vector4.Dot(d2, r);
  let s = 0.0;
  let t = 0.0;
  if a <= 0.000001 && e <= 0.000001 {
    closestOn2 = new Vector4(p2.X, p2.Y, p2.Z, 1.0);
    return Vector4.Distance(p1, p2);
  };
  if a <= 0.000001 {
    t = ClampF(f / e, 0.0, 1.0);
  } else {
    let c = Vector4.Dot(d1, r);
    if e <= 0.000001 {
      s = ClampF(-c / a, 0.0, 1.0);
    } else {
      let b = Vector4.Dot(d1, d2);
      let denom = a * e - b * b;
      if denom > 0.000001 {
        s = ClampF((b * f - c * e) / denom, 0.0, 1.0);
      } else {
        s = 0.0;
      };
      t = (b * s + f) / e;
      if t < 0.0 {
        t = 0.0;
        s = ClampF(-c / a, 0.0, 1.0);
      } else {
        if t > 1.0 {
          t = 1.0;
          s = ClampF((b - c) / a, 0.0, 1.0);
        };
      };
    };
  };
  let c1 = p1 + d1 * s;
  let c2 = p2 + d2 * t;
  closestOn2 = new Vector4(c2.X, c2.Y, c2.Z, 1.0);
  let diff = c1 - c2;
  diff.W = 0.0;
  return Vector4.Length(diff);
}

private func PCOMantisResolveMeleeParry(
  player: ref<PlayerPuppet>,
  state: ref<PCOMantisParryState>,
  hitEvent: ref<gameHitEvent>,
  instigator: wref<GameObject>
) -> Bool {
  let lOpen = PCOMantisHasFlag(state.flags, 8);
  let rOpen = PCOMantisHasFlag(state.flags, 16);
  let lGuard = lOpen && PCOMantisHasFlag(state.flags, 32);
  let rGuard = rOpen && PCOMantisHasFlag(state.flags, 64);
  let lParry = lOpen && PCOMantisHasFlag(state.flags, 128);
  let rParry = rOpen && PCOMantisHasFlag(state.flags, 256);
  let crossGuard = lOpen && rOpen && PCOMantisHasFlag(state.flags, 512);
  if !(lGuard || rGuard || lParry || rParry) {
    return false;
  };

  let pPos = player.GetWorldPosition();
  let pFwd = PCOMantisHorizNorm(player.GetWorldForward());
  let toAttacker: Vector4;
  if IsDefined(instigator) {
    toAttacker = PCOMantisHorizNorm(instigator.GetWorldPosition() - pPos);
  } else {
    toAttacker = PCOMantisHorizNorm(-hitEvent.hitDirection);
  };
  let frontDot = Vector4.Dot(toAttacker, pFwd);

  let hitPos = hitEvent.hitPosition;
  if AbsF(hitPos.X) + AbsF(hitPos.Y) + AbsF(hitPos.Z) < 0.001 {
    hitPos = pPos + pFwd * 0.45 + new Vector4(0.0, 0.0, 1.25, 0.0);
  };
  let approachDir = new Vector4(hitEvent.hitDirection.X, hitEvent.hitDirection.Y, hitEvent.hitDirection.Z, 0.0);
  let approach = hitPos;
  if Vector4.Length(approachDir) > 0.01 {
    approach = hitPos - Vector4.Normalize(approachDir) * 0.65;
    approach.W = 1.0;
  };

  let lScore = 999.0;
  let rScore = 999.0;
  let lPt = new Vector4(0.0, 0.0, 0.0, 1.0);
  let rPt = new Vector4(0.0, 0.0, 0.0, 1.0);
  let lActive = lGuard || lParry;
  let rActive = rGuard || rParry;

  if lActive {
    let lMid = (state.leftBase + state.leftTip) * 0.5;
    let lDir = PCOMantisHorizNorm(lMid - pPos);
    let sideDot = Vector4.Dot(toAttacker, lDir);
    if frontDot >= (lParry ? -0.15 : 0.15) || sideDot >= (lParry ? 0.10 : 0.25) {
      let distance = PCOMantisClosestSegments(approach, hitPos, state.leftBase, state.leftTip, lPt);
      if distance <= (lParry ? 0.20 : 0.15) {
        lScore = distance;
      };
    };
  };
  if rActive {
    let rMid = (state.rightBase + state.rightTip) * 0.5;
    let rDir = PCOMantisHorizNorm(rMid - pPos);
    let sideDot = Vector4.Dot(toAttacker, rDir);
    if frontDot >= (rParry ? -0.15 : 0.15) || sideDot >= (rParry ? 0.10 : 0.25) {
      let distance = PCOMantisClosestSegments(approach, hitPos, state.rightBase, state.rightTip, rPt);
      if distance <= (rParry ? 0.20 : 0.15) {
        rScore = distance;
      };
    };
  };

  if lScore > 900.0 && rScore > 900.0 {
    return false;
  };

  let side = 0;
  let isParry = false;
  let bladePt = lPt;
  if crossGuard && lScore < 900.0 && rScore < 900.0 {
    side = 3;
    isParry = lParry || rParry;
    bladePt = (lPt + rPt) * 0.5;
    bladePt.W = 1.0;
  } else {
    if lScore <= rScore {
      side = 1;
      isParry = lParry;
      bladePt = lPt;
    } else {
      side = 2;
      isParry = rParry;
      bladePt = rPt;
    };
  };

  let attackData = hitEvent.attackData;
  attackData.RemoveFlag(hitFlag.WasBlocked);
  attackData.RemoveFlag(hitFlag.WasDeflected);
  if isParry {
    attackData.AddFlag(hitFlag.WasDeflected, n"PCOMantisParry");
  } else {
    attackData.AddFlag(hitFlag.WasBlocked, n"PCOMantisBlock");
  };
  attackData.AddFlag(hitFlag.DontShowDamageFloater, n"PCOMantisParry");
  attackData.AddFlag(hitFlag.DisablePlayerHitReaction, n"PCOMantisParry");

  state.handledHit = hitEvent;
  state.handledKind = isParry ? 2 : 1;
  state.handledSide = side;
  state.handledCross = crossGuard;
  state.handledPos = bladePt;
  state.handledDir = toAttacker;
  return true;
}

private func PCOMantisResolveBulletParry(
  player: ref<PlayerPuppet>,
  state: ref<PCOMantisParryState>,
  hitEvent: ref<gameHitEvent>,
  instigator: wref<GameObject>
) -> Bool {
  if !PCOMantisHasFlag(state.flags, 2) {
    return false;
  };
  let requirePerk = PCOMantisHasFlag(state.flags, 4);
  if requirePerk {
    let dev = PlayerDevelopmentSystem.GetData(player);
    if !IsDefined(dev) || dev.IsNewPerkBought(gamedataNewPerkType.Reflexes_Right_Milestone_2) < 2 {
      return false;
    };
  };

  let lOpen = PCOMantisHasFlag(state.flags, 8);
  let rOpen = PCOMantisHasFlag(state.flags, 16);
  let lGuard = lOpen && PCOMantisHasFlag(state.flags, 32);
  let rGuard = rOpen && PCOMantisHasFlag(state.flags, 64);
  let lParry = lOpen && PCOMantisHasFlag(state.flags, 128);
  let rParry = rOpen && PCOMantisHasFlag(state.flags, 256);
  let crossGuard = lOpen && rOpen && PCOMantisHasFlag(state.flags, 512);
  if !(lGuard || rGuard || lParry || rParry) {
    return false;
  };

  let pPos = player.GetWorldPosition();
  let hitPos = hitEvent.hitPosition;
  if AbsF(hitPos.X) + AbsF(hitPos.Y) + AbsF(hitPos.Z) < 0.001 {
    return false;
  };
  let rayDir = new Vector4(hitEvent.hitDirection.X, hitEvent.hitDirection.Y, hitEvent.hitDirection.Z, 0.0);
  if Vector4.Length(rayDir) < 0.01 {
    if IsDefined(instigator) {
      let fromPos = instigator.GetWorldPosition() + new Vector4(0.0, 0.0, 1.35, 0.0);
      rayDir = hitPos - fromPos;
      rayDir.W = 0.0;
    } else {
      rayDir = -player.GetWorldForward();
      rayDir.W = 0.0;
    };
  };
  if Vector4.Length(rayDir) < 0.001 {
    return false;
  };
  rayDir = Vector4.Normalize(rayDir);

  let incoming = new Vector4(-rayDir.X, -rayDir.Y, -rayDir.Z, 0.0);
  let pFwd = PCOMantisHorizNorm(player.GetWorldForward());
  // Rejette un tir franc venant dans le dos (sauf si le joueur tend la lame vers l'arrière).
  let segStart = hitPos - rayDir * 1.45;
  let segEnd = hitPos;
  segStart.W = 1.0;
  segEnd.W = 1.0;

  let bestDist = 999.0;
  let bestSide = 0;
  let bestParry = false;
  let bestPt = hitPos;
  let bestNorm = pFwd;

  if lGuard || lParry {
    let ptL: Vector4;
    let dL = PCOMantisClosestSegments(segStart, segEnd, state.leftBase, state.leftTip, ptL);
    let capL = lParry ? 0.12 : (crossGuard ? 0.10 : 0.08);
    let bladeFromPlayer = PCOMantisHorizNorm(ptL - pPos);
    let facingOk = Vector4.Dot(PCOMantisHorizNorm(incoming), pFwd) >= -0.08
      || Vector4.Dot(PCOMantisHorizNorm(incoming), bladeFromPlayer) >= 0.35;
    if facingOk && dL <= capL && dL < bestDist && Vector4.Dot(ptL - hitPos, rayDir) <= 0.01 {
      bestDist = dL;
      bestSide = 1;
      bestParry = lParry;
      bestPt = ptL;
      bestNorm = state.leftNorm;
    };
  };

  if rGuard || rParry {
    let ptR: Vector4;
    let dR = PCOMantisClosestSegments(segStart, segEnd, state.rightBase, state.rightTip, ptR);
    let capR = rParry ? 0.12 : (crossGuard ? 0.10 : 0.08);
    let bladeFromPlayer = PCOMantisHorizNorm(ptR - pPos);
    let facingOk = Vector4.Dot(PCOMantisHorizNorm(incoming), pFwd) >= -0.08
      || Vector4.Dot(PCOMantisHorizNorm(incoming), bladeFromPlayer) >= 0.35;
    if facingOk && dR <= capR && dR < bestDist && Vector4.Dot(ptR - hitPos, rayDir) <= 0.01 {
      bestDist = dR;
      bestSide = 2;
      bestParry = rParry;
      bestPt = ptR;
      bestNorm = state.rightNorm;
    };
  };

  if bestSide == 0 {
    return false;
  };

  let isTimeDilated = GameInstance.GetTimeSystem(player.GetGame()).IsTimeDilationActive();
  let statPools = GameInstance.GetStatPoolsSystem(player.GetGame());
  let staminaPct = IsDefined(statPools)
    ? statPools.GetStatPoolValue(Cast<StatsObjectID>(player.GetEntityID()), gamedataStatPoolType.Stamina, true)
    : 100.0;
  let canDeflectPerk = true;
  if requirePerk {
    let dev = PlayerDevelopmentSystem.GetData(player);
    canDeflectPerk = IsDefined(dev) && dev.IsNewPerkBought(gamedataNewPerkType.Reflexes_Right_Perk_2_1) > 0;
  };

  let kind = 3; // bullet_block
  if bestParry && canDeflectPerk && (isTimeDilated || !state.staminaEnabled || staminaPct > 20.0) {
    kind = isTimeDilated ? 5 : 4;
  };

  // Normale orientée face au tir entrant -> réflexion physique exacte.
  let n = new Vector4(bestNorm.X, bestNorm.Y, bestNorm.Z, 0.0);
  if Vector4.Length(n) < 0.01 {
    n = pFwd;
  } else {
    n = Vector4.Normalize(n);
  };
  if Vector4.Dot(n, incoming) < 0.0 {
    n = new Vector4(-n.X, -n.Y, -n.Z, 0.0);
  };
  let refl = rayDir - n * (2.0 * Vector4.Dot(rayDir, n));
  refl.W = 0.0;
  if Vector4.Length(refl) < 0.01 {
    refl = incoming;
  } else {
    refl = Vector4.Normalize(refl);
  };

  let outDir = refl;
  if (kind == 4 || kind == 5) && state.aimMode != 1 && IsDefined(instigator) {
    let aimTarget: Vector4;
    let slotOk = false;
    if kind == 5 {
      slotOk = AIActionHelper.GetTargetSlotPosition(instigator, n"Head", aimTarget);
    };
    if !slotOk {
      slotOk = AIActionHelper.GetTargetSlotPosition(instigator, n"Chest", aimTarget);
    };
    if !slotOk {
      aimTarget = instigator.GetWorldPosition() + new Vector4(0.0, 0.0, kind == 5 ? 1.55 : 1.18, 0.0);
    };
    let toShooter = aimTarget - bestPt;
    toShooter.W = 0.0;
    if Vector4.Length(toShooter) > 0.15 {
      toShooter = Vector4.Normalize(toShooter);
      if state.aimMode == 2 {
        outDir = toShooter;
      } else {
        // Mode 0 (Hybride) : verrouille vers le tireur si la lame est globalement orientée vers lui, sinon ricochet physique réel !
        let dotRefl = Vector4.Dot(refl, toShooter);
        let dotNorm = Vector4.Dot(n, toShooter);
        let lockOk = dotRefl >= 0.68 || dotNorm >= 0.72 || (kind == 5 && dotNorm >= 0.48);
        if lockOk {
          outDir = toShooter;
        };
      };
    };
  };

  let attackData = hitEvent.attackData;
  attackData.RemoveFlag(hitFlag.WasBlocked);
  attackData.RemoveFlag(hitFlag.WasBulletBlocked);
  attackData.RemoveFlag(hitFlag.WasBulletDeflected);
  attackData.RemoveFlag(hitFlag.WasBulletParried);
  if kind == 5 {
    attackData.AddFlag(hitFlag.WasBulletParried, n"PCOMantisBulletParry");
    attackData.AddFlag(hitFlag.WasBulletDeflected, n"PCOMantisBulletParry");
  } else {
    if kind == 4 {
      attackData.AddFlag(hitFlag.WasBulletDeflected, n"PCOMantisBulletDeflect");
    } else {
      attackData.AddFlag(hitFlag.WasBlocked, n"PCOMantisBulletBlock");
      attackData.AddFlag(hitFlag.WasBulletBlocked, n"PCOMantisBulletBlock");
    };
  };
  attackData.AddFlag(hitFlag.DontShowDamageFloater, n"PCOMantisBullet");
  attackData.AddFlag(hitFlag.DisablePlayerHitReaction, n"PCOMantisBullet");

  state.handledHit = hitEvent;
  state.handledKind = kind;
  state.handledSide = crossGuard ? 3 : bestSide;
  state.handledCross = crossGuard;
  state.handledPos = bestPt;
  state.handledDir = outDir;
  return true;
}

private func PCOMantisFireDeflectedBullet(
  player: ref<PlayerPuppet>,
  blockingWeapon: wref<WeaponObject>,
  hitEvent: ref<gameHitEvent>,
  bladePos: Vector4,
  outDir: Vector4,
  isParry: Bool
) -> Void {
  let ctx: AttackInitContext;
  let recId = isParry
    ? t"Attacks.Reflexes_Right_Milestone_2_ParryDeflect"
    : t"Attacks.Reflexes_Right_Milestone_2_Deflect";
  ctx.record = TweakDBInterface.GetAttackRecord(recId);
  if !IsDefined(ctx.record) {
    return;
  };
  ctx.source = player;
  ctx.instigator = player;
  let attack = IAttack.Create(ctx) as Attack_GameEffect;
  if !IsDefined(attack) {
    return;
  };

  let originalDamages = hitEvent.attackComputed.GetOriginalAttackValues();
  let damageMult = 1.0;
  let totalOrig = 0.0;
  let i = 0;
  while i < ArraySize(originalDamages) {
    totalOrig += originalDamages[i];
    i += 1;
  };
  if isParry && totalOrig > 0.0 {
    let stats = GameInstance.GetStatsSystem(player.GetGame());
    if IsDefined(stats) {
      let weaponDmg = 0.0;
      if IsDefined(blockingWeapon) {
        weaponDmg = stats.GetStatValue(Cast<StatsObjectID>(blockingWeapon.GetEntityID()), gamedataStatType.EffectiveDamagePerHit);
      } else {
        let armsId = player.PCOMantisGetInstalledArmsItem();
        let ts = GameInstance.GetTransactionSystem(player.GetGame());
        if ItemID.IsValid(armsId) && IsDefined(ts) {
          let itemData = ts.GetItemData(player, armsId);
          if IsDefined(itemData) {
            weaponDmg = stats.GetStatValue(itemData.GetStatsObjectID(), gamedataStatType.EffectiveDamagePerHit);
          };
        };
      };
      if weaponDmg > totalOrig {
        damageMult = weaponDmg / totalOrig;
      };
    };
  };

  i = 0;
  while i < ArraySize(originalDamages) {
    let val = originalDamages[i] * damageMult;
    if val > 0.0 {
      let dmgType = IntEnum<gamedataDamageType>(i);
      let dmgStat = gamedataStatType.PhysicalDamage;
      switch dmgType {
        case gamedataDamageType.Thermal:
          dmgStat = gamedataStatType.ThermalDamage;
          break;
        case gamedataDamageType.Electric:
          dmgStat = gamedataStatType.ElectricDamage;
          break;
        case gamedataDamageType.Chemical:
          dmgStat = gamedataStatType.ChemicalDamage;
          break;
        default:
          dmgStat = gamedataStatType.PhysicalDamage;
          break;
      };
      attack.AddStatModifier(RPGManager.CreateStatModifier(dmgStat, gameStatModifierType.Additive, val));
    };
    i += 1;
  };

  let statMods: array<ref<gameStatModifierData>>;
  attack.GetStatModList(statMods);
  let effect = attack.PrepareAttack(player);
  if !IsDefined(effect) {
    return;
  };

  let dir = Vector4.Normalize(outDir);
  dir.W = 0.0;
  let startPos = bladePos + dir * 0.12;
  startPos.W = 1.0;
  let muzzlePos = new Vector4(bladePos.X, bladePos.Y, bladePos.Z, 1.0);

  let shared = effect.GetSharedData();
  let defs = GetAllBlackboardDefs().EffectSharedData;
  EffectData.SetVector(shared, defs.position, startPos);
  EffectData.SetVector(shared, defs.muzzlePosition, muzzlePos);
  EffectData.SetVector(shared, defs.forward, dir);
  EffectData.SetBool(shared, defs.playerOwnedWeapon, true);
  let attackingWeapon = hitEvent.attackData.GetWeapon();
  if IsDefined(attackingWeapon) {
    EffectData.SetVariant(shared, defs.fxPackage, ToVariant(attackingWeapon.GetFxPackage()));
  };
  EffectData.SetVariant(shared, defs.attack, ToVariant(attack));
  EffectData.SetVariant(shared, defs.attackStatModList, ToVariant(statMods));
  attack.StartAttack();
}

private func PCOMantisReactAttacker(
  instigator: wref<GameObject>,
  isParry: Bool,
  side: Int32,
  crossGuard: Bool
) -> Void {
  let npc = instigator as NPCPuppet;
  if !IsDefined(npc) || npc.IsPlayer() || npc.IsDead() {
    return;
  };
  if isParry {
    AnimationControllerComponent.PushEvent(npc, n"myAttackParried");
    let aiEvt = new AIEvent();
    aiEvt.name = n"MyAttackParried";
    npc.QueueEvent(aiEvt);

    let hitEvt = new ForcedHitReactionEvent();
    let tough = npc.IsBoss() || npc.IsMaxTac();
    hitEvt.hitType = tough ? 2 : 3; // Stagger (3) sur PNJ standard, Impact fort (2) sur Boss/MaxTac
    hitEvt.hitIntensity = 1;
    hitEvt.hitSource = 1;
    hitEvt.hitDirection = 4; // face à V (GetTargetAngleInInt)
    hitEvt.hitBodyPart = side == 1 ? 3 : 2;
    hitEvt.hitNpcMovementDirection = -1;
    hitEvt.hitNpcMovementSpeed = -1;
    npc.QueueEvent(hitEvt);
  } else {
    AnimationControllerComponent.PushEvent(npc, n"myAttackBlocked");
    ScriptedPuppet.SendActionSignal(npc, n"BlockSignal", 0.30);
    let aiEvt = new AIEvent();
    aiEvt.name = n"MyAttackBlocked";
    npc.QueueEvent(aiEvt);
    if crossGuard && !npc.IsBoss() && !npc.IsMaxTac() {
      let hitEvt = new ForcedHitReactionEvent();
      hitEvt.hitType = 2;
      hitEvt.hitIntensity = 0;
      hitEvt.hitSource = 1;
      hitEvt.hitDirection = 4;
      hitEvt.hitBodyPart = 4;
      hitEvt.hitNpcMovementDirection = -1;
      hitEvt.hitNpcMovementSpeed = -1;
      npc.QueueEvent(hitEvt);
    };
  };
}

@wrapMethod(DamageSystem)
private func ModifyHitData(hitEvent: ref<gameHitEvent>) -> Void {
  wrappedMethod(hitEvent);

  if hitEvent.projectionPipeline || !IsDefined(hitEvent.target) || !IsDefined(hitEvent.attackData) {
    return;
  };
  let player = hitEvent.target as PlayerPuppet;
  if !IsDefined(player) || !player.PCOMantisOwnsParry() {
    return;
  };
  let attackData = hitEvent.attackData;
  let instigator = attackData.GetInstigator();
  if IsDefined(instigator) && instigator == player {
    return;
  };
  let attackType = attackData.GetAttackType();
  if AttackData.IsExplosion(attackType) || AttackData.IsDoT(attackType) || attackData.HasFlag(hitFlag.DealNoDamage) {
    return;
  };

  let state = player.pcoParryState;
  state.handledHit = null;

  if AttackData.IsMelee(attackType) {
    PCOMantisResolveMeleeParry(player, state, hitEvent, instigator);
  } else {
    if AttackData.IsRangedOnly(attackType) {
      PCOMantisResolveBulletParry(player, state, hitEvent, instigator);
    };
  };
}

@wrapMethod(DamageSystem)
private func ProcessBlockAndDeflect(hitEvent: ref<gameHitEvent>) -> Void {
  let player = hitEvent.target as PlayerPuppet;
  let state = IsDefined(player) ? player.pcoParryState : null;
  if !IsDefined(state) || state.handledHit != hitEvent {
    wrappedMethod(hitEvent);
    return;
  };
  state.handledHit = null;

  let kind = state.handledKind;
  let side = state.handledSide;
  let crossGuard = state.handledCross;
  let bladePos = state.handledPos;
  let outDir = state.handledDir;
  let weapon = PCOMantisActiveMantis(player);
  let now = EngineTime.ToFloat(GameInstance.GetEngineTime(player.GetGame()));
  let isTimeDilated = GameInstance.GetTimeSystem(player.GetGame()).IsTimeDilationActive();
  let statPools = GameInstance.GetStatPoolsSystem(player.GetGame());
  let currentStamina = IsDefined(statPools)
    ? statPools.GetStatPoolValue(Cast<StatsObjectID>(player.GetEntityID()), gamedataStatPoolType.Stamina, false)
    : 100.0;
  let playSfx = (now - state.lastSoundAt) >= 0.07;

  let damageFactor = 0.0;
  let strength = 0.7;

  if kind == 2 {
    // Parade parfaite mêlée : 0 dégât, 0 stamina, XP Shinobi, déséquilibre franc de l'attaquant.
    RPGManager.AwardExperienceFromDeflect(hitEvent);
    PCOMantisReactAttacker(hitEvent.attackData.GetInstigator(), true, side, crossGuard);
    if IsDefined(weapon) {
      WeaponObject.TriggerWeaponEffects(weapon, gamedataFxAction.MeleeBlock);
    };
    if playSfx {
      state.lastSoundAt = now;
      GameObject.PlaySoundEvent(player, n"w_melee_katana_impact_block");
      GameObject.PlaySoundEvent(player, n"w_cyb_mantis_ring");
    };
    strength = 1.0;
  } else {
    if kind == 1 {
      // Blocage mêlée : coût stamina équilibré (moitié en garde croisée en X).
      let broke = false;
      if state.staminaEnabled && !isTimeDilated {
        if StatusEffectSystem.ObjectHasStatusEffect(player, PlayerStaminaHelpers.GetExhaustedStatusEffectID()) {
          broke = true;
        } else {
          let cost = crossGuard ? 7.0 : 14.0;
          if currentStamina - cost <= 0.0 {
            broke = true;
          };
          PlayerStaminaHelpers.ModifyStamina(player, -cost);
          PlayerStaminaHelpers.OnPlayerBlock(player);
        };
      };
      if broke {
        StatusEffectHelper.ApplyStatusEffect(player, t"BaseStatusEffect.BlockBroken");
        hitEvent.attackData.RemoveFlag(hitFlag.WasBlocked, n"PCOMantisBlockBreak");
        damageFactor = TDB.GetFloat(t"Constants.DamageSystem.blockBreakPlayerDamageFactor", 0.5);
        strength = 0.4;
      } else {
        PCOMantisReactAttacker(hitEvent.attackData.GetInstigator(), false, side, crossGuard);
        if IsDefined(weapon) {
          WeaponObject.TriggerWeaponEffects(weapon, gamedataFxAction.MeleeBlock);
        };
        if playSfx {
          state.lastSoundAt = now;
          GameObject.PlaySoundEvent(player, n"w_melee_katana_impact_block");
          GameObject.PlaySoundEvent(player, n"w_cyb_mantis_scrape_fast");
        };
        strength = crossGuard ? 0.8 : 0.65;
      };
    } else {
      // Balle : kind == 5 (parry), 4 (deflect), 3 (block)
      let actualKind = kind;
      if state.staminaEnabled && !isTimeDilated && actualKind != 5 {
        let cost = actualKind == 4 ? (crossGuard ? 5.0 : 8.0) : 5.0;
        let remain = MaxF(currentStamina - cost, 0.0);
        PlayerStaminaHelpers.ModifyStamina(player, -cost);
        PlayerStaminaHelpers.OnPlayerBlock(player);
        if remain <= 0.0 {
          actualKind = 3;
          damageFactor = 0.35;
        };
      };
      if actualKind == 5 || actualKind == 4 {
        if actualKind == 5 {
          RPGManager.AwardExperienceFromDeflect(hitEvent);
        };
        // Anti-spam fusil à pompe : plafonne les tirs renvoyés à 2 par 80 ms tout en bloquant tous les plombs.
        if now - state.lastReflectAt > 0.08 {
          state.lastReflectAt = now;
          state.reflectBurst = 0;
        };
        if state.reflectBurst < 2 {
          state.reflectBurst += 1;
          PCOMantisFireDeflectedBullet(player, weapon, hitEvent, bladePos, outDir, actualKind == 5);
        };
        if IsDefined(weapon) {
          WeaponObject.TriggerWeaponEffects(weapon, gamedataFxAction.MeleeBlock);
        };
        if playSfx {
          state.lastSoundAt = now;
          GameObject.PlaySoundEvent(player, actualKind == 5 ? n"w_melee_katana_impact_block" : n"w_melee_perks_katana_bullet_deflecting");
          GameObject.PlaySoundEvent(player, n"w_melee_katana_bending_sparks");
        };
        strength = actualKind == 5 ? 0.90 : 0.72;
      } else {
        if playSfx {
          state.lastSoundAt = now;
          GameObject.PlaySoundEvent(player, n"w_perk_lead_and_steel");
        };
        strength = 0.50;
      };
      kind = actualKind;
    };
  };

  if damageFactor != 1.0 {
    hitEvent.attackComputed.MultAttackValue(damageFactor);
  };
  PCOMantisPushParryEvent(state, bladePos, kind, side, outDir, strength);
}
