// Pont Redscript Lot 2 pour Physical Combat Overhaul VR (Mantis Blades) :
// 1. Destruction native d'appareils (caméras, tourelles), vitres, écrans et décors destructibles via Attack_GameEffect
//    ciblé sur le seul appareil touché + repli PhysicalDestructionComponent.
// 2. Crevaison ciblée des pneus (WheeledObject.ToggleBrokenTire) via VehicleDestruction_Record et composants pneus.
// 3. Démembrement fiable des cadavres (DismembermentComponent.RequestDismemberment + relance unique si ignoré).
// 4. Maintien / déplacement / mise à mort ragdoll pour l'empalement d'ennemis vivants (AIHoldPositionCommand + AITeleportCommand).

@if(ModuleExists("Codeware"))
private func PCOMantisTraceHitEntity(trace: TraceResult) -> wref<Entity> {
  return TraceResult.GetHitEntity(trace);
}

@if(!ModuleExists("Codeware"))
private func PCOMantisTraceHitEntity(trace: TraceResult) -> wref<Entity> {
  return null;
}

public class PCOMantisCorpseDismRetry extends DelayCallback {
  public let target: wref<NPCPuppet>;
  public let part: gameDismBodyPart;
  public let hitPos: Vector4;
  public let baseline: Int32;
  public let tries: Int32;

  public func Call() -> Void {
    if !IsDefined(this.target) || !this.target.IsAttached() || !this.target.IsDead() {
      return;
    };
    let comp = this.target.GetDismembermentComponent();
    if !IsDefined(comp) {
      return;
    };
    let count = comp.GetDismemberedLimbCount();
    let total = Cast<Int32>(count.fleshDismemberments + count.cyberDismemberments);
    if total > this.baseline {
      this.target.PCOMantisTraceCorpseCut(n"counter_advanced", EnumInt(this.part), total);
      return;
    };
    if this.tries < 2 {
      this.tries += 1;
      this.target.PCOMantisTraceCorpseCut(n"retry_clean", EnumInt(this.part), total);
      DismembermentComponent.RequestDismemberment(this.target, this.part, gameDismWoundType.CLEAN, this.hitPos, true);
      GameInstance.GetDelaySystem(this.target.GetGame()).DelayCallback(this, 0.06);
      return;
    };
    this.target.PCOMantisTraceCorpseCut(n"fallback_hole", EnumInt(this.part), total);
    DismembermentComponent.RequestDismemberment(this.target, this.part, gameDismWoundType.HOLE, this.hitPos, false);
  }
}

// CET observes this diagnostic callback. Calls never change the request or the retry schedule.
@addMethod(NPCPuppet)
public final func PCOMantisTraceCorpseCut(phase: CName, part: Int32, limbCount: Int32) -> Void {}

public class PCOMantisImpaleHoldState {
  public let command: ref<AIHoldPositionCommand>;
}

@addField(NPCPuppet)
private let pcoImpaleHold: ref<PCOMantisImpaleHoldState>;

@addMethod(NPCPuppet)
public final func PCOMantisClearImpaleHold() -> Void {
  let hold = this.pcoImpaleHold;
  if !IsDefined(hold) {
    return;
  };
  this.pcoImpaleHold = null;
  let ai = this.GetAIControllerComponent();
  if IsDefined(ai) && IsDefined(hold.command) {
    if Equals(hold.command.state, AICommandState.Executing) {
      ai.StopExecutingCommand(hold.command, true);
    } else {
      if Equals(hold.command.state, AICommandState.Enqueued) {
        ai.CancelCommand(hold.command);
      };
    };
  };
}

@wrapMethod(NPCPuppet)
protected func OnIncapacitated() -> Void {
  this.PCOMantisClearImpaleHold();
  wrappedMethod();
}

@wrapMethod(NPCPuppet)
protected cb func OnRagdollEnabledEvent(evt: ref<RagdollNotifyEnabledEvent>) -> Bool {
  this.PCOMantisClearImpaleHold();
  return wrappedMethod(evt);
}

@wrapMethod(NPCPuppet)
protected cb func OnDetach() -> Bool {
  if this.pcoBodyTicks > 0 {
    this.PCOMantisTraceBody(n"detach");
  };
  this.PCOMantisEndBodyHold();
  this.PCOMantisComboVoice(false);
  this.pcoPoliceFinishUntil = 0.0;
  this.PCOMantisGuardCombo(false);
  this.PCOMantisClearImpaleHold();
  return wrappedMethod();
}

private func PCOMantisPickWeaponAttackRecord(weapon: ref<WeaponObject>, strong: Bool) -> wref<Attack_Melee_Record> {
  if !IsDefined(weapon) {
    return null;
  };
  let att: ref<IAttack>;
  if strong {
    att = weapon.GetAttack(n"MeleeStrongAttack0");
  };
  if !IsDefined(att) {
    att = weapon.GetAttack(n"MeleeComboAttack0");
  };
  if !IsDefined(att) {
    att = weapon.GetCurrentAttack();
  };
  if IsDefined(att) {
    let rec = att.GetRecord() as Attack_Melee_Record;
    if IsDefined(rec) {
      return rec;
    };
  };
  let all = weapon.GetAttacks();
  let i = 0;
  while i < ArraySize(all) {
    let cand = all[i];
    if IsDefined(cand) {
      let rec = cand.GetRecord() as Attack_Melee_Record;
      if IsDefined(rec) {
        return rec;
      };
    };
    i += 1;
  };
  return null;
}

private func PCOMantisTryPopTire(wheeled: ref<WheeledObject>, hitPos: Vector4, matLower: String) -> Bool {
  if !IsDefined(wheeled) {
    return false;
  };
  let isTireMat = StrContains(matLower, "tire") || StrContains(matLower, "rubber");
  let maxDist = isTireMat ? 0.90 : 0.52;
  let bestTire = -1;
  let bestDist = maxDist;

  // 1. Source TweakDB VehicleDestruction_Record (voitures 4 roues, 6 roues, motos).
  let vRec = wheeled.GetRecord();
  if IsDefined(vRec) {
    let destr = vRec.Destruction();
    if IsDefined(destr) {
      let count = destr.GetWheelsCount();
      let i = 0;
      while i < count {
        let w = destr.GetWheelsItem(i);
        if IsDefined(w) {
          let comp = wheeled.FindComponentByName(w.Intact()) as IPlacedComponent;
          if !IsDefined(comp) {
            comp = wheeled.FindComponentByName(w.Name()) as IPlacedComponent;
          };
          if IsDefined(comp) {
            let wPos = Matrix.GetTranslation(comp.GetLocalToWorld());
            let d = Vector4.Distance(hitPos, wPos);
            if d < bestDist {
              bestDist = d;
              let linked = w.LinkedTire();
              bestTire = linked >= 0 ? linked : i;
            };
          };
        };
        i += 1;
      };
    };
  };

  // 2. Repli sur les 4 composants TargetingComponent standards (front_left_tire .. back_right_tire).
  if bestTire < 0 {
    let names: array<CName> = [n"front_left_tire", n"front_right_tire", n"back_left_tire", n"back_right_tire"];
    let i = 0;
    while i < ArraySize(names) {
      let comp = wheeled.FindComponentByName(names[i]) as IPlacedComponent;
      if IsDefined(comp) {
        let wPos = Matrix.GetTranslation(comp.GetLocalToWorld());
        let d = Vector4.Distance(hitPos, wPos);
        if d < bestDist {
          bestDist = d;
          bestTire = i;
        };
      };
      i += 1;
    };
  };

  if bestTire >= 0 {
    return wheeled.ToggleBrokenTire(Cast<Uint32>(bestTire), true);
  };
  return false;
}

@addField(Attack_GameEffect)
private let pcoMantisWorldTarget: EntityID;

