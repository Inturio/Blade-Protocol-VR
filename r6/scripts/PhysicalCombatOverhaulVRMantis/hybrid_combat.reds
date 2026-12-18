// Pont Redscript du mode hybride pour Physical Combat Overhaul VR (Mantis Blades) :
// 1. Détection de l'implant Mantis installé dans ArmsCW et de son élément réel (Physical / Thermal / Electric / Chemical).
// 2. Frappe mêlée physique ciblée (`PCOMantisHybridStrike`) lorsque le joueur tient une arme dans l'autre main
//    (weapon == null -> utilise l'Attack_Melee_Record et les stats réelles de l'implant ArmsCW, ciblé strictement sur target).
// 3. Lecture de l'apparence de l'implant pour les entités visuelles du bras libre.

@addField(Attack_GameEffect)
public let pcoMantisHybridTarget: EntityID;

@addField(Attack_GameEffect)
public let pcoKatanaPenScale: Float;

@addMethod(Entity)
public final func PCOMantisFrictionEffect(effect: CName, board: ref<worldEffectBlackboard>, heat: Float) -> ref<worldEffectBlackboard> {
  if heat <= 0.0 {
    if IsDefined(board) {
      board.SetValue(n"heatValue", 0.0);
      let end = new entKillEffectEvent();
      end.effectName = effect;
      this.QueueEvent(end);
    };
    return null;
  };
  if IsDefined(board) {
    board.SetValue(n"heatValue", heat);
    return board;
  };
  let state = new worldEffectBlackboard();
  state.SetValue(n"heatValue", heat);
  let start = new entSpawnEffectEvent();
  start.effectName = effect;
  start.blackboard = state;
  this.QueueEvent(start);
  return state;
}

@addMethod(PlayerPuppet)
public final func PCOMantisBladeInWater(tip: Vector4) -> Bool {
  let surface: Float;
  return AIScriptUtils.GetWaterLevel(this.GetGame(), Vector4.Vector4To3(tip), surface) && tip.Z < surface - 0.015;
}

public class PCOMantisStrikeHeat extends IScriptable {
  public let weapon: wref<WeaponObject>;
  public let base: Vector4;
  public let tip: Vector4;
  public let heat: Float;
  public let sampledAt: Float;

  public final func DistanceTo(weapon: wref<WeaponObject>, point: Vector4, now: Float) -> Float {
    let age = now - this.sampledAt;
    if this.weapon != weapon || age < 0.0 || age > 0.18 {
      return 100.0;
    };
    let axis = this.tip - this.base;
    let lengthSquared = Vector4.Dot(axis, axis);
    if lengthSquared < 0.001 {
      return 100.0;
    };
    let t = ClampF(Vector4.Dot(point - this.base, axis) / lengthSquared, 0.0, 1.0);
    return Vector4.Distance(point, this.base + axis * t);
  }
}

@addField(PlayerPuppet)
private let pcoMantisStrikeHeatLeft: ref<PCOMantisStrikeHeat>;

@addField(PlayerPuppet)
private let pcoMantisStrikeHeatRight: ref<PCOMantisStrikeHeat>;

@addMethod(PlayerPuppet)
public final func PCOMantisSetStrikeHeat(side: Int32, weapon: wref<WeaponObject>, base: Vector4, tip: Vector4, heat: Float) -> Void {
  if side != 1 && side != 2 {
    return;
  };
  let sample = side == 1 ? this.pcoMantisStrikeHeatLeft : this.pcoMantisStrikeHeatRight;
  if !IsDefined(weapon) {
    sample = null;
  } else {
    if !IsDefined(sample) {
      sample = new PCOMantisStrikeHeat();
    };
    sample.weapon = weapon;
    sample.base = new Vector4(base.X, base.Y, base.Z, 1.0);
    sample.tip = new Vector4(tip.X, tip.Y, tip.Z, 1.0);
    sample.heat = ClampF(heat, 0.0, 1.0);
    sample.sampledAt = EngineTime.ToFloat(GameInstance.GetSimTime(this.GetGame()));
  };
  if side == 1 {
    this.pcoMantisStrikeHeatLeft = sample;
  } else {
    this.pcoMantisStrikeHeatRight = sample;
  };
}

