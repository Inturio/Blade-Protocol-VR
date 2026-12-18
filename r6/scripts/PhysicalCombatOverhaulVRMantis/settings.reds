// Options en jeu via Mod Settings (Paramètres > Mod Settings > Blade Protocol VR – Mantis Overhaul),
// lues en direct par PhysicalCombatOverhaulVRMantis/init.lua.
// Sans Mod Settings ou Codeware, ce fichier n'est pas compilé et init.lua conserve Native Settings UI / CET.

@if(ModuleExists("ModSettingsModule") && ModuleExists("Codeware"))
public enum PCOMantisCueColor {
  JauneKiroshi = 0,
  Cyan = 1,
  Blanc = 2
}

@if(ModuleExists("ModSettingsModule") && ModuleExists("Codeware"))
public enum PCOMantisBulletAimMode {
  Hybride = 0,
  PhysiqueLame = 1,
  VersTireur = 2
}

@if(ModuleExists("ModSettingsModule") && ModuleExists("Codeware"))
public class PCOMantisVRModSettings extends ScriptableService {
  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "10")
  @runtimeProperty("ModSettings.displayName", "BPVR-physx")
  @runtimeProperty("ModSettings.description", "BPVR-physx-help")
  public let physxBlades: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "20")
  @runtimeProperty("ModSettings.displayName", "BPVR-hybridEnabled")
  @runtimeProperty("ModSettings.description", "BPVR-hybridEnabled-help")
  public let hybridEnabled: Bool = true;

  public let wallStopFallback: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "50")
  @runtimeProperty("ModSettings.displayName", "BPVR-openSensitivity")
  @runtimeProperty("ModSettings.description", "BPVR-openSensitivity-help")
  @runtimeProperty("ModSettings.min", "0")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  public let openSensitivity: Int32 = 50;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "60")
  @runtimeProperty("ModSettings.displayName", "BPVR-closeSensitivity")
  @runtimeProperty("ModSettings.description", "BPVR-closeSensitivity-help")
  @runtimeProperty("ModSettings.min", "0")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  public let closeSensitivity: Int32 = 50;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "70")
  @runtimeProperty("ModSettings.displayName", "BPVR-dynamicBlades")
  @runtimeProperty("ModSettings.description", "BPVR-dynamicBlades-help")
  public let dynamicBlades: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "80")
  @runtimeProperty("ModSettings.displayName", "BPVR-bladeAmplitude")
  @runtimeProperty("ModSettings.description", "BPVR-bladeAmplitude-help")
  @runtimeProperty("ModSettings.dependency", "dynamicBlades")
  @runtimeProperty("ModSettings.min", "0")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  public let bladeAmplitude: Int32 = 65;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "90")
  @runtimeProperty("ModSettings.displayName", "BPVR-bladeResponse")
  @runtimeProperty("ModSettings.description", "BPVR-bladeResponse-help")
  @runtimeProperty("ModSettings.dependency", "dynamicBlades")
  @runtimeProperty("ModSettings.min", "0")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  public let bladeResponse: Int32 = 50;

  // Dash au sol temporairement désactivé (sera retravaillé ultérieurement) ; le dash aérien reste actif.
  public let chargedLeap: Bool = false;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-movement")
  @runtimeProperty("ModSettings.category.order", "1")
  @runtimeProperty("ModSettings.order", "50")
  @runtimeProperty("ModSettings.displayName", "BPVR-climbSlideSpeed")
  @runtimeProperty("ModSettings.description", "BPVR-climbSlideSpeed-help")
  @runtimeProperty("ModSettings.min", "25")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  public let climbSlideSpeed: Int32 = 55;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-movement")
  @runtimeProperty("ModSettings.category.order", "1")
  @runtimeProperty("ModSettings.order", "60")
  @runtimeProperty("ModSettings.displayName", "BPVR-climbBackflip")
  @runtimeProperty("ModSettings.description", "BPVR-climbBackflip-help")
  public let climbBackflip: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "30")
  @runtimeProperty("ModSettings.displayName", "BPVR-parryEnabled")
  @runtimeProperty("ModSettings.description", "BPVR-parryEnabled-help")
  public let parryEnabled: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-blades")
  @runtimeProperty("ModSettings.category.order", "0")
  @runtimeProperty("ModSettings.order", "40")
  @runtimeProperty("ModSettings.displayName", "BPVR-bulletDeflect")
  @runtimeProperty("ModSettings.description", "BPVR-bulletDeflect-help")
  @runtimeProperty("ModSettings.dependency", "parryEnabled")
  public let bulletDeflectEnabled: Bool = true;

  public let bulletAimMode: PCOMantisBulletAimMode = PCOMantisBulletAimMode.Hybride;

  public let bulletRequirePerk: Bool = false;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-finishers")
  @runtimeProperty("ModSettings.category.order", "2")
  @runtimeProperty("ModSettings.order", "70")
  @runtimeProperty("ModSettings.displayName", "BPVR-enabled")
  @runtimeProperty("ModSettings.description", "BPVR-enabled-help")
  public let finishersEnabled: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-finishers")
  @runtimeProperty("ModSettings.category.order", "2")
  @runtimeProperty("ModSettings.order", "95")
  @runtimeProperty("ModSettings.displayName", "BPVR-resistance")
  @runtimeProperty("ModSettings.description", "BPVR-resistance-help")
  @runtimeProperty("ModSettings.dependency", "finishersEnabled")
  public let resistance: Bool = true;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-finishers")
  @runtimeProperty("ModSettings.category.order", "2")
  @runtimeProperty("ModSettings.order", "90")
  @runtimeProperty("ModSettings.displayName", "BPVR-comboSlow")
  @runtimeProperty("ModSettings.description", "BPVR-comboSlow-help")
  @runtimeProperty("ModSettings.min", "10")
  @runtimeProperty("ModSettings.max", "100")
  @runtimeProperty("ModSettings.step", "5")
  @runtimeProperty("ModSettings.dependency", "finishersEnabled")
  public let comboSlowPercent: Int32 = 30;

  public let comboFreezePercent: Int32 = 4;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-finishers")
  @runtimeProperty("ModSettings.category.order", "2")
  @runtimeProperty("ModSettings.order", "80")
  @runtimeProperty("ModSettings.displayName", "BPVR-comboHits")
  @runtimeProperty("ModSettings.description", "BPVR-comboHits-help")
  @runtimeProperty("ModSettings.min", "2")
  @runtimeProperty("ModSettings.max", "12")
  @runtimeProperty("ModSettings.step", "1")
  @runtimeProperty("ModSettings.dependency", "finishersEnabled")
  public let comboHits: Int32 = 6;

  public let targetOutline: Bool = false;

  public let extraBlood: Bool = false;

  public let cueColor: PCOMantisCueColor = PCOMantisCueColor.JauneKiroshi;

  public let cueOpacity: Int32 = 100;

  @runtimeProperty("ModSettings.mod", "Blade Protocol VR – Mantis Overhaul")
  @runtimeProperty("ModSettings.category", "BPVR-hud")
  @runtimeProperty("ModSettings.category.order", "3")
  @runtimeProperty("ModSettings.order", "100")
  @runtimeProperty("ModSettings.displayName", "BPVR-indicators")
  @runtimeProperty("ModSettings.description", "BPVR-indicators-help")
  public let combatIndicators: Bool = true;

  private cb func OnInitialize() {
    ModSettings.RegisterListenerToClass(this);
    ModSettings.RegisterListenerToModifications(this);
  }

  private cb func OnUninitialize() {
    ModSettings.UnregisterListenerToModifications(this);
    ModSettings.UnregisterListenerToClass(this);
  }

  public cb func OnModSettingsChange() -> Void {}

  public final func Values() -> array<Int32> {
    let values: array<Int32>;
    ArrayPush(values, this.physxBlades ? 1 : 0);
    ArrayPush(values, this.wallStopFallback ? 1 : 0);
    ArrayPush(values, this.finishersEnabled ? 1 : 0);
    ArrayPush(values, Clamp(this.comboFreezePercent, 0, 20));
    ArrayPush(values, this.targetOutline ? 1 : 0);
    ArrayPush(values, this.extraBlood ? 1 : 0);
    ArrayPush(values, EnumInt(this.cueColor) + 1);
    ArrayPush(values, Clamp(this.cueOpacity, 30, 100));
    ArrayPush(values, Clamp(this.climbSlideSpeed, 25, 100));
    ArrayPush(values, this.parryEnabled ? 1 : 0);
    ArrayPush(values, this.bulletDeflectEnabled ? 1 : 0);
    ArrayPush(values, EnumInt(this.bulletAimMode) + 1);
    ArrayPush(values, this.bulletRequirePerk ? 1 : 0);
    ArrayPush(values, this.hybridEnabled ? 1 : 0);
    ArrayPush(values, this.climbBackflip ? 1 : 0);
    ArrayPush(values, Clamp(this.comboSlowPercent, 10, 100));
    ArrayPush(values, Clamp(this.comboHits, 2, 12));
    ArrayPush(values, this.combatIndicators ? 1 : 0);
    ArrayPush(values, this.resistance ? 1 : 0);
    ArrayPush(values, Clamp(this.openSensitivity, 0, 100));
    ArrayPush(values, Clamp(this.closeSensitivity, 0, 100));
    ArrayPush(values, 0); // chargedLeap temporairement désactivé
    ArrayPush(values, this.dynamicBlades ? 1 : 0);
    ArrayPush(values, Clamp(this.bladeAmplitude, 0, 100));
    ArrayPush(values, Clamp(this.bladeResponse, 0, 100));
    return values;
  }

  public final func ApplyFromLua(values: array<Int32>) -> Void {
    if ArraySize(values) < 8 {
      return;
    };
    this.physxBlades = values[0] != 0;
    this.wallStopFallback = values[1] != 0;
    this.finishersEnabled = values[2] != 0;
    this.comboFreezePercent = Clamp(values[3], 0, 20);
    this.targetOutline = values[4] != 0;
    this.extraBlood = values[5] != 0;
    let colorIdx: Int32 = Clamp(values[6] - 1, 0, 2);
    this.cueColor = IntEnum<PCOMantisCueColor>(colorIdx);
    this.cueOpacity = Clamp(values[7], 30, 100);
    if ArraySize(values) >= 9 {
      this.climbSlideSpeed = Clamp(values[8], 25, 100);
    };
    if ArraySize(values) >= 13 {
      this.parryEnabled = values[9] != 0;
      this.bulletDeflectEnabled = values[10] != 0;
      let aimIdx: Int32 = Clamp(values[11] - 1, 0, 2);
      this.bulletAimMode = IntEnum<PCOMantisBulletAimMode>(aimIdx);
      this.bulletRequirePerk = values[12] != 0;
    };
    if ArraySize(values) >= 14 {
      this.hybridEnabled = values[13] != 0;
    };
    if ArraySize(values) >= 15 {
      this.climbBackflip = values[14] != 0;
    };
    if ArraySize(values) >= 16 {
      this.comboSlowPercent = Clamp(values[15], 10, 100);
    };
    if ArraySize(values) >= 22 {
      this.openSensitivity = Clamp(values[19], 0, 100);
      this.closeSensitivity = Clamp(values[20], 0, 100);
      this.chargedLeap = false;
    }
    if ArraySize(values) >= 25 {
      this.dynamicBlades = values[22] != 0;
      this.bladeAmplitude = Clamp(values[23], 0, 100);
      this.bladeResponse = Clamp(values[24], 0, 100);
    };
    if ArraySize(values) >= 19 {
      this.resistance = values[18] != 0;
    };
    if ArraySize(values) >= 18 {
      this.combatIndicators = values[17] != 0;
    };
    if ArraySize(values) >= 17 {
      this.comboHits = Clamp(values[16], 2, 12);
    };
  }
}

@if(ModuleExists("ModSettingsModule") && ModuleExists("Codeware"))
@addMethod(PlayerPuppet)
public final func PCOMantisVRModSettings() -> array<Int32> {
  let service: ref<PCOMantisVRModSettings> = GameInstance.GetScriptableServiceContainer()
    .GetService(n"PCOMantisVRModSettings") as PCOMantisVRModSettings;
  let empty: array<Int32>;
  if !IsDefined(service) {
    return empty;
  };
  return service.Values();
}

@if(ModuleExists("ModSettingsModule") && ModuleExists("Codeware"))
@addMethod(PlayerPuppet)
public final func PCOMantisVRPushModSettings(values: array<Int32>) -> Void {
  let service: ref<PCOMantisVRModSettings> = GameInstance.GetScriptableServiceContainer()
    .GetService(n"PCOMantisVRModSettings") as PCOMantisVRModSettings;
  if IsDefined(service) {
    service.ApplyFromLua(values);
  };
}