@addField(Attack_GameEffect)
private let pcoMantisWorldOnly: Bool;

@addField(Attack_GameEffect)
private let pcoMantisDiveStrike: Bool;

@addField(Attack_GameEffect)
private let pcoHandBladePenetration: Bool;

@addField(Attack_GameEffect)
private let pcoMantisDiveHit: Bool;

// Une explosion de vulnérabilité peut coucher la cible avant le geste final.
// Protection locale, non persistante, à expiration courte même si CET disparaît.
@addField(NPCPuppet)
private let pcoComboUntil: Float;

// Ennemi transpercé par le katana : sa vie ne descend pas sous 1 % tant que la lame est dans le corps.
// Même expiration courte, au cas où CET cesserait de rafraîchir la garde.
@addField(NPCPuppet)
private let pcoLodgedUntil: Float;

// Durée bornée par instance. La génération invalide tout rappel de la session précédente.
public class PCOMantisBodyCheck extends DelayCallback {
  public let npc: wref<NPCPuppet>;
  public let generation: Uint32;

  public func Call() -> Void {
    if IsDefined(this.npc) && this.npc.IsAttached() {
      this.npc.PCOMantisUpdateBody(this.generation);
    };
  }
}

@addField(NPCPuppet)
private let pcoBodyGeneration: Uint32;

@addField(NPCPuppet)
private let pcoBodyTicks: Int32;

@addField(NPCPuppet)
private let pcoDelayedRemoval: Bool;

@addMethod(NPCPuppet)
public final func PCOMantisTraceBody(phase: CName) -> Void {}

@addMethod(NPCPuppet)
private final func PCOMantisEndBodyHold() -> Void {
  this.pcoBodyGeneration += 1u;
  this.pcoBodyTicks = 0;
  if this.pcoDelayedRemoval {
    let police = GameInstance.GetScriptableSystemsContainer(this.GetGame()).Get(PreventionSystem.GetSystemName()) as PreventionSystem;
    if IsDefined(police) {
      police.TrySetNPCMarkedForDespawnAI(this.GetEntityID(), true);
    };
    this.pcoDelayedRemoval = false;
  };
}

@addMethod(NPCPuppet)
public final func PCOMantisKeepBody() -> Void {
  if this.pcoBodyTicks > 0 { return; };
  this.pcoBodyTicks = 41;
  this.pcoBodyGeneration += 1u;
  this.PCOMantisUpdateBody(this.pcoBodyGeneration);
}

@addMethod(NPCPuppet)
public final func PCOMantisUpdateBody(generation: Uint32) -> Void {
  let marked: Bool;
  if generation != this.pcoBodyGeneration || this.pcoBodyTicks <= 0 { return; };
  this.pcoBodyTicks -= 1;
  if this.pcoBodyTicks == 0 || (this.pcoBodyTicks < 36 && !this.IsDeadNoStatPool() && !this.IsDead()) {
    this.PCOMantisTraceBody(n"release");
    this.PCOMantisEndBodyHold();
    return;
  };
  if this.IsDeadNoStatPool() || this.IsDead() {
    GameInstance.GetReactionSystem(this.GetGame()).UnmarkDespawnCandidate(this.GetEntityID());
    if this.IsPrevention() || this.IsCharacterPolice() {
      let police = GameInstance.GetScriptableSystemsContainer(this.GetGame()).Get(PreventionSystem.GetSystemName()) as PreventionSystem;
      if IsDefined(police) && police.TryGetNPCMarkedForDespawnAI(this.GetEntityID(), marked) && marked {
        if police.TrySetNPCMarkedForDespawnAI(this.GetEntityID(), false) {
          this.pcoDelayedRemoval = true;
          this.PCOMantisTraceBody(n"postpone");
        };
      };
    };
  };
  let cb = new PCOMantisBodyCheck();
  cb.npc = this;
  cb.generation = generation;
  GameInstance.GetDelaySystem(this.GetGame()).DelayCallback(cb, 0.25);
}

@addField(NPCPuppet)
private let pcoVoiceUntil: Float;

@addField(NPCPuppet)
private let pcoMutedVoices: array<wref<VoicesetComponent>>;

@addMethod(NPCPuppet)
public final func PCOMantisVoiceHeld() -> Bool {
  return this.pcoVoiceUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
}

public class PCOMantisVoiceCheck extends DelayCallback {
  public let npc: wref<NPCPuppet>;

  public func Call() -> Void {
    if !IsDefined(this.npc) || !this.npc.IsAttached() { return; };
    if this.npc.PCOMantisVoiceHeld() {
      GameInstance.GetDelaySystem(this.npc.GetGame()).DelayCallback(this, 0.50);
    } else {
      this.npc.PCOMantisComboVoice(false);
    };
  }
}

@if(ModuleExists("Codeware"))
@addMethod(NPCPuppet)
private final func PCOMantisSilenceLines() -> Void {
  for component in this.GetComponents() {
    let voice = component as VoicesetComponent;
    if IsDefined(voice) && voice.IsEnabled() {
      ArrayPush(this.pcoMutedVoices, voice);
      voice.Toggle(false);
    };
  };
}

@if(!ModuleExists("Codeware"))
@addMethod(NPCPuppet)
private final func PCOMantisSilenceLines() -> Void {}

@addMethod(NPCPuppet)
public final func PCOMantisComboVoice(active: Bool) -> Void {
  if active {
    if this.pcoVoiceUntil == 0.0 {
      this.PCOMantisSilenceLines();
      let cb = new PCOMantisVoiceCheck();
      cb.npc = this;
      GameInstance.GetDelaySystem(this.GetGame()).DelayCallback(cb, 0.50);
    };
    this.pcoVoiceUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 1.5;
  } else {
    this.pcoVoiceUntil = 0.0;
    for voice in this.pcoMutedVoices {
      if IsDefined(voice) { voice.Toggle(true); };
    };
    ArrayClear(this.pcoMutedVoices);
  };
}

@wrapMethod(GameObject)
public final static func PlayVoiceOver(self: ref<GameObject>, voName: CName, debugInitialContext: CName, opt delay: Float, opt answeringEntityID: EntityID, opt canPlayInVehicle: Bool) -> DelayID {
  let empty: DelayID;
  let npc = self as NPCPuppet;
  if IsDefined(npc) && npc.PCOMantisVoiceHeld() { return empty; };
  return wrappedMethod(self, voName, debugInitialContext, delay, answeringEntityID, canPlayInVehicle);
}

// Seulement le policier exécuté, sur cette instance et jusqu'au détachement.
// Un retour à 100 % de vie via OnResurrected peut survenir après le contrôle CET.
@addField(NPCPuppet)
private let pcoPoliceFinishUntil: Float;

@addMethod(NPCPuppet)
public final func PCOMantisMarkPoliceFinish() -> Void {
  if this.IsPrevention() || this.IsCharacterPolice() {
    this.pcoPoliceFinishUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 45.0;
  };
}

@addMethod(NPCPuppet)
private final func PCOMantisMissingLimb() -> Bool {
  let comp = this.GetDismembermentComponent();
  if !IsDefined(comp) {
    return false;
  };
  let count = comp.GetDismemberedLimbCount();
  return count.fleshDismemberments + count.cyberDismemberments > 0u;
}

@addMethod(NPCPuppet)
public final func PCOMantisFinishPolice(player: ref<PlayerPuppet>, cut: Bool, opt interrupted: Bool) -> Bool {
  if !this.IsPrevention() && !this.IsCharacterPolice() {
    return false;
  };
  if interrupted && !this.PCOMantisMissingLimb() {
    return false;
  };
  this.PCOMantisKeepBody();
  if cut {
    this.PCOMantisMarkPoliceFinish();
  };
  this.Kill(player, true, false);
  return true;
}