@addMethod(NPCPuppet)
public final func PCOMantisTraceHeatIgnite(heat: Float) -> Void {}

private func PCOMantisTryHeatIgnite(player: ref<PlayerPuppet>, enemy: ref<NPCPuppet>, heat: Float) -> Bool {
  if !IsDefined(player) || !IsDefined(enemy) || !enemy.IsAttached() || enemy.IsDead()
    || heat < 0.38 || GameInstance.GetRuntimeInfo(player.GetGame()).IsClient()
    || EnumInt(GameObject.GetAttitudeTowards(enemy, player)) != EnumInt(EAIAttitude.AIA_Hostile) {
    return false;
  };
  if StatusEffectSystem.ObjectHasStatusEffect(enemy, t"BaseStatusEffect.Burning") {
    return false;
  };
  // Chance progressive d'enflammer la cible : 8 % dès le rouge vif (0,38) jusqu'à 35 % à blanc (1,0).
  let chance = 0.08 + ClampF((heat - 0.38) / 0.62, 0.0, 1.0) * 0.27;
  if RandF() >= chance {
    return false;
  };
  StatusEffectHelper.ApplyStatusEffect(enemy, t"BaseStatusEffect.Burning", player.GetEntityID());
  enemy.PCOMantisTraceHeatIgnite(heat);
  return true;
}

@addMethod(PlayerPuppet)
private final func PCOMantisHeatAtImpact(weapon: wref<WeaponObject>, position: Vector4) -> Float {
  let left = this.pcoMantisStrikeHeatLeft;
  let right = this.pcoMantisStrikeHeatRight;
  if !IsDefined(left) && !IsDefined(right) {
    return 0.0;
  };
  let now = EngineTime.ToFloat(GameInstance.GetSimTime(this.GetGame()));
  let point = new Vector4(position.X, position.Y, position.Z, 1.0);
  let leftDistance = IsDefined(left) ? left.DistanceTo(weapon, point, now) : 100.0;
  let rightDistance = IsDefined(right) ? right.DistanceTo(weapon, point, now) : 100.0;
  // Lame unique (katana ou une seule lame active) : tolérance élargie à 60 cm pour couvrir l'arc d'une coupe rapide.
  if leftDistance < 90.0 && rightDistance >= 90.0 {
    return leftDistance <= 0.60 ? left.heat : 0.0;
  };
  if rightDistance < 90.0 && leftDistance >= 90.0 {
    return rightDistance <= 0.60 ? right.heat : 0.0;
  };
  if leftDistance <= 0.28 && leftDistance + 0.055 < rightDistance {
    return left.heat;
  };
  if rightDistance <= 0.28 && rightDistance + 0.055 < leftDistance {
    return right.heat;
  };
  return 0.0;
}

@addField(gameHitEvent)
private let pcoMantisHeatApplied: Bool;

