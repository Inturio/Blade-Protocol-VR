// Généré par tools/Build-MantisLocales.py depuis settings_ui.lua.
module BladeProtocol.Localization
@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
import Codeware.Localization.*

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Provider extends ModLocalizationProvider {
  public func GetFallback() -> CName { return n"en-us"; }
  public func GetPackage(language: CName) -> ref<ModLocalizationPackage> {
    switch language {
      case n"en-us": return new Textsenus();
      case n"fr-fr": return new Textsfrfr();
      case n"de-de": return new Textsdede();
      case n"es-es": return new Textseses();
      case n"it-it": return new Textsitit();
      case n"pt-br": return new Textsptbr();
      case n"pl-pl": return new Textsplpl();
      case n"ru-ru": return new Textsruru();
      case n"ua-ua": return new Textsuaua();
      case n"cz-cz": return new Textsczcz();
      case n"hu-hu": return new Textshuhu();
      case n"tr-tr": return new Textstrtr();
      case n"jp-jp": return new Textsjpjp();
      case n"kr-kr": return new Textskrkr();
      case n"zh-cn": return new Textszhcn();
      case n"zh-tw": return new Textszhtw();
      case n"th-th": return new Textsthth();
      case n"ar-ar": return new Textsarar();
      case n"es-mx": return new Textsesmx();
      default: return null;
    }
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsenus extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Blades");
    this.Text("BPVR-movement", "Movement");
    this.Text("BPVR-finishers", "Finishers");
    this.Text("BPVR-hud", "HUD");
    this.Text("BPVR-physx", "Blade collisions");
    this.Text("BPVR-physx-help", "Blades stop against objects and characters.");
    this.Text("BPVR-hybridEnabled", "Off-hand blade");
    this.Text("BPVR-hybridEnabled-help", "Use the free arm with another weapon equipped.");
    this.Text("BPVR-parryEnabled", "Physical parries");
    this.Text("BPVR-parryEnabled-help", "Block melee attacks with your blades.");
    this.Text("BPVR-bulletDeflect", "Bullet deflection");
    this.Text("BPVR-bulletDeflect-help", "Requires physical parries.");
    this.Text("BPVR-openSensitivity", "Opening sensitivity");
    this.Text("BPVR-openSensitivity-help", "Higher values require a smaller flick in any direction.");
    this.Text("BPVR-closeSensitivity", "Closing sensitivity");
    this.Text("BPVR-closeSensitivity-help", "Higher values require a smaller flick in any direction.");
    this.Text("BPVR-dynamicBlades", "Dynamic Mantis blades");
    this.Text("BPVR-dynamicBlades-help", "The blades follow arm and wrist movement. Turn off to keep them rigid.");
    this.Text("BPVR-bladeAmplitude", "Travel (%)");
    this.Text("BPVR-bladeAmplitude-help", "Adjust how far the blades pivot and slide.");
    this.Text("BPVR-bladeResponse", "Response (%)");
    this.Text("BPVR-bladeResponse-help", "Higher values make the blades follow gestures faster.");
    this.Text("BPVR-chargedLeap", "Ground dash");
    this.Text("BPVR-chargedLeap-help", "Aim at an enemy or dash 1.6 m straight ahead on clear ground. Press the trigger and thrust forward. With two blades out, use both triggers and both arms. Release to cancel.");
    this.Text("BPVR-climbSlideSpeed", "Wall slide speed");
    this.Text("BPVR-climbSlideSpeed-help", "55 means 5.5 m/s.");
    this.Text("BPVR-climbBackflip", "Wall backflip");
    this.Text("BPVR-climbBackflip-help", "Push off with both hands and release both grips. The view may rotate.");
    this.Text("BPVR-enabled", "Gesture finishers");
    this.Text("BPVR-enabled-help", "Release both grips and triggers. Thrust both arms forward together towards a weakened enemy.");
    this.Text("BPVR-comboHits", "Hits before finishing");
    this.Text("BPVR-comboHits-help", "Unlock the final gesture after this many hits.");
    this.Text("BPVR-comboSlow", "World speed (%)");
    this.Text("BPVR-comboSlow-help", "100 keeps normal speed during a combo.");
    this.Text("BPVR-resistance", "Piercing resistance");
    this.Text("BPVR-resistance-help", "Feel the blade enter and pull free during combos.");
    this.Text("BPVR-indicators", "Target markers");
    this.Text("BPVR-indicators-help", "Show the ring when a combo is available.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsfrfr extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Lames");
    this.Text("BPVR-movement", "Déplacements");
    this.Text("BPVR-finishers", "Coups de grâce");
    this.Text("BPVR-hud", "Affichage");
    this.Text("BPVR-physx", "Collisions des lames");
    this.Text("BPVR-physx-help", "Les lames butent contre le décor et les personnages.");
    this.Text("BPVR-hybridEnabled", "Lame du bras libre");
    this.Text("BPVR-hybridEnabled-help", "Permet de déployer une lame avec une autre arme en main.");
    this.Text("BPVR-parryEnabled", "Parades physiques");
    this.Text("BPVR-parryEnabled-help", "Bloquez les attaques de mêlée avec les lames.");
    this.Text("BPVR-bulletDeflect", "Renvoi de balles");
    this.Text("BPVR-bulletDeflect-help", "Nécessite les parades physiques.");
    this.Text("BPVR-openSensitivity", "Sensibilité à l’ouverture");
    this.Text("BPVR-openSensitivity-help", "Plus la valeur est élevée, plus un petit geste suffit, dans toutes les directions.");
    this.Text("BPVR-closeSensitivity", "Sensibilité à la fermeture");
    this.Text("BPVR-closeSensitivity-help", "Plus la valeur est élevée, plus un petit geste suffit, dans toutes les directions.");
    this.Text("BPVR-dynamicBlades", "Lames Mantis dynamiques");
    this.Text("BPVR-dynamicBlades-help", "Les lames suivent le bras et le poignet. Désactivez pour retrouver les lames fixes.");
    this.Text("BPVR-bladeAmplitude", "Amplitude (%)");
    this.Text("BPVR-bladeAmplitude-help", "Règle l’inclinaison et la course des lames.");
    this.Text("BPVR-bladeResponse", "Réactivité (%)");
    this.Text("BPVR-bladeResponse-help", "Plus la valeur est élevée, plus les lames suivent vite vos gestes.");
    this.Text("BPVR-chargedLeap", "Dash au sol");
    this.Text("BPVR-chargedLeap-help", "Visez un ennemi ou avancez de 1,60 m sur terrain dégagé. Pressez la gâchette et poussez le bras en avant. Avec deux lames sorties, utilisez les deux gâchettes et les deux bras. Relâchez pour annuler.");
    this.Text("BPVR-climbSlideSpeed", "Vitesse de glisse au mur");
    this.Text("BPVR-climbSlideSpeed-help", "55 correspond à 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Salto arrière");
    this.Text("BPVR-climbBackflip-help", "Poussez sur le mur et relâchez les deux grips. La vue peut basculer.");
    this.Text("BPVR-enabled", "Coups de grâce gestuels");
    this.Text("BPVR-enabled-help", "Relâchez les grips et les gâchettes. Projetez les deux bras ensemble vers une cible affaiblie.");
    this.Text("BPVR-comboHits", "Coups avant la fin");
    this.Text("BPVR-comboHits-help", "Débloque le geste final après ce nombre de coups.");
    this.Text("BPVR-comboSlow", "Vitesse du monde (%)");
    this.Text("BPVR-comboSlow-help", "À 100, le temps s’écoule normalement pendant le combo.");
    this.Text("BPVR-resistance", "Résistance au transpercement");
    this.Text("BPVR-resistance-help", "En combo, la lame résiste à l’entrée et au retrait.");
    this.Text("BPVR-indicators", "Repères de cible");
    this.Text("BPVR-indicators-help", "Affiche l’anneau quand un combo est possible.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsdede extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Klingen");
    this.Text("BPVR-movement", "Bewegung");
    this.Text("BPVR-finishers", "Finisher");
    this.Text("BPVR-hud", "Anzeige");
    this.Text("BPVR-physx", "Klingenkollisionen");
    this.Text("BPVR-physx-help", "Klingen stoßen an Objekte und Figuren.");
    this.Text("BPVR-hybridEnabled", "Klinge am freien Arm");
    this.Text("BPVR-hybridEnabled-help", "Eine Klinge mit einer anderen Waffe kombinieren.");
    this.Text("BPVR-parryEnabled", "Physische Paraden");
    this.Text("BPVR-parryEnabled-help", "Nahkampfangriffe mit den Klingen abwehren.");
    this.Text("BPVR-bulletDeflect", "Kugeln zurückwerfen");
    this.Text("BPVR-bulletDeflect-help", "Erfordert physische Paraden.");
    this.Text("BPVR-openSensitivity", "Empfindlichkeit beim Öffnen");
    this.Text("BPVR-openSensitivity-help", "Höhere Werte erfordern eine kleinere Bewegung in beliebiger Richtung.");
    this.Text("BPVR-closeSensitivity", "Empfindlichkeit beim Schließen");
    this.Text("BPVR-closeSensitivity-help", "Höhere Werte erfordern eine kleinere Bewegung in beliebiger Richtung.");
    this.Text("BPVR-dynamicBlades", "Dynamische Mantisklingen");
    this.Text("BPVR-dynamicBlades-help", "Die Klingen folgen Arm und Handgelenk. Ausschalten für starre Klingen.");
    this.Text("BPVR-bladeAmplitude", "Bewegungsumfang (%)");
    this.Text("BPVR-bladeAmplitude-help", "Bestimmt Neigung und Ausfahrweg der Klingen.");
    this.Text("BPVR-bladeResponse", "Reaktion (%)");
    this.Text("BPVR-bladeResponse-help", "Höhere Werte lassen die Klingen schneller reagieren.");
    this.Text("BPVR-chargedLeap", "Sprintstoß am Boden");
    this.Text("BPVR-chargedLeap-help", "Visiere einen Gegner an oder sprinte auf freier Strecke 1,6 m vorwärts. Drücke den Abzug und stoße den Arm vor. Bei zwei Klingen nutze beide Abzüge und beide Arme. Loslassen zum Abbrechen.");
    this.Text("BPVR-climbSlideSpeed", "Rutschtempo an Wänden");
    this.Text("BPVR-climbSlideSpeed-help", "55 entspricht 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Rückwärtssalto");
    this.Text("BPVR-climbBackflip-help", "Mit beiden Händen abstoßen und beide Griffe lösen. Die Sicht kann sich drehen.");
    this.Text("BPVR-enabled", "Gesten-Finisher");
    this.Text("BPVR-enabled-help", "Grifftasten und Abzüge loslassen. Beide Arme gleichzeitig auf einen geschwächten Gegner zustoßen.");
    this.Text("BPVR-comboHits", "Treffer bis zum Abschluss");
    this.Text("BPVR-comboHits-help", "Nach so vielen Treffern wird die letzte Geste verfügbar.");
    this.Text("BPVR-comboSlow", "Weltgeschwindigkeit (%)");
    this.Text("BPVR-comboSlow-help", "Bei 100 läuft die Zeit während der Kombo normal.");
    this.Text("BPVR-resistance", "Widerstand beim Durchstoßen");
    this.Text("BPVR-resistance-help", "Bei Kombos spürst du beim Eindringen und Herausziehen Widerstand.");
    this.Text("BPVR-indicators", "Zielmarkierungen");
    this.Text("BPVR-indicators-help", "Zeigt einen Ring an, wenn eine Kombo möglich ist.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textseses extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Cuchillas");
    this.Text("BPVR-movement", "Movimiento");
    this.Text("BPVR-finishers", "Remates");
    this.Text("BPVR-hud", "Interfaz");
    this.Text("BPVR-physx", "Colisiones de las cuchillas");
    this.Text("BPVR-physx-help", "Las cuchillas chocan con objetos y personajes.");
    this.Text("BPVR-hybridEnabled", "Cuchilla del brazo libre");
    this.Text("BPVR-hybridEnabled-help", "Usa una cuchilla al llevar otra arma.");
    this.Text("BPVR-parryEnabled", "Paradas físicas");
    this.Text("BPVR-parryEnabled-help", "Bloquea golpes cuerpo a cuerpo con las cuchillas.");
    this.Text("BPVR-bulletDeflect", "Desvío de balas");
    this.Text("BPVR-bulletDeflect-help", "Requiere paradas físicas.");
    this.Text("BPVR-openSensitivity", "Sensibilidad de apertura");
    this.Text("BPVR-openSensitivity-help", "Un valor alto permite un gesto más corto en cualquier dirección.");
    this.Text("BPVR-closeSensitivity", "Sensibilidad de cierre");
    this.Text("BPVR-closeSensitivity-help", "Un valor alto permite un gesto más corto en cualquier dirección.");
    this.Text("BPVR-dynamicBlades", "Cuchillas mantis dinámicas");
    this.Text("BPVR-dynamicBlades-help", "Las cuchillas siguen el brazo y la muñeca. Desactiva esta opción para dejarlas fijas.");
    this.Text("BPVR-bladeAmplitude", "Amplitud (%)");
    this.Text("BPVR-bladeAmplitude-help", "Ajusta la inclinación y el recorrido de las cuchillas.");
    this.Text("BPVR-bladeResponse", "Respuesta (%)");
    this.Text("BPVR-bladeResponse-help", "Con valores altos, las cuchillas reaccionan más rápido.");
    this.Text("BPVR-chargedLeap", "Impulso terrestre");
    this.Text("BPVR-chargedLeap-help", "Apunta a un enemigo o avanza 1,6 m en terreno despejado. Pulsa el gatillo y lanza el brazo hacia delante. Con dos hojas, usa ambos gatillos y brazos. Suelta para cancelar.");
    this.Text("BPVR-climbSlideSpeed", "Deslizamiento por paredes");
    this.Text("BPVR-climbSlideSpeed-help", "55 equivale a 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Voltereta hacia atrás");
    this.Text("BPVR-climbBackflip-help", "Impúlsate contra la pared y suelta ambos agarres. La vista puede girar.");
    this.Text("BPVR-enabled", "Remates con gestos");
    this.Text("BPVR-enabled-help", "Suelta los botones de agarre y los gatillos. Extiende ambos brazos a la vez hacia un enemigo debilitado.");
    this.Text("BPVR-comboHits", "Golpes antes del remate");
    this.Text("BPVR-comboHits-help", "Desbloquea el gesto final tras estos golpes.");
    this.Text("BPVR-comboSlow", "Velocidad del mundo (%)");
    this.Text("BPVR-comboSlow-help", "Con 100 el tiempo transcurre normalmente durante el combo.");
    this.Text("BPVR-resistance", "Resistencia al atravesar");
    this.Text("BPVR-resistance-help", "Siente resistencia al clavar y retirar la hoja durante los combos.");
    this.Text("BPVR-indicators", "Indicadores de objetivo");
    this.Text("BPVR-indicators-help", "Muestra el anillo cuando hay un combo disponible.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsitit extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Lame");
    this.Text("BPVR-movement", "Movimento");
    this.Text("BPVR-finishers", "Mosse finali");
    this.Text("BPVR-hud", "Interfaccia");
    this.Text("BPVR-physx", "Collisioni delle lame");
    this.Text("BPVR-physx-help", "Le lame si fermano contro oggetti e personaggi.");
    this.Text("BPVR-hybridEnabled", "Lama sul braccio libero");
    this.Text("BPVR-hybridEnabled-help", "Usa una lama mentre impugni un’altra arma.");
    this.Text("BPVR-parryEnabled", "Parate fisiche");
    this.Text("BPVR-parryEnabled-help", "Blocca i colpi in mischia con le lame.");
    this.Text("BPVR-bulletDeflect", "Deviazione proiettili");
    this.Text("BPVR-bulletDeflect-help", "Richiede le parate fisiche.");
    this.Text("BPVR-openSensitivity", "Sensibilità di apertura");
    this.Text("BPVR-openSensitivity-help", "Un valore alto richiede un gesto più breve in qualsiasi direzione.");
    this.Text("BPVR-closeSensitivity", "Sensibilità di chiusura");
    this.Text("BPVR-closeSensitivity-help", "Un valore alto richiede un gesto più breve in qualsiasi direzione.");
    this.Text("BPVR-dynamicBlades", "Lame da mantide dinamiche");
    this.Text("BPVR-dynamicBlades-help", "Le lame seguono il braccio e il polso. Disattiva per tenerle fisse.");
    this.Text("BPVR-bladeAmplitude", "Ampiezza (%)");
    this.Text("BPVR-bladeAmplitude-help", "Regola inclinazione e corsa delle lame.");
    this.Text("BPVR-bladeResponse", "Reattività (%)");
    this.Text("BPVR-bladeResponse-help", "Aumenta il valore per una risposta più rapida.");
    this.Text("BPVR-chargedLeap", "Scatto a terra");
    this.Text("BPVR-chargedLeap-help", "Mira a un nemico o scatta in avanti di 1,6 m su terreno libero. Premi il grilletto e spingi il braccio in avanti. Con due lame usa entrambi i grilletti e le braccia. Rilascia per annullare.");
    this.Text("BPVR-climbSlideSpeed", "Scivolata sul muro");
    this.Text("BPVR-climbSlideSpeed-help", "55 equivale a 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Salto mortale all’indietro");
    this.Text("BPVR-climbBackflip-help", "Spingi contro il muro e rilascia entrambe le prese. La visuale può ruotare.");
    this.Text("BPVR-enabled", "Mosse finali con gesti");
    this.Text("BPVR-enabled-help", "Rilascia i pulsanti di presa e i grilletti. Spingi insieme le braccia verso un nemico indebolito.");
    this.Text("BPVR-comboHits", "Colpi prima della fine");
    this.Text("BPVR-comboHits-help", "Sblocca il gesto finale dopo questo numero di colpi.");
    this.Text("BPVR-comboSlow", "Velocità del mondo (%)");
    this.Text("BPVR-comboSlow-help", "A 100 il tempo scorre normalmente durante la combo.");
    this.Text("BPVR-resistance", "Resistenza alla penetrazione");
    this.Text("BPVR-resistance-help", "Durante le combo senti resistenza quando affondi ed estrai la lama.");
    this.Text("BPVR-indicators", "Indicatori del bersaglio");
    this.Text("BPVR-indicators-help", "Mostra l’anello quando è possibile eseguire una combo.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsptbr extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Lâminas");
    this.Text("BPVR-movement", "Movimento");
    this.Text("BPVR-finishers", "Finalizações");
    this.Text("BPVR-hud", "Interface");
    this.Text("BPVR-physx", "Colisões das lâminas");
    this.Text("BPVR-physx-help", "As lâminas param ao tocar objetos e personagens.");
    this.Text("BPVR-hybridEnabled", "Lâmina no braço livre");
    this.Text("BPVR-hybridEnabled-help", "Use uma lâmina com outra arma equipada.");
    this.Text("BPVR-parryEnabled", "Defesa física");
    this.Text("BPVR-parryEnabled-help", "Bloqueie golpes corpo a corpo com as lâminas.");
    this.Text("BPVR-bulletDeflect", "Desvio de balas");
    this.Text("BPVR-bulletDeflect-help", "Requer defesa física.");
    this.Text("BPVR-openSensitivity", "Sensibilidade de abertura");
    this.Text("BPVR-openSensitivity-help", "Valores maiores exigem um gesto menor em qualquer direção.");
    this.Text("BPVR-closeSensitivity", "Sensibilidade de fechamento");
    this.Text("BPVR-closeSensitivity-help", "Valores maiores exigem um gesto menor em qualquer direção.");
    this.Text("BPVR-dynamicBlades", "Lâminas louva-a-deus dinâmicas");
    this.Text("BPVR-dynamicBlades-help", "As lâminas acompanham o braço e o pulso. Desative para mantê-las fixas.");
    this.Text("BPVR-bladeAmplitude", "Amplitude (%)");
    this.Text("BPVR-bladeAmplitude-help", "Ajusta a inclinação e o curso das lâminas.");
    this.Text("BPVR-bladeResponse", "Resposta (%)");
    this.Text("BPVR-bladeResponse-help", "Valores maiores fazem as lâminas reagirem mais rápido.");
    this.Text("BPVR-chargedLeap", "Arrancada no chão");
    this.Text("BPVR-chargedLeap-help", "Mire em um inimigo ou avance 1,6 m em terreno livre. Aperte o gatilho e mova o braço para a frente. Com duas lâminas, use os dois gatilhos e os dois braços. Solte para cancelar.");
    this.Text("BPVR-climbSlideSpeed", "Deslize na parede");
    this.Text("BPVR-climbSlideSpeed-help", "55 equivale a 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Salto mortal para trás");
    this.Text("BPVR-climbBackflip-help", "Empurre a parede e solte os dois botões de segurar. A visão pode girar.");
    this.Text("BPVR-enabled", "Finalizações por gestos");
    this.Text("BPVR-enabled-help", "Solte os botões de empunhadura e os gatilhos. Estenda os dois braços ao mesmo tempo na direção de um inimigo enfraquecido.");
    this.Text("BPVR-comboHits", "Golpes antes da finalização");
    this.Text("BPVR-comboHits-help", "Libera o gesto final após esta quantidade de golpes.");
    this.Text("BPVR-comboSlow", "Velocidade do mundo (%)");
    this.Text("BPVR-comboSlow-help", "Com 100, o tempo passa normalmente no combo.");
    this.Text("BPVR-resistance", "Resistência ao perfurar");
    this.Text("BPVR-resistance-help", "Sinta resistência ao cravar e retirar a lâmina nos combos.");
    this.Text("BPVR-indicators", "Indicadores de alvo");
    this.Text("BPVR-indicators-help", "Mostra o anel quando um combo está disponível.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsplpl extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Ostrza");
    this.Text("BPVR-movement", "Ruch");
    this.Text("BPVR-finishers", "Ciosy kończące");
    this.Text("BPVR-hud", "Interfejs");
    this.Text("BPVR-physx", "Kolizje ostrzy");
    this.Text("BPVR-physx-help", "Ostrza zatrzymują się na obiektach i postaciach.");
    this.Text("BPVR-hybridEnabled", "Ostrze wolnej ręki");
    this.Text("BPVR-hybridEnabled-help", "Używaj ostrza razem z inną bronią.");
    this.Text("BPVR-parryEnabled", "Parowanie ruchami");
    this.Text("BPVR-parryEnabled-help", "Blokuj ciosy wręcz ostrzami.");
    this.Text("BPVR-bulletDeflect", "Odbijanie pocisków");
    this.Text("BPVR-bulletDeflect-help", "Wymaga parowania ruchami.");
    this.Text("BPVR-openSensitivity", "Czułość wysuwania");
    this.Text("BPVR-openSensitivity-help", "Wyższa wartość pozwala na krótszy ruch w dowolnym kierunku.");
    this.Text("BPVR-closeSensitivity", "Czułość chowania");
    this.Text("BPVR-closeSensitivity-help", "Wyższa wartość pozwala na krótszy ruch w dowolnym kierunku.");
    this.Text("BPVR-dynamicBlades", "Dynamiczne ostrza modliszki");
    this.Text("BPVR-dynamicBlades-help", "Ostrza reagują na ruch ręki i nadgarstka. Wyłącz, aby je usztywnić.");
    this.Text("BPVR-bladeAmplitude", "Zakres ruchu (%)");
    this.Text("BPVR-bladeAmplitude-help", "Określa nachylenie i wysunięcie ostrzy.");
    this.Text("BPVR-bladeResponse", "Szybkość reakcji (%)");
    this.Text("BPVR-bladeResponse-help", "Wyższa wartość przyspiesza reakcję ostrzy.");
    this.Text("BPVR-chargedLeap", "Zryw na ziemi");
    this.Text("BPVR-chargedLeap-help", "Wyceluj we wroga lub rusz o 1,6 m do przodu na wolnej przestrzeni. Naciśnij spust i pchnij rękę do przodu. Przy dwóch ostrzach użyj obu spustów i obu rąk. Puść, aby anulować.");
    this.Text("BPVR-climbSlideSpeed", "Prędkość zjazdu po ścianie");
    this.Text("BPVR-climbSlideSpeed-help", "55 oznacza 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Salto w tył");
    this.Text("BPVR-climbBackflip-help", "Odepchnij się od ściany i puść oba chwyty. Widok może się obrócić.");
    this.Text("BPVR-enabled", "Gesty kończące");
    this.Text("BPVR-enabled-help", "Zwolnij przyciski chwytu i spusty. Wyciągnij obie ręce jednocześnie w stronę osłabionego wroga.");
    this.Text("BPVR-comboHits", "Liczba trafień");
    this.Text("BPVR-comboHits-help", "Po tylu trafieniach odblokujesz ostatni gest.");
    this.Text("BPVR-comboSlow", "Prędkość świata (%)");
    this.Text("BPVR-comboSlow-help", "Przy 100 czas w trakcie kombinacji płynie normalnie.");
    this.Text("BPVR-resistance", "Opór przy przebijaniu");
    this.Text("BPVR-resistance-help", "Podczas kombinacji poczujesz opór przy wbijaniu i wyciąganiu ostrza.");
    this.Text("BPVR-indicators", "Wskaźniki celu");
    this.Text("BPVR-indicators-help", "Pokazuje pierścień, gdy można wykonać kombinację.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsruru extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Клинки");
    this.Text("BPVR-movement", "Движение");
    this.Text("BPVR-finishers", "Добивания");
    this.Text("BPVR-hud", "Интерфейс");
    this.Text("BPVR-physx", "Столкновения клинков");
    this.Text("BPVR-physx-help", "Клинки упираются в объекты и персонажей.");
    this.Text("BPVR-hybridEnabled", "Клинок свободной руки");
    this.Text("BPVR-hybridEnabled-help", "Позволяет использовать клинок вместе с другим оружием.");
    this.Text("BPVR-parryEnabled", "Парирование движением");
    this.Text("BPVR-parryEnabled-help", "Блокируйте удары в ближнем бою клинками.");
    this.Text("BPVR-bulletDeflect", "Отражение пуль");
    this.Text("BPVR-bulletDeflect-help", "Требуется парирование движением.");
    this.Text("BPVR-openSensitivity", "Чувствительность выдвижения");
    this.Text("BPVR-openSensitivity-help", "Чем выше значение, тем короче жест в любом направлении.");
    this.Text("BPVR-closeSensitivity", "Чувствительность втягивания");
    this.Text("BPVR-closeSensitivity-help", "Чем выше значение, тем короче жест в любом направлении.");
    this.Text("BPVR-dynamicBlades", "Подвижные клинки богомола");
    this.Text("BPVR-dynamicBlades-help", "Клинки следуют за движениями руки и запястья. Отключите, чтобы зафиксировать их.");
    this.Text("BPVR-bladeAmplitude", "Амплитуда (%)");
    this.Text("BPVR-bladeAmplitude-help", "Угол наклона и ход клинков.");
    this.Text("BPVR-bladeResponse", "Скорость отклика (%)");
    this.Text("BPVR-bladeResponse-help", "Чем выше значение, тем быстрее реагируют клинки.");
    this.Text("BPVR-chargedLeap", "Рывок на земле");
    this.Text("BPVR-chargedLeap-help", "Цельтесь во врага или сделайте рывок на 1,6 м вперёд по свободному пути. Нажмите курок и резко вытяните руку вперёд. С двумя клинками используйте оба курка и обе руки. Отпустите для отмены.");
    this.Text("BPVR-climbSlideSpeed", "Скольжение по стене");
    this.Text("BPVR-climbSlideSpeed-help", "55 соответствует 5,5 м/с.");
    this.Text("BPVR-climbBackflip", "Сальто назад");
    this.Text("BPVR-climbBackflip-help", "Оттолкнитесь от стены и отпустите оба захвата. Камера может вращаться.");
    this.Text("BPVR-enabled", "Добивания жестами");
    this.Text("BPVR-enabled-help", "Отпустите кнопки хвата и курки. Одновременно вытяните обе руки в сторону ослабленного врага.");
    this.Text("BPVR-comboHits", "Удары до добивания");
    this.Text("BPVR-comboHits-help", "После стольких ударов откроется последний жест.");
    this.Text("BPVR-comboSlow", "Скорость мира (%)");
    this.Text("BPVR-comboSlow-help", "При 100 время во время серии идёт как обычно.");
    this.Text("BPVR-resistance", "Сопротивление при ударе");
    this.Text("BPVR-resistance-help", "Во время комбо чувствуется сопротивление при вонзании и извлечении клинка.");
    this.Text("BPVR-indicators", "Метки цели");
    this.Text("BPVR-indicators-help", "Показывает кольцо, когда доступна серия ударов.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsuaua extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Клинки");
    this.Text("BPVR-movement", "Рух");
    this.Text("BPVR-finishers", "Добивання");
    this.Text("BPVR-hud", "Інтерфейс");
    this.Text("BPVR-physx", "Зіткнення клинків");
    this.Text("BPVR-physx-help", "Клинки впираються в об’єкти та персонажів.");
    this.Text("BPVR-hybridEnabled", "Клинок вільної руки");
    this.Text("BPVR-hybridEnabled-help", "Використовуйте клинок разом з іншою зброєю.");
    this.Text("BPVR-parryEnabled", "Парирування рухом");
    this.Text("BPVR-parryEnabled-help", "Блокуйте удари в ближньому бою клинками.");
    this.Text("BPVR-bulletDeflect", "Відбиття куль");
    this.Text("BPVR-bulletDeflect-help", "Потребує парирування рухом.");
    this.Text("BPVR-openSensitivity", "Чутливість висування");
    this.Text("BPVR-openSensitivity-help", "Що вище значення, то коротший рух у будь-якому напрямку.");
    this.Text("BPVR-closeSensitivity", "Чутливість втягування");
    this.Text("BPVR-closeSensitivity-help", "Що вище значення, то коротший рух у будь-якому напрямку.");
    this.Text("BPVR-dynamicBlades", "Рухомі клинки богомола");
    this.Text("BPVR-dynamicBlades-help", "Клинки повторюють рухи руки й зап’ястка. Вимкніть, щоб зафіксувати їх.");
    this.Text("BPVR-bladeAmplitude", "Амплітуда (%)");
    this.Text("BPVR-bladeAmplitude-help", "Регулює нахил і хід клинків.");
    this.Text("BPVR-bladeResponse", "Швидкість реакції (%)");
    this.Text("BPVR-bladeResponse-help", "Що вище значення, то швидше реагують клинки.");
    this.Text("BPVR-chargedLeap", "Ривок на землі");
    this.Text("BPVR-chargedLeap-help", "Цільтеся у ворога або зробіть ривок на 1,6 м уперед, якщо шлях вільний. Натисніть гачок і різко витягніть руку вперед. З двома лезами використовуйте обидва гачки й обидві руки. Відпустіть для скасування.");
    this.Text("BPVR-climbSlideSpeed", "Ковзання по стіні");
    this.Text("BPVR-climbSlideSpeed-help", "55 відповідає 5,5 м/с.");
    this.Text("BPVR-climbBackflip", "Сальто назад");
    this.Text("BPVR-climbBackflip-help", "Відштовхніться від стіни й відпустіть обидва захвати. Камера може обертатися.");
    this.Text("BPVR-enabled", "Добивання жестами");
    this.Text("BPVR-enabled-help", "Відпустіть кнопки хвату та гачки. Одночасно простягніть обидві руки до ослабленого ворога.");
    this.Text("BPVR-comboHits", "Удари до добивання");
    this.Text("BPVR-comboHits-help", "Після стількох ударів відкриється останній жест.");
    this.Text("BPVR-comboSlow", "Швидкість світу (%)");
    this.Text("BPVR-comboSlow-help", "За 100 час під час серії плине як зазвичай.");
    this.Text("BPVR-resistance", "Опір під час проколювання");
    this.Text("BPVR-resistance-help", "Під час комбо відчувається опір під час встромляння й витягання леза.");
    this.Text("BPVR-indicators", "Позначки цілі");
    this.Text("BPVR-indicators-help", "Показує кільце, коли можна виконати серію ударів.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsczcz extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Čepele");
    this.Text("BPVR-movement", "Pohyb");
    this.Text("BPVR-finishers", "Dorážení");
    this.Text("BPVR-hud", "Rozhraní");
    this.Text("BPVR-physx", "Kolize čepelí");
    this.Text("BPVR-physx-help", "Čepele se zastaví o předměty a postavy.");
    this.Text("BPVR-hybridEnabled", "Čepel na volné ruce");
    this.Text("BPVR-hybridEnabled-help", "Použij čepel společně s jinou zbraní.");
    this.Text("BPVR-parryEnabled", "Fyzické krytí");
    this.Text("BPVR-parryEnabled-help", "Kryj útoky zblízka čepelemi.");
    this.Text("BPVR-bulletDeflect", "Odrážení střel");
    this.Text("BPVR-bulletDeflect-help", "Vyžaduje fyzické krytí.");
    this.Text("BPVR-openSensitivity", "Citlivost vysunutí");
    this.Text("BPVR-openSensitivity-help", "Vyšší hodnota vyžaduje kratší pohyb v libovolném směru.");
    this.Text("BPVR-closeSensitivity", "Citlivost zasunutí");
    this.Text("BPVR-closeSensitivity-help", "Vyšší hodnota vyžaduje kratší pohyb v libovolném směru.");
    this.Text("BPVR-dynamicBlades", "Pohyblivé čepele kudlanky");
    this.Text("BPVR-dynamicBlades-help", "Čepele sledují pohyb paže a zápěstí. Vypnutím je zafixujete.");
    this.Text("BPVR-bladeAmplitude", "Rozsah pohybu (%)");
    this.Text("BPVR-bladeAmplitude-help", "Určuje náklon a vysunutí čepelí.");
    this.Text("BPVR-bladeResponse", "Rychlost reakce (%)");
    this.Text("BPVR-bladeResponse-help", "Vyšší hodnota zrychlí reakci čepelí.");
    this.Text("BPVR-chargedLeap", "Výpad na zemi");
    this.Text("BPVR-chargedLeap-help", "Zamiř na nepřítele nebo vyraz o 1,6 m vpřed, pokud je cesta volná. Stiskni spoušť a prudce vysuň ruku vpřed. Se dvěma čepelemi použij obě spouště i obě ruce. Uvolněním akci zrušíš.");
    this.Text("BPVR-climbSlideSpeed", "Rychlost skluzu po zdi");
    this.Text("BPVR-climbSlideSpeed-help", "55 znamená 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Salto vzad");
    this.Text("BPVR-climbBackflip-help", "Odraz se od zdi a uvolni oba úchopy. Pohled se může otočit.");
    this.Text("BPVR-enabled", "Dorážení gesty");
    this.Text("BPVR-enabled-help", "Pusť tlačítka úchopu i spouště. Vysuň obě ruce současně k oslabenému protivníkovi.");
    this.Text("BPVR-comboHits", "Údery před doražením");
    this.Text("BPVR-comboHits-help", "Po tomto počtu úderů se odemkne poslední gesto.");
    this.Text("BPVR-comboSlow", "Rychlost světa (%)");
    this.Text("BPVR-comboSlow-help", "Při 100 běží čas během komba normálně.");
    this.Text("BPVR-resistance", "Odpor při probodnutí");
    this.Text("BPVR-resistance-help", "Během komba ucítíš odpor při zabodnutí a vytažení čepele.");
    this.Text("BPVR-indicators", "Značky cíle");
    this.Text("BPVR-indicators-help", "Zobrazí kruh, když je možné provést kombo.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textshuhu extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Pengék");
    this.Text("BPVR-movement", "Mozgás");
    this.Text("BPVR-finishers", "Kivégzések");
    this.Text("BPVR-hud", "Kijelző");
    this.Text("BPVR-physx", "Pengeütközés");
    this.Text("BPVR-physx-help", "A pengék megakadnak a tárgyakban és a szereplőkben.");
    this.Text("BPVR-hybridEnabled", "Penge a szabad karon");
    this.Text("BPVR-hybridEnabled-help", "Másik fegyver mellett is használhatsz pengét.");
    this.Text("BPVR-parryEnabled", "Fizikai hárítás");
    this.Text("BPVR-parryEnabled-help", "Védd ki a közelharci támadásokat a pengékkel.");
    this.Text("BPVR-bulletDeflect", "Lövedékek visszaverése");
    this.Text("BPVR-bulletDeflect-help", "Fizikai hárítás szükséges.");
    this.Text("BPVR-openSensitivity", "Nyitási érzékenység");
    this.Text("BPVR-openSensitivity-help", "Nagyobb értéknél kisebb mozdulat is elég bármely irányba.");
    this.Text("BPVR-closeSensitivity", "Zárási érzékenység");
    this.Text("BPVR-closeSensitivity-help", "Nagyobb értéknél kisebb mozdulat is elég bármely irányba.");
    this.Text("BPVR-dynamicBlades", "Mozgó sáskapengék");
    this.Text("BPVR-dynamicBlades-help", "A pengék követik a kar és a csukló mozgását. Kikapcsolva rögzítve maradnak.");
    this.Text("BPVR-bladeAmplitude", "Mozgástartomány (%)");
    this.Text("BPVR-bladeAmplitude-help", "A pengék dőlését és kinyúlását szabályozza.");
    this.Text("BPVR-bladeResponse", "Reakciósebesség (%)");
    this.Text("BPVR-bladeResponse-help", "Magasabb értéknél a pengék gyorsabban reagálnak.");
    this.Text("BPVR-chargedLeap", "Kitörés a földön");
    this.Text("BPVR-chargedLeap-help", "Célozz egy ellenfélre, vagy ha szabad az út, törj előre 1,6 métert. Húzd meg a ravaszt, és lendítsd előre a karod. Két pengével használd mindkét ravaszt és mindkét karod. Az elengedés megszakítja a mozdulatot.");
    this.Text("BPVR-climbSlideSpeed", "Csúszás a falon");
    this.Text("BPVR-climbSlideSpeed-help", "55 értéke 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Hátraszaltó");
    this.Text("BPVR-climbBackflip-help", "Lökd el magad a faltól és engedd el mindkét markolatgombot. A nézet elfordulhat.");
    this.Text("BPVR-enabled", "Kivégzés mozdulattal");
    this.Text("BPVR-enabled-help", "Engedd el a markolatgombokat és a ravaszokat. Lökd előre egyszerre mindkét karod a legyengült ellenfél felé.");
    this.Text("BPVR-comboHits", "Ütések a kivégzés előtt");
    this.Text("BPVR-comboHits-help", "Ennyi ütés után válik elérhetővé a zárómozdulat.");
    this.Text("BPVR-comboSlow", "Világ sebessége (%)");
    this.Text("BPVR-comboSlow-help", "100 esetén az idő normálisan telik a kombó alatt.");
    this.Text("BPVR-resistance", "Ellenállás szúráskor");
    this.Text("BPVR-resistance-help", "Kombók során érezheted a penge ellenállását szúráskor és kihúzáskor.");
    this.Text("BPVR-indicators", "Céljelzések");
    this.Text("BPVR-indicators-help", "Gyűrű jelzi, ha kombó indítható.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textstrtr extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Bıçaklar");
    this.Text("BPVR-movement", "Hareket");
    this.Text("BPVR-finishers", "Bitirici hamleler");
    this.Text("BPVR-hud", "Arayüz");
    this.Text("BPVR-physx", "Bıçak çarpışmaları");
    this.Text("BPVR-physx-help", "Bıçaklar nesnelere ve karakterlere çarpınca durur.");
    this.Text("BPVR-hybridEnabled", "Boştaki kolun bıçağı");
    this.Text("BPVR-hybridEnabled-help", "Başka bir silah kuşanırken bıçak kullan.");
    this.Text("BPVR-parryEnabled", "Fiziksel savuşturma");
    this.Text("BPVR-parryEnabled-help", "Yakın dövüş saldırılarını bıçaklarla engelle.");
    this.Text("BPVR-bulletDeflect", "Mermi sektirme");
    this.Text("BPVR-bulletDeflect-help", "Fiziksel savuşturma gerektirir.");
    this.Text("BPVR-openSensitivity", "Açılma hassasiyeti");
    this.Text("BPVR-openSensitivity-help", "Değer arttıkça herhangi bir yönde daha küçük bir hareket yeterlidir.");
    this.Text("BPVR-closeSensitivity", "Kapanma hassasiyeti");
    this.Text("BPVR-closeSensitivity-help", "Değer arttıkça herhangi bir yönde daha küçük bir hareket yeterlidir.");
    this.Text("BPVR-dynamicBlades", "Dinamik Mantis bıçakları");
    this.Text("BPVR-dynamicBlades-help", "Bıçaklar kol ve bileği takip eder. Sabitlemek için kapat.");
    this.Text("BPVR-bladeAmplitude", "Hareket aralığı (%)");
    this.Text("BPVR-bladeAmplitude-help", "Bıçakların eğimini ve uzama mesafesini ayarlar.");
    this.Text("BPVR-bladeResponse", "Tepki hızı (%)");
    this.Text("BPVR-bladeResponse-help", "Yüksek değerlerde bıçaklar daha hızlı tepki verir.");
    this.Text("BPVR-chargedLeap", "Yerde atılma");
    this.Text("BPVR-chargedLeap-help", "Bir düşmana nişan al veya yol açıksa 1,6 m ileri atıl. Tetiğe bas ve kolunu ileri it. İki bıçak açıkken iki tetiği ve iki kolunu kullan. İptal etmek için bırak.");
    this.Text("BPVR-climbSlideSpeed", "Duvardan kayma hızı");
    this.Text("BPVR-climbSlideSpeed-help", "55 değeri 5,5 m/sn demektir.");
    this.Text("BPVR-climbBackflip", "Geri takla");
    this.Text("BPVR-climbBackflip-help", "Duvardan güç alıp iki kavrama tuşunu bırak. Görüş dönebilir.");
    this.Text("BPVR-enabled", "Hareketle bitirme");
    this.Text("BPVR-enabled-help", "Kavrama tuşlarını ve tetikleri bırak. İki kolunu aynı anda zayıf düşen düşmana doğru uzat.");
    this.Text("BPVR-comboHits", "Bitiriş öncesi vuruşlar");
    this.Text("BPVR-comboHits-help", "Bu kadar vuruştan sonra son hareket açılır.");
    this.Text("BPVR-comboSlow", "Dünya hızı (%)");
    this.Text("BPVR-comboSlow-help", "100 değerinde kombo sırasında zaman normal akar.");
    this.Text("BPVR-resistance", "Saplama direnci");
    this.Text("BPVR-resistance-help", "Kombolarda bıçağı saplarken ve çekerken direnç hissedersin.");
    this.Text("BPVR-indicators", "Hedef işaretleri");
    this.Text("BPVR-indicators-help", "Kombo yapılabildiğinde halkayı gösterir.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsjpjp extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "ブレード");
    this.Text("BPVR-movement", "移動");
    this.Text("BPVR-finishers", "フィニッシャー");
    this.Text("BPVR-hud", "表示");
    this.Text("BPVR-physx", "ブレードの衝突");
    this.Text("BPVR-physx-help", "物やキャラクターに触れるとブレードが止まります。");
    this.Text("BPVR-hybridEnabled", "空いた腕のブレード");
    this.Text("BPVR-hybridEnabled-help", "別の武器を装備中に片腕のブレードを使えます。");
    this.Text("BPVR-parryEnabled", "動作でガード");
    this.Text("BPVR-parryEnabled-help", "ブレードで近接攻撃を防ぎます。");
    this.Text("BPVR-bulletDeflect", "弾丸の跳ね返し");
    this.Text("BPVR-bulletDeflect-help", "動作でガードを有効にする必要があります。");
    this.Text("BPVR-openSensitivity", "展開の感度");
    this.Text("BPVR-openSensitivity-help", "数値が高いほど、どの方向でも小さな動きで反応します。");
    this.Text("BPVR-closeSensitivity", "収納の感度");
    this.Text("BPVR-closeSensitivity-help", "数値が高いほど、どの方向でも小さな動きで反応します。");
    this.Text("BPVR-dynamicBlades", "可動式マンティスブレード");
    this.Text("BPVR-dynamicBlades-help", "腕と手首の動きに合わせて刃が動く。オフにすると固定される。");
    this.Text("BPVR-bladeAmplitude", "可動範囲（%）");
    this.Text("BPVR-bladeAmplitude-help", "刃の傾きと伸縮幅を調整する。");
    this.Text("BPVR-bladeResponse", "反応速度（%）");
    this.Text("BPVR-bladeResponse-help", "値が高いほど腕の動きに素早く反応する。");
    this.Text("BPVR-chargedLeap", "地上ダッシュ");
    this.Text("BPVR-chargedLeap-help", "敵を狙うか、障害物のない地面で前方に1.6mダッシュ。トリガーを引いたまま腕を前に突き出す。両方のブレードを出している時は両トリガーと両腕を使う。離すとキャンセル。");
    this.Text("BPVR-climbSlideSpeed", "壁を滑る速度");
    this.Text("BPVR-climbSlideSpeed-help", "55で秒速5.5メートルになります。");
    this.Text("BPVR-climbBackflip", "後方宙返り");
    this.Text("BPVR-climbBackflip-help", "壁を押して両方のグリップを離します。視点が回転する場合があります。");
    this.Text("BPVR-enabled", "動作でフィニッシャー");
    this.Text("BPVR-enabled-help", "グリップボタンとトリガーを離し、弱った敵に向けて両腕を同時に突き出します。");
    this.Text("BPVR-comboHits", "必要なヒット数");
    this.Text("BPVR-comboHits-help", "指定した回数に達すると最後の動作が使えます。");
    this.Text("BPVR-comboSlow", "時間の速度 (%)");
    this.Text("BPVR-comboSlow-help", "100でコンボ中も通常の速度になります。");
    this.Text("BPVR-resistance", "刺突時の抵抗");
    this.Text("BPVR-resistance-help", "コンボ中に刃を突き刺す時と引き抜く時に抵抗を感じる。");
    this.Text("BPVR-indicators", "ターゲットマーカー");
    this.Text("BPVR-indicators-help", "コンボが可能なときにリングを表示します。");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textskrkr extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "블레이드");
    this.Text("BPVR-movement", "이동");
    this.Text("BPVR-finishers", "마무리 공격");
    this.Text("BPVR-hud", "화면 표시");
    this.Text("BPVR-physx", "블레이드 충돌");
    this.Text("BPVR-physx-help", "물체나 캐릭터에 닿으면 블레이드가 멈춥니다.");
    this.Text("BPVR-hybridEnabled", "빈손 블레이드");
    this.Text("BPVR-hybridEnabled-help", "다른 무기를 든 상태로 반대쪽 블레이드를 사용합니다.");
    this.Text("BPVR-parryEnabled", "동작으로 방어");
    this.Text("BPVR-parryEnabled-help", "블레이드로 근접 공격을 막습니다.");
    this.Text("BPVR-bulletDeflect", "총알 튕기기");
    this.Text("BPVR-bulletDeflect-help", "동작으로 방어를 켜야 합니다.");
    this.Text("BPVR-openSensitivity", "전개 감도");
    this.Text("BPVR-openSensitivity-help", "값이 높을수록 어느 방향이든 작은 동작으로 작동합니다.");
    this.Text("BPVR-closeSensitivity", "수납 감도");
    this.Text("BPVR-closeSensitivity-help", "값이 높을수록 어느 방향이든 작은 동작으로 작동합니다.");
    this.Text("BPVR-dynamicBlades", "맨티스 블레이드 연동");
    this.Text("BPVR-dynamicBlades-help", "팔과 손목의 움직임을 따라갑니다. 끄면 칼날이 고정됩니다.");
    this.Text("BPVR-bladeAmplitude", "동작 범위 (%)");
    this.Text("BPVR-bladeAmplitude-help", "칼날의 기울기와 이동 거리를 조절합니다.");
    this.Text("BPVR-bladeResponse", "반응 속도 (%)");
    this.Text("BPVR-bladeResponse-help", "값이 높을수록 동작에 빠르게 반응합니다.");
    this.Text("BPVR-chargedLeap", "지상 돌진");
    this.Text("BPVR-chargedLeap-help", "적을 조준하거나 앞이 비어 있으면 1.6m 앞으로 돌진하세요. 트리거를 누르고 팔을 앞으로 내미세요. 양쪽 칼날을 펼쳤다면 양쪽 트리거와 두 팔을 모두 사용하세요. 놓으면 취소됩니다.");
    this.Text("BPVR-climbSlideSpeed", "벽 미끄러지기 속도");
    this.Text("BPVR-climbSlideSpeed-help", "55는 초당 5.5m입니다.");
    this.Text("BPVR-climbBackflip", "뒤로 공중제비");
    this.Text("BPVR-climbBackflip-help", "벽을 밀고 양쪽 그립을 놓으세요. 시야가 회전할 수 있습니다.");
    this.Text("BPVR-enabled", "동작으로 마무리");
    this.Text("BPVR-enabled-help", "그립 버튼과 트리거를 놓고 약해진 적을 향해 두 팔을 동시에 뻗으세요.");
    this.Text("BPVR-comboHits", "마무리에 필요한 타격 수");
    this.Text("BPVR-comboHits-help", "이 횟수만큼 맞히면 마지막 동작을 쓸 수 있습니다.");
    this.Text("BPVR-comboSlow", "시간 속도 (%)");
    this.Text("BPVR-comboSlow-help", "100이면 콤보 중에도 시간이 정상 속도로 흐릅니다.");
    this.Text("BPVR-resistance", "관통 저항");
    this.Text("BPVR-resistance-help", "콤보 중 칼날을 찌르고 뺄 때 저항이 느껴집니다.");
    this.Text("BPVR-indicators", "표적 표시");
    this.Text("BPVR-indicators-help", "콤보가 가능할 때 고리를 표시합니다.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textszhcn extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "刀刃");
    this.Text("BPVR-movement", "移动");
    this.Text("BPVR-finishers", "终结技");
    this.Text("BPVR-hud", "界面");
    this.Text("BPVR-physx", "刀刃碰撞");
    this.Text("BPVR-physx-help", "刀刃接触物体或角色时会停下。");
    this.Text("BPVR-hybridEnabled", "副手刀刃");
    this.Text("BPVR-hybridEnabled-help", "手持其他武器时可使用另一只手臂的刀刃。");
    this.Text("BPVR-parryEnabled", "动作格挡");
    this.Text("BPVR-parryEnabled-help", "用刀刃格挡近战攻击。");
    this.Text("BPVR-bulletDeflect", "弹反子弹");
    this.Text("BPVR-bulletDeflect-help", "需要启用动作格挡。");
    this.Text("BPVR-openSensitivity", "展开灵敏度");
    this.Text("BPVR-openSensitivity-help", "数值越高，向任意方向轻挥即可触发。");
    this.Text("BPVR-closeSensitivity", "收回灵敏度");
    this.Text("BPVR-closeSensitivity-help", "数值越高，向任意方向轻挥即可触发。");
    this.Text("BPVR-dynamicBlades", "动态螳螂刀");
    this.Text("BPVR-dynamicBlades-help", "刀刃随手臂和手腕移动。关闭后刀刃固定。");
    this.Text("BPVR-bladeAmplitude", "活动幅度 (%)");
    this.Text("BPVR-bladeAmplitude-help", "调整刀刃的倾斜角度和伸缩距离。");
    this.Text("BPVR-bladeResponse", "响应速度 (%)");
    this.Text("BPVR-bladeResponse-help", "数值越高，刀刃跟随动作的速度越快。");
    this.Text("BPVR-chargedLeap", "地面突进");
    this.Text("BPVR-chargedLeap-help", "瞄准敌人，或在空地向前突进1.6米。按住扳机并向前推臂。双刃展开时，同时按住两个扳机并向前伸出双臂。松开即可取消。");
    this.Text("BPVR-climbSlideSpeed", "滑墙速度");
    this.Text("BPVR-climbSlideSpeed-help", "55 表示每秒 5.5 米。");
    this.Text("BPVR-climbBackflip", "后空翻");
    this.Text("BPVR-climbBackflip-help", "双手推墙后松开两侧握把键。视角可能会旋转。");
    this.Text("BPVR-enabled", "手势终结技");
    this.Text("BPVR-enabled-help", "松开握把键和扳机，朝虚弱的敌人同时伸出双臂。");
    this.Text("BPVR-comboHits", "终结所需命中次数");
    this.Text("BPVR-comboHits-help", "命中指定次数后即可使用终结动作。");
    this.Text("BPVR-comboSlow", "世界速度 (%)");
    this.Text("BPVR-comboSlow-help", "设为 100 时连击期间时间正常流逝。");
    this.Text("BPVR-resistance", "穿刺阻力");
    this.Text("BPVR-resistance-help", "连击时，刺入和拔出刀刃会有阻力。");
    this.Text("BPVR-indicators", "目标标记");
    this.Text("BPVR-indicators-help", "可发动连击时显示圆环。");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textszhtw extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "刀刃");
    this.Text("BPVR-movement", "移動");
    this.Text("BPVR-finishers", "終結技");
    this.Text("BPVR-hud", "介面");
    this.Text("BPVR-physx", "刀刃碰撞");
    this.Text("BPVR-physx-help", "刀刃接觸物體或角色時會停下。");
    this.Text("BPVR-hybridEnabled", "副手刀刃");
    this.Text("BPVR-hybridEnabled-help", "手持其他武器時可使用另一隻手臂的刀刃。");
    this.Text("BPVR-parryEnabled", "動作格擋");
    this.Text("BPVR-parryEnabled-help", "用刀刃格擋近戰攻擊。");
    this.Text("BPVR-bulletDeflect", "反彈子彈");
    this.Text("BPVR-bulletDeflect-help", "需要啟用動作格擋。");
    this.Text("BPVR-openSensitivity", "展開靈敏度");
    this.Text("BPVR-openSensitivity-help", "數值越高，往任意方向輕揮即可觸發。");
    this.Text("BPVR-closeSensitivity", "收回靈敏度");
    this.Text("BPVR-closeSensitivity-help", "數值越高，往任意方向輕揮即可觸發。");
    this.Text("BPVR-dynamicBlades", "動態螳螂刀");
    this.Text("BPVR-dynamicBlades-help", "刀刃隨手臂和手腕移動。關閉後刀刃固定。");
    this.Text("BPVR-bladeAmplitude", "活動幅度 (%)");
    this.Text("BPVR-bladeAmplitude-help", "調整刀刃的傾斜角度和伸縮距離。");
    this.Text("BPVR-bladeResponse", "反應速度 (%)");
    this.Text("BPVR-bladeResponse-help", "數值越高，刀刃跟隨動作的速度越快。");
    this.Text("BPVR-chargedLeap", "地面突進");
    this.Text("BPVR-chargedLeap-help", "瞄準敵人，或在空地向前突進1.6公尺。按住扳機並向前伸出手臂。展開雙刃時，按住兩個扳機並向前伸出雙臂。放開即可取消。");
    this.Text("BPVR-climbSlideSpeed", "滑牆速度");
    this.Text("BPVR-climbSlideSpeed-help", "55 表示每秒 5.5 公尺。");
    this.Text("BPVR-climbBackflip", "後空翻");
    this.Text("BPVR-climbBackflip-help", "雙手推牆後放開兩側握把鍵。視角可能會旋轉。");
    this.Text("BPVR-enabled", "手勢終結技");
    this.Text("BPVR-enabled-help", "放開握把鍵和扳機，朝虛弱的敵人同時伸出雙臂。");
    this.Text("BPVR-comboHits", "終結所需命中次數");
    this.Text("BPVR-comboHits-help", "命中指定次數後即可使用終結動作。");
    this.Text("BPVR-comboSlow", "世界速度 (%)");
    this.Text("BPVR-comboSlow-help", "設為 100 時連擊期間時間正常流逝。");
    this.Text("BPVR-resistance", "穿刺阻力");
    this.Text("BPVR-resistance-help", "連擊時，刺入和拔出刀刃會有阻力。");
    this.Text("BPVR-indicators", "目標標記");
    this.Text("BPVR-indicators-help", "可發動連擊時顯示圓環。");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsthth extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "ใบมีด");
    this.Text("BPVR-movement", "การเคลื่อนไหว");
    this.Text("BPVR-finishers", "ท่าปิดฉาก");
    this.Text("BPVR-hud", "การแสดงผล");
    this.Text("BPVR-physx", "การชนของใบมีด");
    this.Text("BPVR-physx-help", "ใบมีดจะหยุดเมื่อชนวัตถุหรือตัวละคร");
    this.Text("BPVR-hybridEnabled", "ใบมีดแขนข้างที่ว่าง");
    this.Text("BPVR-hybridEnabled-help", "ใช้ใบมีดขณะถืออาวุธอื่น");
    this.Text("BPVR-parryEnabled", "ปัดป้องด้วยท่าทาง");
    this.Text("BPVR-parryEnabled-help", "ใช้ใบมีดป้องกันการโจมตีระยะประชิด");
    this.Text("BPVR-bulletDeflect", "สะท้อนกระสุน");
    this.Text("BPVR-bulletDeflect-help", "ต้องเปิดการปัดป้องด้วยท่าทาง");
    this.Text("BPVR-openSensitivity", "ความไวในการกาง");
    this.Text("BPVR-openSensitivity-help", "ค่ายิ่งสูงยิ่งใช้การขยับน้อยลงในทุกทิศทาง");
    this.Text("BPVR-closeSensitivity", "ความไวในการเก็บ");
    this.Text("BPVR-closeSensitivity-help", "ค่ายิ่งสูงยิ่งใช้การขยับน้อยลงในทุกทิศทาง");
    this.Text("BPVR-dynamicBlades", "ใบมีดแมนทิสแบบเคลื่อนไหว");
    this.Text("BPVR-dynamicBlades-help", "ใบมีดขยับตามแขนและข้อมือ ปิดเพื่อให้ใบมีดอยู่กับที่");
    this.Text("BPVR-bladeAmplitude", "ระยะการเคลื่อนไหว (%)");
    this.Text("BPVR-bladeAmplitude-help", "ปรับมุมเอียงและระยะยืดของใบมีด");
    this.Text("BPVR-bladeResponse", "การตอบสนอง (%)");
    this.Text("BPVR-bladeResponse-help", "ค่ายิ่งสูง ใบมีดยิ่งตอบสนองเร็ว");
    this.Text("BPVR-chargedLeap", "พุ่งบนพื้น");
    this.Text("BPVR-chargedLeap-help", "เล็งศัตรูหรือพุ่งไปข้างหน้า 1.6 เมตรเมื่อทางโล่ง กดไกแล้วเหยียดแขนไปข้างหน้า หากกางใบมีดทั้งสองข้าง ให้ใช้ไกและแขนทั้งสองข้าง ปล่อยเพื่อยกเลิก");
    this.Text("BPVR-climbSlideSpeed", "ความเร็วในการไถลตามผนัง");
    this.Text("BPVR-climbSlideSpeed-help", "55 หมายถึง 5.5 เมตรต่อวินาที");
    this.Text("BPVR-climbBackflip", "ตีลังกากลับหลัง");
    this.Text("BPVR-climbBackflip-help", "ดันผนังแล้วปล่อยปุ่มจับทั้งสองข้าง มุมมองอาจหมุน");
    this.Text("BPVR-enabled", "ปิดฉากด้วยท่าทาง");
    this.Text("BPVR-enabled-help", "ปล่อยปุ่มจับและไก แล้วเหยียดแขนทั้งสองพร้อมกันไปทางศัตรูที่อ่อนแรง");
    this.Text("BPVR-comboHits", "จำนวนครั้งก่อนปิดฉาก");
    this.Text("BPVR-comboHits-help", "ปลดล็อกท่าสุดท้ายเมื่อโจมตีครบจำนวน");
    this.Text("BPVR-comboSlow", "ความเร็วของโลก (%)");
    this.Text("BPVR-comboSlow-help", "ตั้งเป็น 100 เพื่อให้เวลาเดินตามปกติระหว่างคอมโบ");
    this.Text("BPVR-resistance", "แรงต้านเมื่อแทง");
    this.Text("BPVR-resistance-help", "ระหว่างคอมโบจะรู้สึกถึงแรงต้านเมื่อแทงและดึงใบมีดออก");
    this.Text("BPVR-indicators", "สัญลักษณ์เป้าหมาย");
    this.Text("BPVR-indicators-help", "แสดงวงแหวนเมื่อใช้คอมโบได้");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsarar extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "الشفرات");
    this.Text("BPVR-movement", "الحركة");
    this.Text("BPVR-finishers", "الضربات القاضية");
    this.Text("BPVR-hud", "العرض");
    this.Text("BPVR-physx", "تصادم الشفرات");
    this.Text("BPVR-physx-help", "تتوقف الشفرات عند ملامسة الأجسام والشخصيات.");
    this.Text("BPVR-hybridEnabled", "شفرة الذراع الحرة");
    this.Text("BPVR-hybridEnabled-help", "استخدم شفرة أثناء حمل سلاح آخر.");
    this.Text("BPVR-parryEnabled", "الصد بالحركة");
    this.Text("BPVR-parryEnabled-help", "صد هجمات الاشتباك بالشفرات.");
    this.Text("BPVR-bulletDeflect", "رد الرصاص");
    this.Text("BPVR-bulletDeflect-help", "يتطلب تفعيل الصد بالحركة.");
    this.Text("BPVR-openSensitivity", "حساسية الفتح");
    this.Text("BPVR-openSensitivity-help", "كلما زادت القيمة كفت حركة أصغر في أي اتجاه.");
    this.Text("BPVR-closeSensitivity", "حساسية الإغلاق");
    this.Text("BPVR-closeSensitivity-help", "كلما زادت القيمة كفت حركة أصغر في أي اتجاه.");
    this.Text("BPVR-dynamicBlades", "شفرات مانتيس المتحركة");
    this.Text("BPVR-dynamicBlades-help", "تتبع الشفرات حركة الذراع والمعصم. عطّل الخيار لتثبيتها.");
    this.Text("BPVR-bladeAmplitude", "نطاق الحركة (%)");
    this.Text("BPVR-bladeAmplitude-help", "يضبط زاوية ميل الشفرات ومدى امتدادها.");
    this.Text("BPVR-bladeResponse", "سرعة الاستجابة (%)");
    this.Text("BPVR-bladeResponse-help", "كلما زادت القيمة استجابت الشفرات للحركة بسرعة أكبر.");
    this.Text("BPVR-chargedLeap", "اندفاع أرضي");
    this.Text("BPVR-chargedLeap-help", "صوّب نحو عدو أو اندفع 1.6 متر للأمام إذا كان الطريق خاليًا. اضغط على الزناد وادفع ذراعك للأمام. عند إخراج النصلين استخدم الزنادين والذراعين معًا. اترك الزناد للإلغاء.");
    this.Text("BPVR-climbSlideSpeed", "سرعة الانزلاق على الجدار");
    this.Text("BPVR-climbSlideSpeed-help", "القيمة 55 تعني 5.5 متر في الثانية.");
    this.Text("BPVR-climbBackflip", "شقلبة خلفية");
    this.Text("BPVR-climbBackflip-help", "ادفع الجدار ثم حرر زري الإمساك. قد يدور المشهد.");
    this.Text("BPVR-enabled", "الضربات القاضية بالإيماءات");
    this.Text("BPVR-enabled-help", "مد ذراعيك نحو عدو ضعيف.");
    this.Text("BPVR-comboHits", "عدد الضربات المطلوبة");
    this.Text("BPVR-comboHits-help", "تتاح الحركة الأخيرة بعد هذا العدد من الضربات.");
    this.Text("BPVR-comboSlow", "سرعة العالم (%)");
    this.Text("BPVR-comboSlow-help", "عند 100 يمر الوقت بشكل طبيعي أثناء السلسلة.");
    this.Text("BPVR-resistance", "مقاومة الاختراق");
    this.Text("BPVR-resistance-help", "اشعر بالمقاومة عند غرس النصل وسحبه أثناء الضربات المتتالية.");
    this.Text("BPVR-indicators", "علامات الهدف");
    this.Text("BPVR-indicators-help", "تظهر الحلقة عندما تتوفر سلسلة ضربات.");
  }
}