@addMethod(NPCPuppet)
public final func PCOMantisTracePoliceRevive() -> Void {}

@wrapMethod(NPCPuppet)
protected func OnResurrected() -> Void {
  let until = this.pcoPoliceFinishUntil;
  this.pcoPoliceFinishUntil = 0.0;
  wrappedMethod();
  if until > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) && this.PCOMantisMissingLimb() {
    this.PCOMantisTracePoliceRevive();
    this.Kill(GetPlayer(this.GetGame()), true, false);
  };
}

@addMethod(NPCPuppet)
public final func PCOMantisGuardCombo(active: Bool) -> Void {
  if active { this.PCOMantisComboVoice(true); };
  this.pcoComboUntil = active ? EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 0.75 : 0.0;
}

@addMethod(NPCPuppet)
public final func PCOMantisGuardActive() -> Bool {
  return this.pcoComboUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
}

// Retourne vrai si un coup mortel a été retenu : l'ennemi doit mourir au retrait de la lame.
// Les boss (phases scriptées) et les personnages immortels gardent le comportement du jeu.
@addMethod(NPCPuppet)
public final func PCOMantisLodge(active: Bool) -> Bool {
  if !active || this.IsBoss() || this.IsDead()
    || GameInstance.GetGodModeSystem(this.GetGame()).HasGodMode(this.GetEntityID(), gameGodModeType.Immortal)
    || GameInstance.GetGodModeSystem(this.GetGame()).HasGodMode(this.GetEntityID(), gameGodModeType.Invulnerable) {
    this.pcoLodgedUntil = 0.0;
    return false;
  };
  this.pcoLodgedUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 0.75;
  return GameInstance.GetStatPoolsSystem(this.GetGame())
    .GetStatPoolValue(Cast<StatsObjectID>(this.GetEntityID()), gamedataStatPoolType.Health, true) <= 1.5;
}

@addMethod(NPCPuppet)
public final func PCOMantisLodgeActive() -> Bool {
  return this.pcoLodgedUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
}

// Un estoc transperce, il ne tranche pas. Tant que la lame est plantée et juste après le retrait, le jeu ne peut
// pas arracher de tête ni de membre à cette cible ; une vraie coupe du mod reste permise.
@addField(NPCPuppet)
private let pcoSpareUntil: Float;

@addField(NPCPuppet)
private let pcoOwnCutUntil: Float;

@addMethod(NPCPuppet)
public final func PCOMantisSpareLimbs(seconds: Float) -> Void {
  let until = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + ClampF(seconds, 0.0, 2.0);
  this.pcoSpareUntil = MaxF(this.pcoSpareUntil, until);
}

@addMethod(NPCPuppet)
public final func PCOMantisAllowCut() -> Void {
  this.pcoOwnCutUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 0.35;
}

@addMethod(NPCPuppet)
public final func PCOMantisLimbsSpared() -> Bool {
  let now = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
  return this.pcoSpareUntil > now && this.pcoOwnCutUntil <= now;
}

@addMethod(NPCPuppet)
public final func PCOMantisTraceSpared(part: Int32) -> Void {}

@wrapMethod(HitReactionComponent)
private final func DismembermentConditions() -> Bool {
  if IsDefined(this.m_ownerNPC) && this.m_ownerNPC.PCOMantisLimbsSpared() {
    return false;
  };
  return wrappedMethod();
}

@wrapMethod(DismembermentComponent)
public final static func RequestDismemberment(obj: ref<GameObject>, bodyPart: gameDismBodyPart, woundType: gameDismWoundType, opt hitPosition: Vector4, opt isCritical: Bool, opt debrisPath: String, opt debrisStrength: Float) -> Void {
  let npc = obj as NPCPuppet;
  if IsDefined(npc) && NotEquals(bodyPart, gameDismBodyPart.BODY) && npc.PCOMantisLimbsSpared() {
    npc.PCOMantisTraceSpared(EnumInt(bodyPart));
    return;
  };
  wrappedMethod(obj, bodyPart, woundType, hitPosition, isCritical, debrisPath, debrisStrength);
}

// 0 : chair ; 1 : protection (gilet de corpo, cyberware lourd) ; 2 : châssis métallique.
@addMethod(NPCPuppet)
public final func PCOMantisBodyHardness() -> Int32 {
  if this.IsMechanical() || this.IsAndroid() || this.IsMech() || this.IsCerberus() {
    return 2;
  };
  if this.IsMassive() || this.IsMaxTac() || this.IsCharacterCyberpsycho() {
    return 1;
  };
  let record = this.GetRecord();
  if !IsDefined(record) || !IsDefined(record.Affiliation()) || this.IsCharacterCivilian() {
    return 0;
  };
  let side = record.Affiliation().Type();
  if Equals(side, gamedataAffiliation.Maelstrom) || Equals(side, gamedataAffiliation.Arasaka)
    || Equals(side, gamedataAffiliation.Militech) || Equals(side, gamedataAffiliation.KangTao) {
    return 1;
  };
  return 0;
}

// Lame brûlante plantée : même chance d'inflammation que les coups de lame chauffée.
@addMethod(PlayerPuppet)
public final func PCOMantisLodgedBurn(target: ref<NPCPuppet>, heat: Float) -> Bool {
  return PCOMantisTryHeatIgnite(this, target, heat);
}

@addMethod(NPCPuppet)
public final func PCOMantisTraceBreach() -> Void {}

// Lames tenues en main que le mod suit : katanas et couteaux.
private func PCOIsHandBlade(weapon: wref<WeaponObject>) -> Bool {
  return IsDefined(weapon) && (WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Katana)
    || WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Knife)
    || WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_ShortBlade));
}

// Le port reste seul responsable des frappes ordinaires de ces lames. Un combo
// ou un bond réserve provisoirement le contact de cette instance uniquement.
@addField(PlayerPuppet)
private let pcoKatanaOwner: wref<WeaponObject>;

@addField(PlayerPuppet)
private let pcoKatanaUntil: Float;

@addMethod(PlayerPuppet)
public final func PCOKatanaContactGate(weapon: ref<WeaponObject>, seconds: Float) -> Bool {
  if seconds <= 0.0 {
    if this.pcoKatanaOwner == weapon {
      this.pcoKatanaOwner = null;
      this.pcoKatanaUntil = 0.0;
    };
    return true;
  };
  if !PCOIsHandBlade(weapon) || GameObject.GetActiveWeapon(this) != weapon {
    return false;
  };
  this.pcoKatanaOwner = weapon;
  this.pcoKatanaUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + MinF(seconds, 0.30);
  return true;
}

@addMethod(PlayerPuppet)
public final func PCOKatanaReserved(weapon: wref<WeaponObject>) -> Bool {
  return IsDefined(weapon) && this.pcoKatanaOwner == weapon
    && this.pcoKatanaUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()))
    && GameObject.GetActiveWeapon(this) == weapon;
}

// Au couteau, la gâchette sert au demi-tour dans la main. Tenue, elle fait aussi
// passer le jeu en attaque chargée : son animation retourne elle-même le couteau,
// puis y reste bloquée, car le port refuse l'attaque au bouton qui devrait suivre.
// La frappe forte du port lit la gâchette directement et ne dépend pas de cet état.
@addField(PlayerPuppet)
private let pcoKnifeTriggerOwner: wref<WeaponObject>;

@addField(PlayerPuppet)
private let pcoKnifeTriggerUntil: Float;

@addMethod(PlayerPuppet)
public final func PCOKnifeTrigger(weapon: ref<WeaponObject>, seconds: Float) -> Bool {
  if !IsDefined(weapon) || !WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Knife)
    && !WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_ShortBlade) {
    return false;
  };
  this.pcoKnifeTriggerOwner = weapon;
  this.pcoKnifeTriggerUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + ClampF(seconds, 0.0, 1.0);
  return true;
}