@addMethod(DamageSystem)
private final func PCOApplyMantisFrictionDamage(hit: ref<gameHitEvent>) -> Void {
  if !IsDefined(hit) || hit.projectionPipeline || hit.pcoMantisHeatApplied || !IsDefined(hit.attackData)
    || !IsDefined(hit.attackComputed) {
    return;
  };
  let attack = hit.attackData;
  let player = attack.GetInstigator() as PlayerPuppet;
  let weapon = attack.GetWeapon();
  let enemy = hit.target as NPCPuppet;
  if !IsDefined(player) || !IsDefined(weapon) || !IsDefined(enemy) || enemy.IsDead()
    || !AttackData.IsMelee(attack.GetAttackType()) || (!weapon.IsMantisBlades()
      && !WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Katana))
    || !IsDefined(attack.GetAttackDefinition() as Attack_GameEffect) || attack.WasBlocked() || attack.WasDeflectedAny()
    || attack.HasFlag(hitFlag.WasDodged) || attack.HasFlag(hitFlag.WasEvaded)
    || attack.HasFlag(hitFlag.DealNoDamage) || attack.HasFlag(hitFlag.FriendlyFireIgnored)
    || attack.HasFlag(hitFlag.DamageNullified) || attack.HasFlag(hitFlag.CannotModifyDamage)
    || attack.HasFlag(hitFlag.DeterministicDamage) || attack.HasFlag(hitFlag.ImmortalTarget)
    || attack.HasFlag(hitFlag.TargetWasAlreadyDeadNoStatPool) {
    return;
  };
  let heat = player.PCOMantisHeatAtImpact(weapon, hit.hitPosition);
  if heat <= 0.32 || GameInstance.GetRuntimeInfo(player.GetGame()).IsClient()
    || EnumInt(GameObject.GetAttitudeTowards(enemy, player)) != EnumInt(EAIAttitude.AIA_Hostile) {
    return;
  };
  let total = hit.attackComputed.GetTotalAttackValue(gamedataStatPoolType.Health);
  let bonus = MinF(total * 0.10, 12.0) * ClampF((heat - 0.32) / 0.68, 0.0, 1.0);
  if bonus >= 0.05 {
    hit.pcoMantisHeatApplied = true;
    hit.attackComputed.AddAttackValue(bonus, gamedataDamageType.Thermal);
    PCOMantisTryHeatIgnite(player, enemy, heat);
  };
}

@wrapMethod(DamageSystem)
private final func DealDamages(hit: ref<gameHitEvent>) -> Void {
  if IsDefined(hit) && !hit.projectionPipeline && IsDefined(hit.attackData) && IsDefined(hit.attackComputed) {
    let penAtk = hit.attackData.GetAttackDefinition() as Attack_GameEffect;
    if IsDefined(penAtk) && penAtk.pcoKatanaPenScale > 0.01 && AbsF(penAtk.pcoKatanaPenScale - 1.0) > 0.01 {
      hit.attackComputed.MultAttackValue(penAtk.pcoKatanaPenScale);
    };
  };
  this.PCOApplyMantisFrictionDamage(hit);
  if IsDefined(hit) && !hit.projectionPipeline && IsDefined(hit.attackData) {
    let lodged = hit.target as NPCPuppet;
    if IsDefined(lodged) && lodged.PCOMantisLodgeActive() {
      hit.attackData.SetMinimumHealthPercent(MaxF(hit.attackData.GetMinimumHealthPercent(), 1.0));
    };
  };
  wrappedMethod(hit);
}

@addMethod(PlayerPuppet)
public final func PCOMantisGetInstalledArmsItem() -> ItemID {
  let eqData = EquipmentSystem.GetData(this);
  if !IsDefined(eqData) {
    return ItemID.None();
  };
  let id = eqData.GetActiveItem(gamedataEquipmentArea.ArmsCW);
  if !ItemID.IsValid(id) || !WeaponObject.IsOfType(id, gamedataItemType.Cyb_MantisBlades) {
    return ItemID.None();
  };
  return id;
}

@addMethod(PlayerPuppet)
public final func PCOMantisGetInstalledAppearance() -> CName {
  let id = this.PCOMantisGetInstalledArmsItem();
  if ItemID.IsValid(id) {
    let record = ItemID.GetTDBID(id);
    let name = TDBID.ToStringDEBUG(record);
    let appearance = TweakDBInterface.GetCName(TDBID.Create(name + ".appearanceName"), n"None");
    if Equals(appearance, n"max_tac") || Equals(record, t"Items.AdvancedMaxTacMantisBladesLegendaryPlusPlus")
       || StrContains(name, "MaxTacMantisBlades") { return n"max_tac"; };
  };
  return n"default";
}