@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))
public class Textsesmx extends ModLocalizationPackage {
  protected func DefineTexts() -> Void {
    this.Text("BPVR-blades", "Cuchillas");
    this.Text("BPVR-movement", "Movimiento");
    this.Text("BPVR-finishers", "Remates");
    this.Text("BPVR-hud", "Interfaz");
    this.Text("BPVR-physx", "Colisiones de las cuchillas");
    this.Text("BPVR-physx-help", "Las cuchillas chocan con objetos y personajes.");
    this.Text("BPVR-hybridEnabled", "Cuchilla del brazo libre");
    this.Text("BPVR-hybridEnabled-help", "Usa una cuchilla al llevar otra arma.");
    this.Text("BPVR-parryEnabled", "Paradas físicas");
    this.Text("BPVR-parryEnabled-help", "Bloquea golpes cuerpo a cuerpo con las cuchillas.");
    this.Text("BPVR-bulletDeflect", "Desvío de balas");
    this.Text("BPVR-bulletDeflect-help", "Requiere paradas físicas.");
    this.Text("BPVR-openSensitivity", "Sensibilidad de apertura");
    this.Text("BPVR-openSensitivity-help", "Un valor alto permite un gesto más corto en cualquier dirección.");
    this.Text("BPVR-closeSensitivity", "Sensibilidad de cierre");
    this.Text("BPVR-closeSensitivity-help", "Un valor alto permite un gesto más corto en cualquier dirección.");
    this.Text("BPVR-dynamicBlades", "Cuchillas mantis dinámicas");
    this.Text("BPVR-dynamicBlades-help", "Las cuchillas siguen el brazo y la muñeca. Desactiva esta opción para dejarlas fijas.");
    this.Text("BPVR-bladeAmplitude", "Amplitud (%)");
    this.Text("BPVR-bladeAmplitude-help", "Ajusta la inclinación y el recorrido de las cuchillas.");
    this.Text("BPVR-bladeResponse", "Respuesta (%)");
    this.Text("BPVR-bladeResponse-help", "Con valores altos, las cuchillas reaccionan más rápido.");
    this.Text("BPVR-chargedLeap", "Impulso terrestre");
    this.Text("BPVR-chargedLeap-help", "Apunta a un enemigo o avanza 1,6 m en terreno despejado. Pulsa el gatillo y lanza el brazo hacia delante. Con dos hojas, usa ambos gatillos y brazos. Suelta para cancelar.");
    this.Text("BPVR-climbSlideSpeed", "Deslizamiento por paredes");
    this.Text("BPVR-climbSlideSpeed-help", "55 equivale a 5,5 m/s.");
    this.Text("BPVR-climbBackflip", "Voltereta hacia atrás");
    this.Text("BPVR-climbBackflip-help", "Impúlsate contra la pared y suelta ambos agarres. La vista puede girar.");
    this.Text("BPVR-enabled", "Remates con gestos");
    this.Text("BPVR-enabled-help", "Suelta los botones de agarre y los gatillos. Extiende ambos brazos a la vez hacia un enemigo debilitado.");
    this.Text("BPVR-comboHits", "Golpes antes del remate");
    this.Text("BPVR-comboHits-help", "Desbloquea el gesto final tras estos golpes.");
    this.Text("BPVR-comboSlow", "Velocidad del mundo (%)");
    this.Text("BPVR-comboSlow-help", "Con 100 el tiempo transcurre normalmente durante el combo.");
    this.Text("BPVR-resistance", "Resistencia al atravesar");
    this.Text("BPVR-resistance-help", "Siente resistencia al clavar y retirar la hoja durante los combos.");
    this.Text("BPVR-indicators", "Indicadores de objetivo");
    this.Text("BPVR-indicators-help", "Muestra el anillo cuando hay un combo disponible.");
  }
}