@addMethod(PlayerPuppet)
public final func PCOKnifeOwnsTrigger() -> Bool {
  return IsDefined(this.pcoKnifeTriggerOwner)
    && this.pcoKnifeTriggerUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()))
    && GameObject.GetActiveWeapon(this) == this.pcoKnifeTriggerOwner;
}

@wrapMethod(MeleeTransition)
protected const final func ShouldHold(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>, opt skipDurationCheck: Bool, opt skipPressCount: Bool) -> Bool {
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.PCOKnifeOwnsTrigger() {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface, skipDurationCheck, skipPressCount);
}

// Le jeu diffuse le signal Dying même après un Kill sans attaque. Sur une
// extraction furtive seulement, couper ce cri à sa source. Le corps reste
// visible et les réactions visuelles aux actions de V restent intactes.
@addField(NPCPuppet)
private let pcoKnifeDeathUntil: Float;

@addMethod(NPCPuppet)
public final func PCOKnifeFinal() -> Void {
  this.pcoKnifeDeathUntil = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + 1.50;
  this.PCOMantisComboVoice(true);
}

@addMethod(NPCPuppet)
public final func PCOKnifeDeathQuiet() -> Bool {
  return this.pcoKnifeDeathUntil > EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) && this.IsDead();
}

@wrapMethod(StimBroadcasterComponent)
public func TriggerSingleBroadcast(contextOwner: wref<GameObject>, gdStimType: gamedataStimType, opt radius: Float, opt investigateData: stimInvestigateData, opt propagationChange: Bool) -> Void {
  if Equals(gdStimType, gamedataStimType.Dying) {
    let source = contextOwner as NPCPuppet;
    if IsDefined(source) && source.PCOKnifeDeathQuiet() { return; };
  };
  wrappedMethod(contextOwner, gdStimType, radius, investigateData, propagationChange);
}

@wrapMethod(StimBroadcasterComponent)
public func AddActiveStimuli(contextOwner: wref<GameObject>, gdStimType: gamedataStimType, opt lifetime: Float, opt radius: Float, opt investigateData: stimInvestigateData, opt propagationChange: Bool, opt shouldOverride: Bool) -> Void {
  if Equals(gdStimType, gamedataStimType.Dying) {
    let source = contextOwner as NPCPuppet;
    if IsDefined(source) && source.PCOKnifeDeathQuiet() { return; };
  };
  wrappedMethod(contextOwner, gdStimType, lifetime, radius, investigateData, propagationChange, shouldOverride);
}

// Seul le regard de cette cible sur ce joueur est suspendu. Si une autre
// mécanique a déjà posé une exclusion, ne pas s'en attribuer la propriété.
public class PCOKnifeWatch extends DelayCallback {
  public let target: wref<NPCPuppet>;
  public let playerID: EntityID;
  public let untilTime: Float;
  public let owned: Bool;
  public let closed: Bool;

  public func Close() -> Void {
    if this.closed { return; };
    this.closed = true;
    if this.owned && IsDefined(this.target) && IsDefined(this.target.GetSensesComponent()) {
      let senses = this.target.GetSensesComponent();
      senses.RemoveDetectionOverwrite(this.playerID);
    };
  }

  public func Call() -> Void {
    if this.closed || !IsDefined(this.target) { return; };
    let remaining = this.untilTime - EngineTime.ToFloat(GameInstance.GetEngineTime(this.target.GetGame()));
    if remaining <= 0.0 || !this.target.IsAttached() || this.target.IsDead() {
      this.Close();
    } else {
      GameInstance.GetDelaySystem(this.target.GetGame()).DelayCallback(this, MaxF(0.05, remaining));
    };
  }
}

@addField(NPCPuppet)
private let pcoKnifeWatch: ref<PCOKnifeWatch>;

@addMethod(NPCPuppet)
public final func PCOKnifeWatchPlayer(player: ref<PlayerPuppet>, expires: Float) -> Void {
  let senses = this.GetSensesComponent();
  if !IsDefined(senses) || !IsDefined(player) { return; };
  let id = player.GetEntityID();
  let watch = this.pcoKnifeWatch;
  if !IsDefined(watch) || watch.closed || watch.playerID != id {
    if IsDefined(watch) { watch.Close(); };
    watch = new PCOKnifeWatch();
    watch.target = this;
    watch.playerID = id;
    this.pcoKnifeWatch = watch;
    GameInstance.GetDelaySystem(this.GetGame()).DelayCallback(watch, 0.30);
  };
  watch.untilTime = expires;
  if !senses.HasDetectionOverwrite(id) {
    senses.SetDetectionOverwrite(id);
    watch.owned = true;
  };
}

@addMethod(NPCPuppet)
public final func PCOKnifeWatchEnd() -> Void {
  if IsDefined(this.pcoKnifeWatch) {
    this.pcoKnifeWatch.Close();
    this.pcoKnifeWatch = null;
  };
}

// Réserver uniquement la mêlée du couteau tenu. Une rotation à vide ne frappe
// personne. Un estoc discret vise une seule cible. Les deux baux expirent même
// si CET disparaît. OnHit déclenche aussi des stimuli indépendants des dégâts.
@addField(PlayerPuppet)
private let pcoQuietKnife: wref<WeaponObject>;

@addField(PlayerPuppet)
private let pcoQuietTarget: wref<NPCPuppet>;

@addField(PlayerPuppet)
private let pcoQuietUntil: Float;

@addField(PlayerPuppet)
private let pcoTurnUntil: Float;

@addMethod(PlayerPuppet)
public final func PCOKnifeContact(weapon: ref<WeaponObject>, seconds: Float, opt target: ref<NPCPuppet>) -> Bool {
  if !IsDefined(weapon) || GameObject.GetActiveWeapon(this) != weapon
    || !(WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Knife)
      || WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_ShortBlade)) {
    return false;
  };
  if this.pcoQuietKnife != weapon {
    this.pcoTurnUntil = 0.0;
    this.pcoQuietUntil = 0.0;
    this.pcoQuietKnife = weapon;
  };
  let expires = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame())) + ClampF(seconds, 0.0, 0.30);
  if IsDefined(target) {
    target.PCOKnifeWatchPlayer(this, expires);
    this.pcoQuietTarget = target;
    this.pcoQuietUntil = expires;
  } else {
    this.pcoTurnUntil = expires;
  };
  return true;
}

@addMethod(PlayerPuppet)
public final func PCOKnifeQuiet(weapon: wref<WeaponObject>, target: ref<NPCPuppet>) -> Bool {
  if !IsDefined(weapon) || weapon != this.pcoQuietKnife || GameObject.GetActiveWeapon(this) != weapon {
    return false;
  };
  let now = EngineTime.ToFloat(GameInstance.GetEngineTime(this.GetGame()));
  return this.pcoTurnUntil > now || (this.pcoQuietTarget == target && this.pcoQuietUntil > now);
}