@addMethod(PlayerPuppet)
public final func PCOMantisGetInstalledElement() -> CName {
  let id = this.PCOMantisGetInstalledArmsItem();
  if !ItemID.IsValid(id) {
    return n"None";
  };
  let ts = GameInstance.GetTransactionSystem(this.GetGame());
  if IsDefined(ts) {
    let itemData = ts.GetItemData(this, id);
    if IsDefined(itemData) {
      let therm = itemData.GetStatValueByType(gamedataStatType.ThermalDamage);
      let elec = itemData.GetStatValueByType(gamedataStatType.ElectricDamage);
      let chem = itemData.GetStatValueByType(gamedataStatType.ChemicalDamage);
      if therm >= elec && therm >= chem && therm > 0.5 {
        return n"Thermal";
      };
      if elec >= therm && elec >= chem && elec > 0.5 {
        return n"Electric";
      };
      if chem >= therm && chem >= elec && chem > 0.5 {
        return n"Chemical";
      };
    };
  };
  let rec = TweakDBInterface.GetWeaponItemRecord(ItemID.GetTDBID(id));
  if IsDefined(rec) {
    let dmgType = rec.DamageType();
    if IsDefined(dmgType) {
      switch dmgType.DamageType() {
        case gamedataDamageType.Thermal:
          return n"Thermal";
        case gamedataDamageType.Electric:
          return n"Electric";
        case gamedataDamageType.Chemical:
          return n"Chemical";
        default:
          break;
      };
    };
  };
  return n"Physical";
}

public func PCOMantisPickArmsAttackRecord(player: ref<PlayerPuppet>, strong: Bool) -> wref<Attack_Melee_Record> {
  if !IsDefined(player) {
    return null;
  };
  let id = player.PCOMantisGetInstalledArmsItem();
  if ItemID.IsValid(id) {
    let itemRec = TweakDBInterface.GetWeaponItemRecord(ItemID.GetTDBID(id));
    if IsDefined(itemRec) {
      let count = itemRec.GetAttacksCount();
      let fallback: wref<Attack_Melee_Record> = null;
      let i = 0;
      while i < count {
        let atk = itemRec.GetAttacksItem(i) as Attack_Melee_Record;
        if IsDefined(atk) {
          if !IsDefined(fallback) {
            fallback = atk;
          };
          let atkName = atk.AttackName();
          if (strong && Equals(atkName, n"MeleeStrongAttack0"))
            || (!strong && Equals(atkName, n"MeleeComboAttack0")) {
            return atk;
          };
        };
        i += 1;
      };
      if IsDefined(fallback) {
        return fallback;
      };
    };
  };
  let defRec = TweakDBInterface.GetAttackRecord(
    strong ? t"Attacks.MantisBladesStrongAttack" : t"Attacks.MantisBladesComboAttack1"
  ) as Attack_Melee_Record;
  return defRec;
}

@addMethod(PlayerPuppet)
public final func PCOMantisHybridStrike(
  target: ref<NPCPuppet>,
  hitPos: Vector4,
  startPos: Vector4,
  endPos: Vector4,
  strong: Bool,
  speed: Float,
  opt frictionHeat: Float
) -> Bool {
  if !IsDefined(target) || !target.IsAttached() || target.IsDead() {
    return false;
  };
  let id = this.PCOMantisGetInstalledArmsItem();
  if !ItemID.IsValid(id) {
    return false;
  };
  let rec = PCOMantisPickArmsAttackRecord(this, strong);
  if !IsDefined(rec) {
    return false;
  };

  let ctx: AttackInitContext;
  ctx.record = rec;
  ctx.instigator = this;
  ctx.source = this;
  let attack = IAttack.Create(ctx) as Attack_GameEffect;
  if !IsDefined(attack) {
    return false;
  };
  attack.pcoMantisHybridTarget = target.GetEntityID();

  // Calcule les dégâts réels à partir de l'implant Mantis installé dans ArmsCW + modulation vitesse VR.
  let speedScale = ClampF(0.78 + (speed - 1.35) * 0.14, 0.80, 1.45);
  if strong {
    speedScale = MaxF(speedScale, 1.25);
  };
  let phys = 0.0;
  let therm = 0.0;
  let elec = 0.0;
  let chem = 0.0;
  let ts = GameInstance.GetTransactionSystem(this.GetGame());
  let stats = GameInstance.GetStatsSystem(this.GetGame());
  if IsDefined(ts) {
    let itemData = ts.GetItemData(this, id);
    if IsDefined(itemData) {
      phys = itemData.GetStatValueByType(gamedataStatType.PhysicalDamage);
      therm = itemData.GetStatValueByType(gamedataStatType.ThermalDamage);
      elec = itemData.GetStatValueByType(gamedataStatType.ElectricDamage);
      chem = itemData.GetStatValueByType(gamedataStatType.ChemicalDamage);
      if phys + therm + elec + chem <= 1.0 {
        let eff = itemData.GetStatValueByType(gamedataStatType.EffectiveDamagePerHit);
        if eff <= 1.0 && IsDefined(stats) {
          eff = stats.GetStatValue(itemData.GetStatsObjectID(), gamedataStatType.EffectiveDamagePerHit);
        };
        if eff > 1.0 {
          let elem = this.PCOMantisGetInstalledElement();
          if Equals(elem, n"Thermal") {
            therm = eff * 0.45;
            phys = eff * 0.55;
          } else if Equals(elem, n"Electric") {
            elec = eff * 0.45;
            phys = eff * 0.55;
          } else if Equals(elem, n"Chemical") {
            chem = eff * 0.45;
            phys = eff * 0.55;
          } else {
            phys = eff;
          };
        };
      };
    };
  };
  if phys + therm + elec + chem <= 1.0 {
    let level = IsDefined(stats)
      ? stats.GetStatValue(Cast<StatsObjectID>(this.GetEntityID()), gamedataStatType.PowerLevel)
      : 10.0;
    phys = 75.0 + MaxF(level, 1.0) * 4.5;
  };

  if phys > 0.0 {
    attack.AddStatModifier(RPGManager.CreateStatModifier(gamedataStatType.PhysicalDamage, gameStatModifierType.Additive, phys * speedScale));
  };
  // L'attaque du bras libre n'a pas de WeaponObject. Appliquer le même seuil
  // et le même plafond thermique que le traitement des contacts Mantis natifs.
  if frictionHeat > 0.32 && !GameInstance.GetRuntimeInfo(this.GetGame()).IsClient()
    && EnumInt(GameObject.GetAttitudeTowards(target, this)) == EnumInt(EAIAttitude.AIA_Hostile) {
    let bonus = MinF((phys + therm + elec + chem) * speedScale * 0.10, 12.0) * ClampF((frictionHeat - 0.32) / 0.68, 0.0, 1.0);
    if bonus >= 0.05 {
      therm += bonus / speedScale;
      PCOMantisTryHeatIgnite(this, target, frictionHeat);
    };
  };
  if therm > 0.0 {
    attack.AddStatModifier(RPGManager.CreateStatModifier(gamedataStatType.ThermalDamage, gameStatModifierType.Additive, therm * speedScale));
  };
  if elec > 0.0 {
    attack.AddStatModifier(RPGManager.CreateStatModifier(gamedataStatType.ElectricDamage, gameStatModifierType.Additive, elec * speedScale));
  };
  if chem > 0.0 {
    attack.AddStatModifier(RPGManager.CreateStatModifier(gamedataStatType.ChemicalDamage, gameStatModifierType.Additive, chem * speedScale));
  };

  let statMods: array<ref<gameStatModifierData>>;
  attack.GetStatModList(statMods);
  let effect = attack.PrepareAttack(this);
  if !IsDefined(effect) {
    return false;
  };

  let delta = endPos - startPos;
  delta.W = 0.0;
  let dist = Vector4.Length(delta);
  let dir = dist > 0.005 ? Vector4.Normalize(delta) : this.GetWorldForward();
  dir.W = 0.0;
  let sweepStart = hitPos - dir * 0.18;
  sweepStart.W = 1.0;

  let defs = GetAllBlackboardDefs().EffectSharedData;
  let shared = effect.GetSharedData();
  EffectData.SetVariant(shared, defs.attack, ToVariant(attack));
  EffectData.SetVariant(shared, defs.attackStatModList, ToVariant(statMods));
  EffectData.SetVector(shared, defs.box, new Vector4(0.32, 0.32, 0.32, 0.0));
  EffectData.SetFloat(shared, defs.duration, 0.06);
  EffectData.SetVector(shared, defs.position, sweepStart);
  EffectData.SetQuat(shared, defs.rotation, Quaternion.BuildFromDirectionVector(dir));
  EffectData.SetVector(shared, defs.forward, dir);
  EffectData.SetFloat(shared, defs.range, ClampF(dist + 0.36, 0.42, 0.95));
  EffectData.SetInt(shared, defs.attackNumber, 0);
  EffectData.SetName(shared, defs.impactOrientationSlot, rec.ImpactFxSlot());
  EffectData.SetBool(shared, defs.meleeCleave, false);
  EffectData.SetBool(shared, defs.ignoreMountedVehicleCollision, true);
  EffectData.SetBool(shared, defs.playerOwnedWeapon, true);
  return attack.StartAttack();
}