// Seul un retrait abdominal discret est compté ici. Les impacts ordinaires
// suivent toujours le calcul d'arme du jeu. Renvoyer 2 pour la dernière plaie
// afin de finir par le même chemin que le coup vital et de libérer la cible.
@addMethod(PlayerPuppet)
public final func PCOKnifeAbdomen(target: ref<NPCPuppet>, weapon: ref<WeaponObject>) -> Int32 {
  if !IsDefined(target) || !target.IsAttached() || target.IsDead() || target.IsBoss() || target.IsMaxTac()
    || !this.PCOKnifeQuiet(weapon, target) || target != this.pcoQuietTarget
    || GameInstance.GetGodModeSystem(this.GetGame()).HasGodMode(target.GetEntityID(), gameGodModeType.Immortal)
    || GameInstance.GetGodModeSystem(this.GetGame()).HasGodMode(target.GetEntityID(), gameGodModeType.Invulnerable) {
    return 0;
  };
  let stats = GameInstance.GetStatPoolsSystem(this.GetGame());
  let id = Cast<StatsObjectID>(target.GetEntityID());
  let pct = stats.GetStatPoolValue(id, gamedataStatPoolType.Health, true);
  let hp = stats.GetStatPoolValue(id, gamedataStatPoolType.Health, false);
  if pct <= 0.0 || hp <= 0.0 { return 0; };
  if pct <= 34.0 { return 2; };
  stats.RequestChangingStatPoolValue(id, gamedataStatPoolType.Health, -34.0 * hp / pct, this, false, false);
  return 1;
}

// Le bruit d'impact est produit par l'effet d'arme avant OnHit, même quand
// les dégâts sont annulés. Ne filtrer que le contact réservé. Les témoins
// continuent de voir V, la victime et sa chute.
@wrapMethod(MeleeHitAnimEventExecutor)
private final func IsMuted(ctx: EffectScriptContext, applierCtx: EffectExecutionScriptContext) -> Bool {
  let owner = EffectScriptContext.GetInstigator(ctx) as PlayerPuppet;
  if IsDefined(owner) {
    let victim = EffectExecutionScriptContext.GetTarget(applierCtx) as NPCPuppet;
    let blade = EffectScriptContext.GetWeapon(ctx) as WeaponObject;
    if IsDefined(victim) && owner.PCOKnifeQuiet(blade, victim) {
      victim.PCOKnifeQuietImpact();
      return true;
    };
  };
  return wrappedMethod(ctx, applierCtx);
}

@addMethod(NPCPuppet)
public final func PCOKnifeQuietImpact() -> Void {}

@addMethod(NPCPuppet)
public final func PCOKnifeFiltered() -> Void {}

@wrapMethod(NPCPuppet)
protected cb func OnHit(evt: ref<gameHitEvent>) -> Bool {
  if IsDefined(evt) && !evt.projectionPipeline && IsDefined(evt.attackData)
    && AttackData.IsMelee(evt.attackData.GetAttackType()) {
    let owner = evt.attackData.GetInstigator() as PlayerPuppet;
    let attack = evt.attackData.GetAttackDefinition() as Attack_GameEffect;
    if IsDefined(owner) && (!IsDefined(attack) || !attack.pcoHandBladePenetration)
      && owner.PCOKnifeQuiet(evt.attackData.GetWeapon(), this) {
      this.PCOKnifeFiltered();
      return false;
    };
  };
  return wrappedMethod(evt);
}

// Le port filtre les coups de mêlée à l'entrée de ProcessPipeline : il y reconnaît ses propres attaques au record
// (2 s) ou à l'adresse de l'objet, et rejette les nôtres comme copies d'un coup déjà compté. Nos coups ciblés
// passent donc ce filtre sous un type neutre ; ProcessPipeline, appelé derrière lui, rend le vrai type.
@addField(gameHitEvent)
private let pcoMantisTypeHidden: Bool;

@addField(gameHitEvent)
private let pcoMantisTrueType: gamedataAttackType;

@addMethod(gameHitEvent)
public final func PCOMantisHideType() -> Void {
  if this.pcoMantisTypeHidden || this.projectionPipeline || !IsDefined(this.attackData) {
    return;
  };
  let attack = this.attackData.GetAttackDefinition() as Attack_GameEffect;
  if IsDefined(attack) && attack.pcoHandBladePenetration && !attack.pcoMantisDiveHit
    && IsDefined(this.target) && this.target.GetEntityID() == attack.pcoMantisHybridTarget
    && AttackData.IsMelee(this.attackData.GetAttackType()) {
    this.pcoMantisTrueType = this.attackData.GetAttackType();
    this.pcoMantisTypeHidden = true;
    this.attackData.SetAttackType(gamedataAttackType.Effect);
  };
}

@addMethod(gameHitEvent)
public final func PCOMantisRestoreType() -> Void {
  if this.pcoMantisTypeHidden {
    this.pcoMantisTypeHidden = false;
    if IsDefined(this.attackData) {
      this.attackData.SetAttackType(this.pcoMantisTrueType);
    };
  };
}

@wrapMethod(GameObject)
protected func ProcessDamagePipeline(evt: ref<gameHitEvent>) -> Void {
  if IsDefined(evt) {
    evt.PCOMantisHideType();
  };
  wrappedMethod(evt);
}

@wrapMethod(DamageSystem)
private final func ProcessPipeline(hitEvent: ref<gameHitEvent>, cache: ref<CacheData>) -> Void {
  let attack: ref<Attack_GameEffect>;
  hitEvent.PCOMantisRestoreType();
  if IsDefined(hitEvent.attackData) {
    if !hitEvent.projectionPipeline && hitEvent.attackData.HasFlag(hitFlag.BreachExplosion) {
      let npc = hitEvent.target as NPCPuppet;
      if IsDefined(npc) && npc.PCOMantisGuardActive() {
        npc.PCOMantisTraceBreach();
        return;
      };
    };
    attack = hitEvent.attackData.GetAttackDefinition() as Attack_GameEffect;
    if !hitEvent.projectionPipeline && AttackData.IsMelee(hitEvent.attackData.GetAttackType())
      && !hitEvent.attackData.HasFlag(hitFlag.FinisherTriggered)
      && IsDefined(hitEvent.target as NPCPuppet) {
      let owner = hitEvent.attackData.GetInstigator() as PlayerPuppet;
      if IsDefined(owner) && owner.PCOKatanaReserved(hitEvent.attackData.GetWeapon())
        && (!IsDefined(attack) || (!attack.pcoMantisDiveStrike && !attack.pcoMantisWorldOnly
          && !EntityID.IsDefined(attack.pcoMantisHybridTarget) && !EntityID.IsDefined(attack.pcoMantisWorldTarget))) {
        return;
      };
    };
  };
  if IsDefined(attack) {
    if EntityID.IsDefined(attack.pcoMantisHybridTarget) {
      if hitEvent.projectionPipeline || !IsDefined(hitEvent.target)
        || hitEvent.target.GetEntityID() != attack.pcoMantisHybridTarget {
        return;
      };
    };
    if attack.pcoMantisDiveStrike {
      if attack.pcoMantisDiveHit {
        return;
      };
      attack.pcoMantisDiveHit = true;
    };
    if attack.pcoMantisWorldOnly || EntityID.IsDefined(attack.pcoMantisWorldTarget) {
      if hitEvent.projectionPipeline || !IsDefined(hitEvent.target) || IsDefined(hitEvent.target as ScriptedPuppet) {
        return;
      };
      if EntityID.IsDefined(attack.pcoMantisWorldTarget)
        && hitEvent.target.GetEntityID() != attack.pcoMantisWorldTarget {
        return;
      };
    };
  };
  wrappedMethod(hitEvent, cache);
}

private func PCOMantisIsDestructibleMaterial(matLower: String) -> Bool {
  return StrContains(matLower, "glass") || StrContains(matLower, "plexiglass")
    || StrContains(matLower, "neon") || StrContains(matLower, "wood")
    || StrContains(matLower, "plastic") || StrContains(matLower, "ceramic")
    || StrContains(matLower, "cardboard") || StrContains(matLower, "paper")
    || StrContains(matLower, "metal_car") || StrContains(matLower, "car_metal")
    || StrContains(matLower, "electronic");
}

// Retourne 2 si un destructible / vitre / véhicule est touché, 3 si un pneu est crevé et 0 sinon.
@addMethod(PlayerPuppet)
public final func PCOMantisWorldStrike(weapon: ref<WeaponObject>, startPos: Vector4, endPos: Vector4, strong: Bool) -> Int32 {
  if !IsDefined(weapon) && !ItemID.IsValid(this.PCOMantisGetInstalledArmsItem()) {
    return 0;
  };
  let queries = GameInstance.GetSpatialQueriesSystem(this.GetGame());
  if !IsDefined(queries) {
    return 0;
  };
  let trace: TraceResult;
  let hit = queries.SyncRaycastByQueryPreset(startPos, endPos, n"Bullet logic", trace, false, false);
  if !hit || !TraceResult.IsValid(trace) {
    return 0;
  };
  let hitPos = new Vector4(trace.position.X, trace.position.Y, trace.position.Z, 1.0);
  let entity = PCOMantisTraceHitEntity(trace);
  if IsDefined(entity) && (entity == this || IsDefined(entity as ScriptedPuppet)) {
    return 0;
  };

  let matLower = StrLower(NameToString(trace.material));
  if StrContains(matLower, "flesh") || StrContains(matLower, "meat") {
    return 0;
  };

  let isGlassMat = StrContains(matLower, "glass") || StrContains(matLower, "plexiglass");
  let wheeled = entity as WheeledObject;
  if IsDefined(wheeled) && !isGlassMat {
    if PCOMantisTryPopTire(wheeled, hitPos, matLower) {
      return 3;
    };
  };

  let obj = entity as GameObject;
  if IsDefined(obj) {
    let pd = obj.FindComponentByName(n"destruction") as PhysicalDestructionComponent;
    if !IsDefined(pd) {
      pd = obj.FindComponentByName(n"physicalDestruction") as PhysicalDestructionComponent;
    };
    if IsDefined(pd) && !pd.IsFractured() {
      pd.TriggerDestruction(strong ? 10.0 : 6.5);
      return 2;
    };
  } else if !PCOMantisIsDestructibleMaterial(matLower) {
    return 0;
  };

  let rec = IsDefined(weapon)
    ? PCOMantisPickWeaponAttackRecord(weapon, strong)
    : PCOMantisPickArmsAttackRecord(this, strong);
  if !IsDefined(rec) {
    return 0;
  };
  let ctx: AttackInitContext;
  ctx.record = rec;
  ctx.instigator = this;
  ctx.source = this;
  if IsDefined(weapon) {
    ctx.weapon = weapon;
  };
  let attack = IAttack.Create(ctx) as Attack_GameEffect;
  if !IsDefined(attack) {
    return 0;
  };
  attack.pcoMantisWorldOnly = true;
  if IsDefined(obj) {
    attack.pcoMantisWorldTarget = obj.GetEntityID();
  };
  let effect = attack.PrepareAttack(this);
  if !IsDefined(effect) {
    return 0;
  };
  let delta = endPos - startPos;
  delta.W = 0.0;
  let dist = Vector4.Length(delta);
  let dir = dist > 0.005 ? Vector4.Normalize(delta) : this.GetWorldForward();
  let sweepStart = hitPos - dir * 0.16;
  sweepStart.W = 1.0;
  let defs = GetAllBlackboardDefs().EffectSharedData;
  let shared = effect.GetSharedData();
  EffectData.SetVariant(shared, defs.attack, ToVariant(attack));
  EffectData.SetVector(shared, defs.box, new Vector4(0.24, 0.24, 0.24, 0.0));
  EffectData.SetFloat(shared, defs.duration, 0.06);
  EffectData.SetVector(shared, defs.position, sweepStart);
  EffectData.SetQuat(shared, defs.rotation, Quaternion.BuildFromDirectionVector(dir));
  EffectData.SetVector(shared, defs.forward, dir);
  EffectData.SetFloat(shared, defs.range, ClampF(dist + 0.22, 0.28, 0.78));
  EffectData.SetInt(shared, defs.attackNumber, 0);
  EffectData.SetName(shared, defs.impactOrientationSlot, rec.ImpactFxSlot());
  EffectData.SetFloat(shared, defs.charge, IsDefined(weapon) ? WeaponObject.GetWeaponChargeNormalized(weapon) : 0.0);
  EffectData.SetBool(shared, defs.meleeCleave, false);
  EffectData.SetBool(shared, defs.ignoreMountedVehicleCollision, true);
  if IsDefined(weapon) {
    EffectData.SetVariant(shared, defs.fxPackage, ToVariant(weapon.GetFxPackage()));
  };
  EffectData.SetBool(shared, defs.playerOwnedWeapon, true);
  if attack.StartAttack() {
    return 2;
  };
  return 0;
}

// Démembre un cadavre (bodyPartInt : 0=LEFT_ARM, 1=RIGHT_ARM, 2=LEFT_LEG, 3=RIGHT_LEG, 4=HEAD, 5=BODY).
@addMethod(PlayerPuppet)
public final func PCOMantisDismemberCorpse(target: ref<NPCPuppet>, bodyPartInt: Int32, hitPos: Vector4) -> Bool {
  if !IsDefined(target) || !target.IsAttached() || !target.IsDead() {
    return false;
  };
  let comp = target.GetDismembermentComponent();
  if !IsDefined(comp) {
    return false;
  };
  if bodyPartInt < 0 || bodyPartInt > 5 {
    return false;
  };
  let part = IntEnum<gameDismBodyPart>(bodyPartInt);
  target.PCOMantisAllowCut();
  let count = comp.GetDismemberedLimbCount();
  let baseline = Cast<Int32>(count.fleshDismemberments + count.cyberDismemberments);
  target.PCOMantisTraceCorpseCut(n"initial_clean", bodyPartInt, baseline);
  DismembermentComponent.RequestDismemberment(target, part, gameDismWoundType.CLEAN, hitPos, true);
  if NotEquals(part, gameDismBodyPart.BODY) {
    let retry = new PCOMantisCorpseDismRetry();
    retry.target = target;
    retry.part = part;
    retry.hitPos = hitPos;
    retry.baseline = baseline;
    retry.tries = 1;
    GameInstance.GetDelaySystem(this.GetGame()).DelayCallback(retry, 0.06);
  };
  return true;
}

// Maintient un ennemi vivant empalé via AIHoldPositionCommand, ou l'achève instantanément en ragdoll pour le porter.
@addMethod(PlayerPuppet)
public final func PCOMantisImpaleLiving(target: ref<NPCPuppet>, enable: Bool, killToRagdoll: Bool) -> Bool {
  if !IsDefined(target) || !target.IsAttached() {
    return false;
  };
  if killToRagdoll {
    target.PCOMantisClearImpaleHold();
    StatusEffectHelper.RemoveStatusEffect(target, t"BaseStatusEffect.NewPerkFinisherStun");
    target.UnsetIndividualTimeDilation(n"None");
    if !target.IsDead() {
      target.Kill(this, true, false);
    };
    if ScriptedPuppet.CanRagdoll(target) && !target.IsRagdolling() {
      target.QueueEvent(CreateForceRagdollEvent(n"pco_mantis_impale"));
    };
    return true;
  };
  if !enable {
    target.PCOMantisClearImpaleHold();
    target.UnsetIndividualTimeDilation(n"None");
    return true;
  };
  if target.IsDead() || target.IsRagdolling() || target.IsBoss() || target.IsMaxTac() {
    return false;
  };
  let ai = target.GetAIControllerComponent();
  if !IsDefined(ai) {
    return false;
  };
  target.PCOMantisClearImpaleHold();
  if !IsDefined(ai.GetEnqueuedOrExecutingCommand(n"AIMoveCommand", true)) {
    let cmd = new AIHoldPositionCommand();
    cmd.duration = -1.0;
    if ai.SendCommand(cmd) {
      let hold = new PCOMantisImpaleHoldState();
      hold.command = cmd;
      target.pcoImpaleHold = hold;
    };
  };
  return true;
}