// Enregistre proprement le coup de grâce auprès du DamageSystem / RPGManager (évite NewObject('gameHitEvent') en CET).
@addMethod(PlayerPuppet)
public final func PCOMantisRecordFinisher(target: ref<NPCPuppet>, weapon: ref<WeaponObject>) -> Bool {
  if !IsDefined(target) {
    return false;
  };
  let ctx: AttackInitContext;
  ctx.record = TweakDBInterface.GetAttackRecord(t"Attacks.Finisher_Fake_Attack");
  ctx.instigator = this;
  ctx.source = this;
  ctx.weapon = weapon;
  let attack = IAttack.Create(ctx);
  if !IsDefined(attack) {
    return false;
  };
  let evt = new gameHitEvent();
  let data = new AttackData();
  evt.attackData = data;
  evt.target = target;
  evt.hitPosition = target.GetWorldPosition();
  data.SetAttackDefinition(attack);
  data.AddFlag(hitFlag.DealNoDamage, n"Finisher");
  data.AddFlag(hitFlag.FinisherTriggered, n"Finisher");
  data.SetSource(this);
  data.SetInstigator(this);
  data.SetWeapon(weapon);
  GameInstance.GetDamageSystem(this.GetGame()).QueueHitEvent(evt, target);
  RPGManager.AwardExperienceFromDamage(evt, 25.0);
  return true;
}

// Scanner avec une ou deux lames Mantis sorties (mode natif ou hybride).
// Le port VR ouvre le scanner par Grip gauche près de l'oreille gauche. Si ce geste reste sans effet lames sorties,
// init.lua bascule le même contrôleur vanilla que l'action VisionToggle, sans contourner aucune restriction du jeu
// (scène, mort, takedown, NoScanning, absence de Kiroshi...) : VerifyActivation tranche comme pour la touche.
@addMethod(PlayerVisionModeController)
public final func PCOMantisToggleVision() -> Bool {
  let opening: Bool = !this.m_otherVars.m_active;
  this.m_inputActiveFlags.m_buttonToggle = opening;
  if !opening {
    this.m_inputActiveFlags.m_buttonHold = false;
  };
  this.VerifyActivation();
  return opening;
}

// Empreinte de l'état d'entrée et d'activation : un changement montre que le port a déjà traité le geste.
@addMethod(PlayerVisionModeController)
public final func PCOMantisVisionSignature() -> Int32 {
  let signature: Int32 = 0;
  if this.m_inputActiveFlags.m_buttonToggle {
    signature += 1;
  };
  if this.m_inputActiveFlags.m_buttonHold {
    signature += 2;
  };
  if this.m_otherVars.m_active {
    signature += 4;
  };
  return signature;
}

@addMethod(PlayerPuppet)
public final func PCOMantisToggleScanner() -> Bool {
  if !IsDefined(this.m_visionModeController) {
    return false;
  };
  return this.m_visionModeController.PCOMantisToggleVision();
}

@addMethod(PlayerPuppet)
public final func PCOMantisScannerSignature() -> Int32 {
  if !IsDefined(this.m_visionModeController) {
    return -1;
  };
  return this.m_visionModeController.PCOMantisVisionSignature();
}