// Repositionne un ennemi vivant empalé le long du mouvement de la lame (doNavTest = false).
@addMethod(PlayerPuppet)
public final func PCOMantisMoveImpaledLiving(target: ref<NPCPuppet>, worldPos: Vector4, yawDeg: Float) -> Bool {
  if !IsDefined(target) || !target.IsAttached() || target.IsDead() || target.IsRagdolling() {
    return false;
  };
  let ai = target.GetAIControllerComponent();
  if !IsDefined(ai) {
    return false;
  };
  let cmd = new AITeleportCommand();
  cmd.position = worldPos;
  cmd.rotation = yawDeg;
  cmd.doNavTest = false;
  return ai.SendCommand(cmd);
}

// Empêche le vieux shader de sang vanilla basse résolution (et ses traces blanches/grises
// résiduelles après chiburi) d'être déclenché sur une lame dont le sang est géré par le mod.
// Mantis : le jeu ne déclenche l'effet que s'il n'a pas encore de tableau de valeurs. Un tableau
// provisoire laisse passer les sons et vibrations du coup sans allumer l'effet.
@wrapMethod(WeaponObject)
protected cb func OnMeleeHitEvent(evt: ref<MeleeHitEvent>) -> Bool {
  if WeaponObject.IsOfType(this.GetItemID(), gamedataItemType.Wea_Katana) && !evt.hitBlocked {
    this.PCOMantisResetMeleeBlood();
    return false;
  };
  if WeaponObject.IsOfType(this.GetItemID(), gamedataItemType.Cyb_MantisBlades)
    && IsDefined(evt.instigator) && evt.instigator.IsPlayer() {
    this.m_meleeHitEffectBlackboard = new worldEffectBlackboard();
    let handled = wrappedMethod(evt);
    this.PCOMantisResetMeleeBlood();
    return handled;
  };
  return wrappedMethod(evt);
}

// Nettoie ou renforce les effets visuels de sang sur les lames (vanilla + chiburi).
@addMethod(WeaponObject)
public final func PCOMantisResetMeleeBlood() -> Void {
  this.m_meleeHitEffectValue = 0.0;
  if IsDefined(this.m_meleeHitEffectBlackboard) {
    this.m_meleeHitEffectBlackboard.SetValue(n"value", 0.0);
    this.m_meleeHitEffectBlackboard = null;
  };
}

@addMethod(WeaponObject)
public final func PCOMantisSetMeleeBloodValue(level: Float) -> Void {
  if WeaponObject.IsOfType(this.GetItemID(), gamedataItemType.Wea_Katana) {
    this.PCOMantisResetMeleeBlood();
    return;
  };
  let start = !IsDefined(this.m_meleeHitEffectBlackboard) || this.m_meleeHitEffectValue <= 0.0;
  this.m_meleeHitEffectValue = ClampF(level, 0.0, 1.0);
  if start {
    this.m_meleeHitEffectBlackboard = new worldEffectBlackboard();
  };
  this.m_meleeHitEffectBlackboard.SetValue(n"value", this.m_meleeHitEffectValue);
  if start {
    WeaponObject.TriggerWeaponEffects(this, gamedataFxAction.MeleeHit, this.m_meleeHitEffectBlackboard);
  };
}

@addMethod(PlayerPuppet)
public final func PCOMantisSetBladeBlood(weapon: ref<WeaponObject>, level: Float) -> Bool {
  if !IsDefined(weapon) {
    return false;
  };
  if WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Wea_Katana) {
    return this.PCOMantisCleanBladeBlood(weapon);
  };
  weapon.PCOMantisSetMeleeBloodValue(level);
  return true;
}

@addMethod(PlayerPuppet)
public final func PCOMantisCleanBladeBlood(weapon: ref<WeaponObject>) -> Bool {
  if !IsDefined(weapon) {
    return false;
  };
  weapon.PCOMantisResetMeleeBlood();
  WeaponObject.StopWeaponEffects(this, weapon, gamedataFxAction.MeleeHit);
  GameObjectEffectHelper.BreakEffectLoopEvent(weapon, n"blood");
  GameObjectEffectHelper.StopEffectEvent(weapon, n"blood");
  GameObjectEffectHelper.StopEffectEvent(weapon, n"blood_dripping");
  GameObjectEffectHelper.StopEffectEvent(weapon, n"melee_hit");
  return true;
}

@addMethod(PlayerPuppet)
public final func PCOMantisLeapCost(distance: Float) -> Void {
  PlayerStaminaHelpers.ModifyStaminaBasedOnLeapAttackDistance(this, true, distance, 5.0);
}

@addMethod(PlayerPuppet)
public final func PCOMantisLeapImpact(target: ref<NPCPuppet>, hitPos: Vector4, weapon: ref<WeaponObject>) -> Int32 {
  // En mode hybride, la main libre utilise le record ArmsCW de l’implant.
  return this.PCOMantisStrongImpact(target, hitPos, weapon, false);
}

// Impact plongeant VR à l'arrivée d'un air-dash sur un ennemi en contrebas :
// - Ciblé strictement sur `target` via `pcoMantisHybridTarget` (zéro dégât collatéral sur civils).
// - Soumet un seul coup puissant aux dégâts normaux de l'arme.
// - Retourne 1 si l'impact a été soumis au moteur, 0 sinon.
@addMethod(PlayerPuppet)
public final func PCOMantisAirDiveImpact(target: ref<NPCPuppet>, hitPos: Vector4, weapon: ref<WeaponObject>) -> Int32 {
  return this.PCOMantisStrongImpact(target, hitPos, weapon, true);
}

// Dégâts de pénétration / extraction au katana : ciblés strictement sur `target`,
// boîte d'impact resserrée sur la plaie anatomique, et modulation progressive des dégâts
// (entrée 0.35 -> profond 0.55 -> arrachage 1.0) via `pcoKatanaPenScale`.
@addMethod(PlayerPuppet)
public final func PCOKatanaPenetrationHit(target: ref<NPCPuppet>, hitPos: Vector4, weapon: ref<WeaponObject>, heavy: Bool) -> Int32 {
  return this.PCOKatanaPenetrationStrike(target, hitPos, weapon, heavy, 1.0);
}

@addMethod(PlayerPuppet)
public final func PCOKatanaPenetrationStrike(
  target: ref<NPCPuppet>,
  hitPos: Vector4,
  weapon: ref<WeaponObject>,
  heavy: Bool,
  dmgScale: Float
) -> Int32 {
  // Sans arme en main : lame Mantis hybride, attaque lue sur l'implant.
  if IsDefined(weapon) && !PCOIsHandBlade(weapon)
    && !WeaponObject.IsOfType(weapon.GetItemID(), gamedataItemType.Cyb_MantisBlades) {
    return 0;
  };
  if IsDefined(target) {
    target.PCOMantisSpareLimbs(0.75);
  };
  return this.PCOMantisWeaponImpactScaled(target, hitPos, weapon, false, heavy, dmgScale, true);
}

@addMethod(PlayerPuppet)
private final func PCOMantisStrongImpact(
  target: ref<NPCPuppet>,
  hitPos: Vector4,
  weapon: ref<WeaponObject>,
  plunge: Bool
) -> Int32 {
  return this.PCOMantisWeaponImpact(target, hitPos, weapon, plunge, true);
}

@addMethod(PlayerPuppet)
private final func PCOMantisWeaponImpact(
  target: ref<NPCPuppet>,
  hitPos: Vector4,
  weapon: ref<WeaponObject>,
  plunge: Bool,
  heavy: Bool
) -> Int32 {
  return this.PCOMantisWeaponImpactScaled(target, hitPos, weapon, plunge, heavy, 1.0, false);
}

@addMethod(PlayerPuppet)
private final func PCOMantisWeaponImpactScaled(
  target: ref<NPCPuppet>,
  hitPos: Vector4,
  weapon: ref<WeaponObject>,
  plunge: Bool,
  heavy: Bool,
  dmgScale: Float,
  tightBox: Bool
) -> Int32 {
  if !IsDefined(target) || !target.IsAttached() || target.IsDead() {
    return 0;
  };
  let rec = IsDefined(weapon)
    ? PCOMantisPickWeaponAttackRecord(weapon, heavy)
    : PCOMantisPickArmsAttackRecord(this, heavy);
  if IsDefined(rec) {
    let ctx: AttackInitContext;
    ctx.record = rec;
    ctx.instigator = this;
    ctx.source = this;
    if IsDefined(weapon) {
      ctx.weapon = weapon;
    };
    let attack = IAttack.Create(ctx) as Attack_GameEffect;
    if IsDefined(attack) {
      attack.pcoMantisHybridTarget = target.GetEntityID();
      attack.pcoMantisDiveStrike = true;
      attack.pcoHandBladePenetration = tightBox && IsDefined(weapon) && PCOIsHandBlade(weapon);
      attack.pcoKatanaPenScale = ClampF(dmgScale, 0.0, 1.6);
      let statMods: array<ref<gameStatModifierData>>;
      attack.GetStatModList(statMods);
      let effect = attack.PrepareAttack(this);
      if IsDefined(effect) {
        let dir = target.GetWorldPosition() - this.GetWorldPosition();
        dir.Z = plunge ? -0.35 : 0.0;
        dir.W = 0.0;
        dir = Vector4.Length(dir) > 0.05 ? Vector4.Normalize(dir) : this.GetWorldForward();
        let backDist = tightBox ? 0.14 : 0.24;
        let sweepStart = hitPos - dir * backDist;
        sweepStart.W = 1.0;
        let defs = GetAllBlackboardDefs().EffectSharedData;
        let shared = effect.GetSharedData();
        EffectData.SetVariant(shared, defs.attack, ToVariant(attack));
        EffectData.SetVariant(shared, defs.attackStatModList, ToVariant(statMods));
        EffectData.SetVector(shared, defs.box, tightBox ? new Vector4(0.22, 0.22, 0.22, 0.0) : new Vector4(0.45, 0.45, 0.45, 0.0));
        EffectData.SetFloat(shared, defs.duration, 0.08);
        EffectData.SetVector(shared, defs.position, sweepStart);
        EffectData.SetQuat(shared, defs.rotation, Quaternion.BuildFromDirectionVector(dir));
        EffectData.SetVector(shared, defs.forward, dir);
        EffectData.SetFloat(shared, defs.range, tightBox ? 0.44 : 0.90);
        EffectData.SetInt(shared, defs.attackNumber, 0);
        EffectData.SetName(shared, defs.impactOrientationSlot, rec.ImpactFxSlot());
        EffectData.SetBool(shared, defs.meleeCleave, false);
        EffectData.SetBool(shared, defs.ignoreMountedVehicleCollision, true);
        EffectData.SetBool(shared, defs.playerOwnedWeapon, true);
        return attack.StartAttack() ? 1 : 0;
      };
    };
  };

  return 0;
}

// ============================================================================
// Suppression du filtre visuel/audio de chute pendant la grimpade et la glissade Mantis
// ============================================================================
@addField(PlayerPuppet)
public let pcoMantisClimbNoFallFx: Bool;

@addField(PlayerPuppet)
public let pcoMantisWallAirReset: Bool;

@addMethod(PlayerPuppet)
public final func PCOMantisResetWallAirJump() -> Void {
  this.pcoMantisWallAirReset = true;
}

@addMethod(PlayerPuppet)
public final func PCOMantisSetClimbNoFallFx(active: Bool) -> Void {
  this.pcoMantisClimbNoFallFx = active;
  if active {
    GameObjectEffectHelper.StopEffectEvent(this, n"falling");
    GameObjectEffectHelper.BreakEffectLoopEvent(this, n"falling");
    GameObjectEffectHelper.StopEffectEvent(this, n"Player_falling_wind_loop");
    GameObject.PlaySoundEvent(this, n"lcm_falling_wind_loop_end");
  };
}

@wrapMethod(LocomotionAirEvents)
protected func OnUpdate(timeDelta: Float, stateContext: ref<StateContext>, scriptInterface: ref<StateGameScriptInterface>) -> Void {
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.pcoMantisWallAirReset {
    stateContext.SetPermanentIntParameter(n"currentNumberOfJumps", 1, true);
    player.pcoMantisWallAirReset = false;
  };
  if IsDefined(player) && player.pcoMantisClimbNoFallFx {
    this.m_resetFallingParametersOnExit = true;
    this.ResetFallingParameters(stateContext);
    this.StopEffect(scriptInterface, n"falling");
    this.BreakEffectLoop(scriptInterface, n"falling");
    this.StopEffect(scriptInterface, n"Player_falling_wind_loop");
    this.PlaySound(n"lcm_falling_wind_loop_end", scriptInterface);
    this.SetBlackboardIntVariable(scriptInterface, GetAllBlackboardDefs().PlayerStateMachine.Fall, EnumInt(gamePSMFallStates.Default));
    this.SetBlackboardIntVariable(scriptInterface, GetAllBlackboardDefs().PlayerStateMachine.Landing, EnumInt(gamePSMLandingState.Default));
    stateContext.SetPermanentIntParameter(n"LandingType", EnumInt(LandingType.Off), true);
    stateContext.SetPermanentFloatParameter(n"ImpactSpeed", 0.0, true);
    stateContext.SetPermanentFloatParameter(n"InAirDuration", 0.0, true);
    let landingAnimFeature = new AnimFeature_Landing();
    landingAnimFeature.impactSpeed = 0.0;
    landingAnimFeature.type = EnumInt(LandingType.Off);
    scriptInterface.SetAnimationParameterFeature(n"Landing", landingAnimFeature);
    this.SetAudioParameter(n"RTPC_Vertical_Velocity", 0.0, scriptInterface);
    this.SetAudioParameter(n"RTPC_Landing_Type", 0.0, scriptInterface);
    return;
  };
  wrappedMethod(timeDelta, stateContext, scriptInterface);
}

@wrapMethod(FallEvents)
protected func OnEnter(stateContext: ref<StateContext>, scriptInterface: ref<StateGameScriptInterface>) -> Void {
  wrappedMethod(stateContext, scriptInterface);
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.pcoMantisClimbNoFallFx {
    this.StopEffect(scriptInterface, n"falling");
    this.BreakEffectLoop(scriptInterface, n"falling");
    this.StopEffect(scriptInterface, n"Player_falling_wind_loop");
    this.PlaySound(n"lcm_falling_wind_loop_end", scriptInterface);
    this.SetBlackboardIntVariable(scriptInterface, GetAllBlackboardDefs().PlayerStateMachine.Fall, EnumInt(gamePSMFallStates.Default));
  };
}

@wrapMethod(LocomotionAirDecisions)
protected const func ToHardLand(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>) -> Bool {
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.pcoMantisClimbNoFallFx {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface);
}

@wrapMethod(LocomotionAirDecisions)
protected const func ToVeryHardLand(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>) -> Bool {
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.pcoMantisClimbNoFallFx {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface);
}

@wrapMethod(LocomotionAirDecisions)
protected const func ToDeathLand(const stateContext: ref<StateContext>, const scriptInterface: ref<StateGameScriptInterface>) -> Bool {
  let player = scriptInterface.executionOwner as PlayerPuppet;
  if IsDefined(player) && player.pcoMantisClimbNoFallFx {
    return false;
  };
  return wrappedMethod(stateContext, scriptInterface);
}
