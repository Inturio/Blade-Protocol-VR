-- Source commune des textes CET, Native Settings UI et Codeware.
-- Après édition, exécuter tools/Build-MantisLocales.py puis vérifier avec --check.
-- 4 sections, 17 couples libellé/aide, réglages avancés CET, listes de choix.
local rows = {
    ['en-us'] = [[
Blades|Movement|Finishers|HUD
Blade collisions|Blades stop against objects and characters.
Off-hand blade|Use the free arm with another weapon equipped.
Physical parries|Block melee attacks with your blades.
Bullet deflection|Requires physical parries.
Opening sensitivity|Higher values require a smaller flick in any direction.
Closing sensitivity|Higher values require a smaller flick in any direction.
Dynamic Mantis blades|The blades follow arm and wrist movement. Turn off to keep them rigid.
Travel (%)|Adjust how far the blades pivot and slide.
Response (%)|Higher values make the blades follow gestures faster.
Ground dash|Aim at an enemy or dash 1.6 m straight ahead on clear ground. Press the trigger and thrust forward. With two blades out, use both triggers and both arms. Release to cancel.
Wall slide speed|55 means 5.5 m/s.
Wall backflip|Push off with both hands and release both grips. The view may rotate.
Gesture finishers|Release both grips and triggers. Thrust both arms forward together towards a weakened enemy.
Hits before finishing|Unlock the final gesture after this many hits.
World speed (%)|100 keeps normal speed during a combo.
Piercing resistance|Feel the blade enter and pull free during combos.
Target markers|Show the ring when a combo is available.
Advanced|Wall fallback|Shot direction|Require Reflexes perks|Other characters (%)|Target outline|Extra blood|Ring colour|Ring opacity (%)|Let go of the katana with the grip
Adaptive|Blade angle|Shooter|Kiroshi yellow|Cyan|White
]],
    ['fr-fr'] = [[
Lames|Déplacements|Coups de grâce|Affichage
Collisions des lames|Les lames butent contre le décor et les personnages.
Lame du bras libre|Permet de déployer une lame avec une autre arme en main.
Parades physiques|Bloquez les attaques de mêlée avec les lames.
Renvoi de balles|Nécessite les parades physiques.
Sensibilité à l’ouverture|Plus la valeur est élevée, plus un petit geste suffit, dans toutes les directions.
Sensibilité à la fermeture|Plus la valeur est élevée, plus un petit geste suffit, dans toutes les directions.
Lames Mantis dynamiques|Les lames suivent le bras et le poignet. Désactivez pour retrouver les lames fixes.
Amplitude (%)|Règle l’inclinaison et la course des lames.
Réactivité (%)|Plus la valeur est élevée, plus les lames suivent vite vos gestes.
Dash au sol|Visez un ennemi ou avancez de 1,60 m sur terrain dégagé. Pressez la gâchette et poussez le bras en avant. Avec deux lames sorties, utilisez les deux gâchettes et les deux bras. Relâchez pour annuler.
Vitesse de glisse au mur|55 correspond à 5,5 m/s.
Salto arrière|Poussez sur le mur et relâchez les deux grips. La vue peut basculer.
Coups de grâce gestuels|Relâchez les grips et les gâchettes. Projetez les deux bras ensemble vers une cible affaiblie.
Coups avant la fin|Débloque le geste final après ce nombre de coups.
Vitesse du monde (%)|À 100, le temps s’écoule normalement pendant le combo.
Résistance au transpercement|En combo, la lame résiste à l’entrée et au retrait.
Repères de cible|Affiche l’anneau quand un combo est possible.
Options avancées|Arrêt mural de secours|Direction du renvoi|Exiger les avantages Réflexes|Autres personnages (%)|Contour de la cible|Sang supplémentaire|Couleur de l’anneau|Opacité de l’anneau (%)|Lâcher le katana avec le grip
Adaptative|Angle de la lame|Tireur|Jaune Kiroshi|Cyan|Blanc
]],
    ['de-de'] = [[
Klingen|Bewegung|Finisher|Anzeige
Klingenkollisionen|Klingen stoßen an Objekte und Figuren.
Klinge am freien Arm|Eine Klinge mit einer anderen Waffe kombinieren.
Physische Paraden|Nahkampfangriffe mit den Klingen abwehren.
Kugeln zurückwerfen|Erfordert physische Paraden.
Empfindlichkeit beim Öffnen|Höhere Werte erfordern eine kleinere Bewegung in beliebiger Richtung.
Empfindlichkeit beim Schließen|Höhere Werte erfordern eine kleinere Bewegung in beliebiger Richtung.
Dynamische Mantisklingen|Die Klingen folgen Arm und Handgelenk. Ausschalten für starre Klingen.
Bewegungsumfang (%)|Bestimmt Neigung und Ausfahrweg der Klingen.
Reaktion (%)|Höhere Werte lassen die Klingen schneller reagieren.
Sprintstoß am Boden|Visiere einen Gegner an oder sprinte auf freier Strecke 1,6 m vorwärts. Drücke den Abzug und stoße den Arm vor. Bei zwei Klingen nutze beide Abzüge und beide Arme. Loslassen zum Abbrechen.
Rutschtempo an Wänden|55 entspricht 5,5 m/s.
Rückwärtssalto|Mit beiden Händen abstoßen und beide Griffe lösen. Die Sicht kann sich drehen.
Gesten-Finisher|Grifftasten und Abzüge loslassen. Beide Arme gleichzeitig auf einen geschwächten Gegner zustoßen.
Treffer bis zum Abschluss|Nach so vielen Treffern wird die letzte Geste verfügbar.
Weltgeschwindigkeit (%)|Bei 100 läuft die Zeit während der Kombo normal.
Widerstand beim Durchstoßen|Bei Kombos spürst du beim Eindringen und Herausziehen Widerstand.
Zielmarkierungen|Zeigt einen Ring an, wenn eine Kombo möglich ist.
Erweitert|Ersatz für Wandstopp|Ablenkrichtung|Reflexe-Vorteile voraussetzen|Andere Figuren (%)|Zielumriss|Mehr Blut|Ringfarbe|Deckkraft (%)|Katana mit der Grifftaste loslassen
Adaptiv|Klingenwinkel|Schütze|Kiroshi-Gelb|Cyan|Weiß
]],
    ['es-es'] = [[
Cuchillas|Movimiento|Remates|Interfaz
Colisiones de las cuchillas|Las cuchillas chocan con objetos y personajes.
Cuchilla del brazo libre|Usa una cuchilla al llevar otra arma.
Paradas físicas|Bloquea golpes cuerpo a cuerpo con las cuchillas.
Desvío de balas|Requiere paradas físicas.
Sensibilidad de apertura|Un valor alto permite un gesto más corto en cualquier dirección.
Sensibilidad de cierre|Un valor alto permite un gesto más corto en cualquier dirección.
Cuchillas mantis dinámicas|Las cuchillas siguen el brazo y la muñeca. Desactiva esta opción para dejarlas fijas.
Amplitud (%)|Ajusta la inclinación y el recorrido de las cuchillas.
Respuesta (%)|Con valores altos, las cuchillas reaccionan más rápido.
Impulso terrestre|Apunta a un enemigo o avanza 1,6 m en terreno despejado. Pulsa el gatillo y lanza el brazo hacia delante. Con dos hojas, usa ambos gatillos y brazos. Suelta para cancelar.
Deslizamiento por paredes|55 equivale a 5,5 m/s.
Voltereta hacia atrás|Impúlsate contra la pared y suelta ambos agarres. La vista puede girar.
Remates con gestos|Suelta los botones de agarre y los gatillos. Extiende ambos brazos a la vez hacia un enemigo debilitado.
Golpes antes del remate|Desbloquea el gesto final tras estos golpes.
Velocidad del mundo (%)|Con 100 el tiempo transcurre normalmente durante el combo.
Resistencia al atravesar|Siente resistencia al clavar y retirar la hoja durante los combos.
Indicadores de objetivo|Muestra el anillo cuando hay un combo disponible.
Avanzado|Freno de pared auxiliar|Dirección de desvío|Exigir ventajas de Reflejos|Otros personajes (%)|Contorno del objetivo|Sangre adicional|Color del anillo|Opacidad del anillo (%)|Soltar la katana con el agarre
Adaptativa|Ángulo de la cuchilla|Tirador|Amarillo Kiroshi|Cian|Blanco
]],
    ['it-it'] = [[
Lame|Movimento|Mosse finali|Interfaccia
Collisioni delle lame|Le lame si fermano contro oggetti e personaggi.
Lama sul braccio libero|Usa una lama mentre impugni un’altra arma.
Parate fisiche|Blocca i colpi in mischia con le lame.
Deviazione proiettili|Richiede le parate fisiche.
Sensibilità di apertura|Un valore alto richiede un gesto più breve in qualsiasi direzione.
Sensibilità di chiusura|Un valore alto richiede un gesto più breve in qualsiasi direzione.
Lame da mantide dinamiche|Le lame seguono il braccio e il polso. Disattiva per tenerle fisse.
Ampiezza (%)|Regola inclinazione e corsa delle lame.
Reattività (%)|Aumenta il valore per una risposta più rapida.
Scatto a terra|Mira a un nemico o scatta in avanti di 1,6 m su terreno libero. Premi il grilletto e spingi il braccio in avanti. Con due lame usa entrambi i grilletti e le braccia. Rilascia per annullare.
Scivolata sul muro|55 equivale a 5,5 m/s.
Salto mortale all’indietro|Spingi contro il muro e rilascia entrambe le prese. La visuale può ruotare.
Mosse finali con gesti|Rilascia i pulsanti di presa e i grilletti. Spingi insieme le braccia verso un nemico indebolito.
Colpi prima della fine|Sblocca il gesto finale dopo questo numero di colpi.
Velocità del mondo (%)|A 100 il tempo scorre normalmente durante la combo.
Resistenza alla penetrazione|Durante le combo senti resistenza quando affondi ed estrai la lama.
Indicatori del bersaglio|Mostra l’anello quando è possibile eseguire una combo.
Avanzate|Arresto al muro di riserva|Direzione deviazione|Richiedi talenti Riflessi|Altri personaggi (%)|Contorno bersaglio|Sangue extra|Colore anello|Opacità anello (%)|Lasciare la katana con la presa
Adattiva|Angolo della lama|Tiratore|Giallo Kiroshi|Ciano|Bianco
]],
    ['pt-br'] = [[
Lâminas|Movimento|Finalizações|Interface
Colisões das lâminas|As lâminas param ao tocar objetos e personagens.
Lâmina no braço livre|Use uma lâmina com outra arma equipada.
Defesa física|Bloqueie golpes corpo a corpo com as lâminas.
Desvio de balas|Requer defesa física.
Sensibilidade de abertura|Valores maiores exigem um gesto menor em qualquer direção.
Sensibilidade de fechamento|Valores maiores exigem um gesto menor em qualquer direção.
Lâminas louva-a-deus dinâmicas|As lâminas acompanham o braço e o pulso. Desative para mantê-las fixas.
Amplitude (%)|Ajusta a inclinação e o curso das lâminas.
Resposta (%)|Valores maiores fazem as lâminas reagirem mais rápido.
Arrancada no chão|Mire em um inimigo ou avance 1,6 m em terreno livre. Aperte o gatilho e mova o braço para a frente. Com duas lâminas, use os dois gatilhos e os dois braços. Solte para cancelar.
Deslize na parede|55 equivale a 5,5 m/s.
Salto mortal para trás|Empurre a parede e solte os dois botões de segurar. A visão pode girar.
Finalizações por gestos|Solte os botões de empunhadura e os gatilhos. Estenda os dois braços ao mesmo tempo na direção de um inimigo enfraquecido.
Golpes antes da finalização|Libera o gesto final após esta quantidade de golpes.
Velocidade do mundo (%)|Com 100, o tempo passa normalmente no combo.
Resistência ao perfurar|Sinta resistência ao cravar e retirar a lâmina nos combos.
Indicadores de alvo|Mostra o anel quando um combo está disponível.
Avançado|Freio de parede auxiliar|Direção do desvio|Exigir vantagens de Reflexos|Outros personagens (%)|Contorno do alvo|Sangue extra|Cor do anel|Opacidade do anel (%)|Soltar a katana com o grip
Adaptável|Ângulo da lâmina|Atirador|Amarelo Kiroshi|Ciano|Branco
]],
    ['pl-pl'] = [[
Ostrza|Ruch|Ciosy kończące|Interfejs
Kolizje ostrzy|Ostrza zatrzymują się na obiektach i postaciach.
Ostrze wolnej ręki|Używaj ostrza razem z inną bronią.
Parowanie ruchami|Blokuj ciosy wręcz ostrzami.
Odbijanie pocisków|Wymaga parowania ruchami.
Czułość wysuwania|Wyższa wartość pozwala na krótszy ruch w dowolnym kierunku.
Czułość chowania|Wyższa wartość pozwala na krótszy ruch w dowolnym kierunku.
Dynamiczne ostrza modliszki|Ostrza reagują na ruch ręki i nadgarstka. Wyłącz, aby je usztywnić.
Zakres ruchu (%)|Określa nachylenie i wysunięcie ostrzy.
Szybkość reakcji (%)|Wyższa wartość przyspiesza reakcję ostrzy.
Zryw na ziemi|Wyceluj we wroga lub rusz o 1,6 m do przodu na wolnej przestrzeni. Naciśnij spust i pchnij rękę do przodu. Przy dwóch ostrzach użyj obu spustów i obu rąk. Puść, aby anulować.
Prędkość zjazdu po ścianie|55 oznacza 5,5 m/s.
Salto w tył|Odepchnij się od ściany i puść oba chwyty. Widok może się obrócić.
Gesty kończące|Zwolnij przyciski chwytu i spusty. Wyciągnij obie ręce jednocześnie w stronę osłabionego wroga.
Liczba trafień|Po tylu trafieniach odblokujesz ostatni gest.
Prędkość świata (%)|Przy 100 czas w trakcie kombinacji płynie normalnie.
Opór przy przebijaniu|Podczas kombinacji poczujesz opór przy wbijaniu i wyciąganiu ostrza.
Wskaźniki celu|Pokazuje pierścień, gdy można wykonać kombinację.
Zaawansowane|Zapasowy opór ścian|Kierunek odbicia|Wymagaj atutów Refleksu|Inne postacie (%)|Obrys celu|Więcej krwi|Kolor pierścienia|Krycie pierścienia (%)|Upuszczanie katany przyciskiem chwytu
Automatyczny|Kąt ostrza|Strzelec|Żółty Kiroshi|Cyjan|Biały
]],
    ['ru-ru'] = [[
Клинки|Движение|Добивания|Интерфейс
Столкновения клинков|Клинки упираются в объекты и персонажей.
Клинок свободной руки|Позволяет использовать клинок вместе с другим оружием.
Парирование движением|Блокируйте удары в ближнем бою клинками.
Отражение пуль|Требуется парирование движением.
Чувствительность выдвижения|Чем выше значение, тем короче жест в любом направлении.
Чувствительность втягивания|Чем выше значение, тем короче жест в любом направлении.
Подвижные клинки богомола|Клинки следуют за движениями руки и запястья. Отключите, чтобы зафиксировать их.
Амплитуда (%)|Угол наклона и ход клинков.
Скорость отклика (%)|Чем выше значение, тем быстрее реагируют клинки.
Рывок на земле|Цельтесь во врага или сделайте рывок на 1,6 м вперёд по свободному пути. Нажмите курок и резко вытяните руку вперёд. С двумя клинками используйте оба курка и обе руки. Отпустите для отмены.
Скольжение по стене|55 соответствует 5,5 м/с.
Сальто назад|Оттолкнитесь от стены и отпустите оба захвата. Камера может вращаться.
Добивания жестами|Отпустите кнопки хвата и курки. Одновременно вытяните обе руки в сторону ослабленного врага.
Удары до добивания|После стольких ударов откроется последний жест.
Скорость мира (%)|При 100 время во время серии идёт как обычно.
Сопротивление при ударе|Во время комбо чувствуется сопротивление при вонзании и извлечении клинка.
Метки цели|Показывает кольцо, когда доступна серия ударов.
Дополнительно|Резервная остановка у стены|Направление отражения|Требовать способности реакции|Другие персонажи (%)|Контур цели|Больше крови|Цвет кольца|Непрозрачность (%)|Отпускать катану кнопкой хвата
Адаптивное|Угол клинка|Стрелок|Жёлтый Kiroshi|Голубой|Белый
]],
    ['ua-ua'] = [[
Клинки|Рух|Добивання|Інтерфейс
Зіткнення клинків|Клинки впираються в об’єкти та персонажів.
Клинок вільної руки|Використовуйте клинок разом з іншою зброєю.
Парирування рухом|Блокуйте удари в ближньому бою клинками.
Відбиття куль|Потребує парирування рухом.
Чутливість висування|Що вище значення, то коротший рух у будь-якому напрямку.
Чутливість втягування|Що вище значення, то коротший рух у будь-якому напрямку.
Рухомі клинки богомола|Клинки повторюють рухи руки й зап’ястка. Вимкніть, щоб зафіксувати їх.
Амплітуда (%)|Регулює нахил і хід клинків.
Швидкість реакції (%)|Що вище значення, то швидше реагують клинки.
Ривок на землі|Цільтеся у ворога або зробіть ривок на 1,6 м уперед, якщо шлях вільний. Натисніть гачок і різко витягніть руку вперед. З двома лезами використовуйте обидва гачки й обидві руки. Відпустіть для скасування.
Ковзання по стіні|55 відповідає 5,5 м/с.
Сальто назад|Відштовхніться від стіни й відпустіть обидва захвати. Камера може обертатися.
Добивання жестами|Відпустіть кнопки хвату та гачки. Одночасно простягніть обидві руки до ослабленого ворога.
Удари до добивання|Після стількох ударів відкриється останній жест.
Швидкість світу (%)|За 100 час під час серії плине як зазвичай.
Опір під час проколювання|Під час комбо відчувається опір під час встромляння й витягання леза.
Позначки цілі|Показує кільце, коли можна виконати серію ударів.
Додатково|Резервна зупинка біля стіни|Напрямок відбиття|Вимагати навички реакції|Інші персонажі (%)|Контур цілі|Більше крові|Колір кільця|Непрозорість (%)|Відпускати катану кнопкою хвату
Адаптивний|Кут клинка|Стрілець|Жовтий Kiroshi|Блакитний|Білий
]],
    ['cz-cz'] = [[
Čepele|Pohyb|Dorážení|Rozhraní
Kolize čepelí|Čepele se zastaví o předměty a postavy.
Čepel na volné ruce|Použij čepel společně s jinou zbraní.
Fyzické krytí|Kryj útoky zblízka čepelemi.
Odrážení střel|Vyžaduje fyzické krytí.
Citlivost vysunutí|Vyšší hodnota vyžaduje kratší pohyb v libovolném směru.
Citlivost zasunutí|Vyšší hodnota vyžaduje kratší pohyb v libovolném směru.
Pohyblivé čepele kudlanky|Čepele sledují pohyb paže a zápěstí. Vypnutím je zafixujete.
Rozsah pohybu (%)|Určuje náklon a vysunutí čepelí.
Rychlost reakce (%)|Vyšší hodnota zrychlí reakci čepelí.
Výpad na zemi|Zamiř na nepřítele nebo vyraz o 1,6 m vpřed, pokud je cesta volná. Stiskni spoušť a prudce vysuň ruku vpřed. Se dvěma čepelemi použij obě spouště i obě ruce. Uvolněním akci zrušíš.
Rychlost skluzu po zdi|55 znamená 5,5 m/s.
Salto vzad|Odraz se od zdi a uvolni oba úchopy. Pohled se může otočit.
Dorážení gesty|Pusť tlačítka úchopu i spouště. Vysuň obě ruce současně k oslabenému protivníkovi.
Údery před doražením|Po tomto počtu úderů se odemkne poslední gesto.
Rychlost světa (%)|Při 100 běží čas během komba normálně.
Odpor při probodnutí|Během komba ucítíš odpor při zabodnutí a vytažení čepele.
Značky cíle|Zobrazí kruh, když je možné provést kombo.
Pokročilé|Záložní zastavení u zdi|Směr odrazu|Vyžadovat výhody Reflexů|Ostatní postavy (%)|Obrys cíle|Více krve|Barva kruhu|Krytí kruhu (%)|Pustit katanu tlačítkem úchopu
Adaptivní|Úhel čepele|Střelec|Žlutá Kiroshi|Azurová|Bílá
]],
    ['hu-hu'] = [[
Pengék|Mozgás|Kivégzések|Kijelző
Pengeütközés|A pengék megakadnak a tárgyakban és a szereplőkben.
Penge a szabad karon|Másik fegyver mellett is használhatsz pengét.
Fizikai hárítás|Védd ki a közelharci támadásokat a pengékkel.
Lövedékek visszaverése|Fizikai hárítás szükséges.
Nyitási érzékenység|Nagyobb értéknél kisebb mozdulat is elég bármely irányba.
Zárási érzékenység|Nagyobb értéknél kisebb mozdulat is elég bármely irányba.
Mozgó sáskapengék|A pengék követik a kar és a csukló mozgását. Kikapcsolva rögzítve maradnak.
Mozgástartomány (%)|A pengék dőlését és kinyúlását szabályozza.
Reakciósebesség (%)|Magasabb értéknél a pengék gyorsabban reagálnak.
Kitörés a földön|Célozz egy ellenfélre, vagy ha szabad az út, törj előre 1,6 métert. Húzd meg a ravaszt, és lendítsd előre a karod. Két pengével használd mindkét ravaszt és mindkét karod. Az elengedés megszakítja a mozdulatot.
Csúszás a falon|55 értéke 5,5 m/s.
Hátraszaltó|Lökd el magad a faltól és engedd el mindkét markolatgombot. A nézet elfordulhat.
Kivégzés mozdulattal|Engedd el a markolatgombokat és a ravaszokat. Lökd előre egyszerre mindkét karod a legyengült ellenfél felé.
Ütések a kivégzés előtt|Ennyi ütés után válik elérhetővé a zárómozdulat.
Világ sebessége (%)|100 esetén az idő normálisan telik a kombó alatt.
Ellenállás szúráskor|Kombók során érezheted a penge ellenállását szúráskor és kihúzáskor.
Céljelzések|Gyűrű jelzi, ha kombó indítható.
Haladó|Tartalék fali ütközés|Visszaverés iránya|Reflexek képességei szükségesek|Más szereplők (%)|Cél körvonala|Több vér|Gyűrű színe|Fedettség (%)|Katana elengedése a markolatgombbal
Adaptív|Penge szöge|Lövész|Kiroshi sárga|Cián|Fehér
]],
    ['tr-tr'] = [[
Bıçaklar|Hareket|Bitirici hamleler|Arayüz
Bıçak çarpışmaları|Bıçaklar nesnelere ve karakterlere çarpınca durur.
Boştaki kolun bıçağı|Başka bir silah kuşanırken bıçak kullan.
Fiziksel savuşturma|Yakın dövüş saldırılarını bıçaklarla engelle.
Mermi sektirme|Fiziksel savuşturma gerektirir.
Açılma hassasiyeti|Değer arttıkça herhangi bir yönde daha küçük bir hareket yeterlidir.
Kapanma hassasiyeti|Değer arttıkça herhangi bir yönde daha küçük bir hareket yeterlidir.
Dinamik Mantis bıçakları|Bıçaklar kol ve bileği takip eder. Sabitlemek için kapat.
Hareket aralığı (%)|Bıçakların eğimini ve uzama mesafesini ayarlar.
Tepki hızı (%)|Yüksek değerlerde bıçaklar daha hızlı tepki verir.
Yerde atılma|Bir düşmana nişan al veya yol açıksa 1,6 m ileri atıl. Tetiğe bas ve kolunu ileri it. İki bıçak açıkken iki tetiği ve iki kolunu kullan. İptal etmek için bırak.
Duvardan kayma hızı|55 değeri 5,5 m/sn demektir.
Geri takla|Duvardan güç alıp iki kavrama tuşunu bırak. Görüş dönebilir.
Hareketle bitirme|Kavrama tuşlarını ve tetikleri bırak. İki kolunu aynı anda zayıf düşen düşmana doğru uzat.
Bitiriş öncesi vuruşlar|Bu kadar vuruştan sonra son hareket açılır.
Dünya hızı (%)|100 değerinde kombo sırasında zaman normal akar.
Saplama direnci|Kombolarda bıçağı saplarken ve çekerken direnç hissedersin.
Hedef işaretleri|Kombo yapılabildiğinde halkayı gösterir.
Gelişmiş|Yedek duvar freni|Sekme yönü|Refleks avantajlarını zorunlu tut|Diğer karakterler (%)|Hedef çerçevesi|Ek kan|Halka rengi|Halka opaklığı (%)|Katanayı kavrama tuşuyla bırak
Uyarlanabilir|Bıçak açısı|Atıcı|Kiroshi sarısı|Camgöbeği|Beyaz
]],
    ['jp-jp'] = [[
ブレード|移動|フィニッシャー|表示
ブレードの衝突|物やキャラクターに触れるとブレードが止まります。
空いた腕のブレード|別の武器を装備中に片腕のブレードを使えます。
動作でガード|ブレードで近接攻撃を防ぎます。
弾丸の跳ね返し|動作でガードを有効にする必要があります。
展開の感度|数値が高いほど、どの方向でも小さな動きで反応します。
収納の感度|数値が高いほど、どの方向でも小さな動きで反応します。
可動式マンティスブレード|腕と手首の動きに合わせて刃が動く。オフにすると固定される。
可動範囲（%）|刃の傾きと伸縮幅を調整する。
反応速度（%）|値が高いほど腕の動きに素早く反応する。
地上ダッシュ|敵を狙うか、障害物のない地面で前方に1.6mダッシュ。トリガーを引いたまま腕を前に突き出す。両方のブレードを出している時は両トリガーと両腕を使う。離すとキャンセル。
壁を滑る速度|55で秒速5.5メートルになります。
後方宙返り|壁を押して両方のグリップを離します。視点が回転する場合があります。
動作でフィニッシャー|グリップボタンとトリガーを離し、弱った敵に向けて両腕を同時に突き出します。
必要なヒット数|指定した回数に達すると最後の動作が使えます。
時間の速度 (%)|100でコンボ中も通常の速度になります。
刺突時の抵抗|コンボ中に刃を突き刺す時と引き抜く時に抵抗を感じる。
ターゲットマーカー|コンボが可能なときにリングを表示します。
詳細設定|壁の簡易判定|跳ね返す方向|反応のパークを必須にする|他のキャラクター (%)|対象の輪郭|出血表現を追加|リングの色|不透明度 (%)|グリップを離すと刀を落とす
自動調整|刃の角度|射手|キロシイエロー|シアン|白
]],
    ['kr-kr'] = [[
블레이드|이동|마무리 공격|화면 표시
블레이드 충돌|물체나 캐릭터에 닿으면 블레이드가 멈춥니다.
빈손 블레이드|다른 무기를 든 상태로 반대쪽 블레이드를 사용합니다.
동작으로 방어|블레이드로 근접 공격을 막습니다.
총알 튕기기|동작으로 방어를 켜야 합니다.
전개 감도|값이 높을수록 어느 방향이든 작은 동작으로 작동합니다.
수납 감도|값이 높을수록 어느 방향이든 작은 동작으로 작동합니다.
맨티스 블레이드 연동|팔과 손목의 움직임을 따라갑니다. 끄면 칼날이 고정됩니다.
동작 범위 (%)|칼날의 기울기와 이동 거리를 조절합니다.
반응 속도 (%)|값이 높을수록 동작에 빠르게 반응합니다.
지상 돌진|적을 조준하거나 앞이 비어 있으면 1.6m 앞으로 돌진하세요. 트리거를 누르고 팔을 앞으로 내미세요. 양쪽 칼날을 펼쳤다면 양쪽 트리거와 두 팔을 모두 사용하세요. 놓으면 취소됩니다.
벽 미끄러지기 속도|55는 초당 5.5m입니다.
뒤로 공중제비|벽을 밀고 양쪽 그립을 놓으세요. 시야가 회전할 수 있습니다.
동작으로 마무리|그립 버튼과 트리거를 놓고 약해진 적을 향해 두 팔을 동시에 뻗으세요.
마무리에 필요한 타격 수|이 횟수만큼 맞히면 마지막 동작을 쓸 수 있습니다.
시간 속도 (%)|100이면 콤보 중에도 시간이 정상 속도로 흐릅니다.
관통 저항|콤보 중 칼날을 찌르고 뺄 때 저항이 느껴집니다.
표적 표시|콤보가 가능할 때 고리를 표시합니다.
고급|보조 벽 충돌|반사 방향|반사 신경 특전 필요|다른 캐릭터 (%)|대상 윤곽선|추가 혈흔|고리 색상|불투명도 (%)|그립을 놓으면 카타나 떨어뜨리기
자동 조정|날 각도|사수|키로시 노랑|청록|흰색
]],
    ['zh-cn'] = [[
刀刃|移动|终结技|界面
刀刃碰撞|刀刃接触物体或角色时会停下。
副手刀刃|手持其他武器时可使用另一只手臂的刀刃。
动作格挡|用刀刃格挡近战攻击。
弹反子弹|需要启用动作格挡。
展开灵敏度|数值越高，向任意方向轻挥即可触发。
收回灵敏度|数值越高，向任意方向轻挥即可触发。
动态螳螂刀|刀刃随手臂和手腕移动。关闭后刀刃固定。
活动幅度 (%)|调整刀刃的倾斜角度和伸缩距离。
响应速度 (%)|数值越高，刀刃跟随动作的速度越快。
地面突进|瞄准敌人，或在空地向前突进1.6米。按住扳机并向前推臂。双刃展开时，同时按住两个扳机并向前伸出双臂。松开即可取消。
滑墙速度|55 表示每秒 5.5 米。
后空翻|双手推墙后松开两侧握把键。视角可能会旋转。
手势终结技|松开握把键和扳机，朝虚弱的敌人同时伸出双臂。
终结所需命中次数|命中指定次数后即可使用终结动作。
世界速度 (%)|设为 100 时连击期间时间正常流逝。
穿刺阻力|连击时，刺入和拔出刀刃会有阻力。
目标标记|可发动连击时显示圆环。
高级设置|备用墙体碰撞|反弹方向|需要反应专长|其他角色 (%)|目标轮廓|额外血迹|圆环颜色|不透明度 (%)|松开握把键放下武士刀
自适应|刀刃角度|射手|歧路司黄|青色|白色
]],
    ['zh-tw'] = [[
刀刃|移動|終結技|介面
刀刃碰撞|刀刃接觸物體或角色時會停下。
副手刀刃|手持其他武器時可使用另一隻手臂的刀刃。
動作格擋|用刀刃格擋近戰攻擊。
反彈子彈|需要啟用動作格擋。
展開靈敏度|數值越高，往任意方向輕揮即可觸發。
收回靈敏度|數值越高，往任意方向輕揮即可觸發。
動態螳螂刀|刀刃隨手臂和手腕移動。關閉後刀刃固定。
活動幅度 (%)|調整刀刃的傾斜角度和伸縮距離。
反應速度 (%)|數值越高，刀刃跟隨動作的速度越快。
地面突進|瞄準敵人，或在空地向前突進1.6公尺。按住扳機並向前伸出手臂。展開雙刃時，按住兩個扳機並向前伸出雙臂。放開即可取消。
滑牆速度|55 表示每秒 5.5 公尺。
後空翻|雙手推牆後放開兩側握把鍵。視角可能會旋轉。
手勢終結技|放開握把鍵和扳機，朝虛弱的敵人同時伸出雙臂。
終結所需命中次數|命中指定次數後即可使用終結動作。
世界速度 (%)|設為 100 時連擊期間時間正常流逝。
穿刺阻力|連擊時，刺入和拔出刀刃會有阻力。
目標標記|可發動連擊時顯示圓環。
進階設定|備用牆面碰撞|反彈方向|需要反應專長|其他角色 (%)|目標輪廓|額外血跡|圓環顏色|不透明度 (%)|鬆開握把鍵放下武士刀
自適應|刀刃角度|射手|歧路司黃|青色|白色
]],
    ['th-th'] = [[
ใบมีด|การเคลื่อนไหว|ท่าปิดฉาก|การแสดงผล
การชนของใบมีด|ใบมีดจะหยุดเมื่อชนวัตถุหรือตัวละคร
ใบมีดแขนข้างที่ว่าง|ใช้ใบมีดขณะถืออาวุธอื่น
ปัดป้องด้วยท่าทาง|ใช้ใบมีดป้องกันการโจมตีระยะประชิด
สะท้อนกระสุน|ต้องเปิดการปัดป้องด้วยท่าทาง
ความไวในการกาง|ค่ายิ่งสูงยิ่งใช้การขยับน้อยลงในทุกทิศทาง
ความไวในการเก็บ|ค่ายิ่งสูงยิ่งใช้การขยับน้อยลงในทุกทิศทาง
ใบมีดแมนทิสแบบเคลื่อนไหว|ใบมีดขยับตามแขนและข้อมือ ปิดเพื่อให้ใบมีดอยู่กับที่
ระยะการเคลื่อนไหว (%)|ปรับมุมเอียงและระยะยืดของใบมีด
การตอบสนอง (%)|ค่ายิ่งสูง ใบมีดยิ่งตอบสนองเร็ว
พุ่งบนพื้น|เล็งศัตรูหรือพุ่งไปข้างหน้า 1.6 เมตรเมื่อทางโล่ง กดไกแล้วเหยียดแขนไปข้างหน้า หากกางใบมีดทั้งสองข้าง ให้ใช้ไกและแขนทั้งสองข้าง ปล่อยเพื่อยกเลิก
ความเร็วในการไถลตามผนัง|55 หมายถึง 5.5 เมตรต่อวินาที
ตีลังกากลับหลัง|ดันผนังแล้วปล่อยปุ่มจับทั้งสองข้าง มุมมองอาจหมุน
ปิดฉากด้วยท่าทาง|ปล่อยปุ่มจับและไก แล้วเหยียดแขนทั้งสองพร้อมกันไปทางศัตรูที่อ่อนแรง
จำนวนครั้งก่อนปิดฉาก|ปลดล็อกท่าสุดท้ายเมื่อโจมตีครบจำนวน
ความเร็วของโลก (%)|ตั้งเป็น 100 เพื่อให้เวลาเดินตามปกติระหว่างคอมโบ
แรงต้านเมื่อแทง|ระหว่างคอมโบจะรู้สึกถึงแรงต้านเมื่อแทงและดึงใบมีดออก
สัญลักษณ์เป้าหมาย|แสดงวงแหวนเมื่อใช้คอมโบได้
ขั้นสูง|การหยุดที่ผนังสำรอง|ทิศทางสะท้อน|ต้องมีเพิร์กปฏิกิริยา|ตัวละครอื่น (%)|เส้นขอบเป้าหมาย|เลือดเพิ่มเติม|สีวงแหวน|ความทึบ (%)|ปล่อยคาตานะด้วยปุ่มกริป
ปรับอัตโนมัติ|มุมใบมีด|ผู้ยิง|เหลืองคิโรชิ|ฟ้าอมเขียว|ขาว
]],
    ['ar-ar'] = [[
الشفرات|الحركة|الضربات القاضية|العرض
تصادم الشفرات|تتوقف الشفرات عند ملامسة الأجسام والشخصيات.
شفرة الذراع الحرة|استخدم شفرة أثناء حمل سلاح آخر.
الصد بالحركة|صد هجمات الاشتباك بالشفرات.
رد الرصاص|يتطلب تفعيل الصد بالحركة.
حساسية الفتح|كلما زادت القيمة كفت حركة أصغر في أي اتجاه.
حساسية الإغلاق|كلما زادت القيمة كفت حركة أصغر في أي اتجاه.
شفرات مانتيس المتحركة|تتبع الشفرات حركة الذراع والمعصم. عطّل الخيار لتثبيتها.
نطاق الحركة (%)|يضبط زاوية ميل الشفرات ومدى امتدادها.
سرعة الاستجابة (%)|كلما زادت القيمة استجابت الشفرات للحركة بسرعة أكبر.
اندفاع أرضي|صوّب نحو عدو أو اندفع 1.6 متر للأمام إذا كان الطريق خاليًا. اضغط على الزناد وادفع ذراعك للأمام. عند إخراج النصلين استخدم الزنادين والذراعين معًا. اترك الزناد للإلغاء.
سرعة الانزلاق على الجدار|القيمة 55 تعني 5.5 متر في الثانية.
شقلبة خلفية|ادفع الجدار ثم حرر زري الإمساك. قد يدور المشهد.
الضربات القاضية بالإيماءات|مد ذراعيك نحو عدو ضعيف.
عدد الضربات المطلوبة|تتاح الحركة الأخيرة بعد هذا العدد من الضربات.
سرعة العالم (%)|عند 100 يمر الوقت بشكل طبيعي أثناء السلسلة.
مقاومة الاختراق|اشعر بالمقاومة عند غرس النصل وسحبه أثناء الضربات المتتالية.
علامات الهدف|تظهر الحلقة عندما تتوفر سلسلة ضربات.
متقدم|توقف احتياطي عند الجدار|اتجاه الرد|اشتراط مزايا ردود الفعل|الشخصيات الأخرى (%)|حدود الهدف|دم إضافي|لون الحلقة|عتامة الحلقة (%)|إفلات الكاتانا بزر القبضة
تلقائي|زاوية الشفرة|مطلق النار|أصفر كيروشي|سماوي|أبيض
]],
}
rows['es-mx'] = rows['es-es']

local UI = {title='Blade Protocol VR – Mantis Overhaul', path='/pcoMantisVR'}
local aliases = {['ja-jp']='jp-jp', ['ko-kr']='kr-kr', ['uk-ua']='ua-ua', ['cs-cz']='cz-cz'}
local function onscreen()
    local lang = Game.GetSettingsSystem():GetVar('/language', 'OnScreen'):GetValue()
    return (type(lang) == 'string' and lang or lang.value):lower():gsub('_','-')
end

local function translate(lang)
    local text = {}
    for value in rows[lang]:gmatch('[^|\r\n]+') do text[#text+1] = value end
    return text
end

-- Ordre commun à Native Settings et CET. Les clefs internes restent stables pour les anciennes sauvegardes.
local groups = {'blades','movement','finishers','hud'}
local main = {
    {'physx',1,'physxEnabled'}, {'hybridEnabled',1},
    {'parryEnabled',1}, {'bulletDeflect',1,'bulletDeflectEnabled'},
    {'openSensitivity',1,nil,0,100,5,50}, {'closeSensitivity',1,nil,0,100,5,50},
    {'dynamicBlades',1}, {'bladeAmplitude',1,nil,0,100,5,65}, {'bladeResponse',1,nil,0,100,5,50},
    {'chargedLeap',2}, {'climbSlideSpeed',2,nil,25,100,5,55}, {'climbBackflip',2},
    {'enabled',3}, {'comboHits',3,nil,2,12,1,6}, {'comboSlow',3,nil,10,100,5,30},
    {'resistance',3}, {'indicators',4,'combatIndicators'},
}
local advanced = {
    {'wallStop'}, {'bulletAimMode',nil,nil,'aim'}, {'bulletRequirePerk'},
    {'comboFreeze',3,nil,0,20,1,4}, {'outline',3,'outlineEnabled'}, {'extraBlood',3},
    {'cueColor',nil,nil,'colors'}, {'cueOpacity',nil,nil,30,100,5,100},
    {'dropKatana'},
}
local advancedStart = 5+2*#main
local function available(f, row)
    if row[2] == 3 then return f.combosAvailable end
    if row[1] == 'hybridEnabled' then return f.hybridAvailable and f.hybrid end
    if row[1] == 'climbBackflip' then return f.backflipAvailable end
    if row[1] == 'dropKatana' then return f.katanaDrop ~= nil end
    if row[1] == 'chargedLeap' then return f.chargedLeapAvailable == true end
    return true
end
local function current(f, row)
    local v = f[row[3] or row[1]]
    if row[1] == 'cueOpacity' then return math.floor((v or 1)*100+.5) end
    if type(row[4]) == 'string' then return v or 1 end
    if row[4] then return math.floor(v or row[7]) end
    return v == true
end

function UI.refresh(f)
    local ok, lang = pcall(onscreen)
    lang = ok and (aliases[lang] or lang) or f.uiLang
    if not rows[lang] then lang = 'en-us' end
    if lang == f.uiLang then return end
    local text = translate(lang)
    f.uiLang, f.uiText = lang, text
    local k = advancedStart+#advanced+1
    f.uiChoices = {aim={text[k],text[k+1],text[k+2]}, colors={text[k+3],text[k+4],text[k+5]}}
    -- Native Settings conserve ses objets entre deux ouvertures. Actualiser sur place sans doublons.
    if not f.nsRegistered then return end
    local tab = f.ns.data and f.ns.data[UI.path:sub(2)]
    if tab and tab.subcategories then
        for n, id in ipairs(groups) do
            local group = tab.subcategories[id]
            if group then
                if CName and CName.add then CName.add(text[n]) end
                group.label = text[n]
            end
        end
    end
    for n, row in ipairs(main) do
        local widget = f.nsWidgets[row[1]]
        if widget then widget.label, widget.desc = text[3+2*n], text[4+2*n] end
    end
end

function UI.register(f, ns)
    UI.refresh(f)
    local text, widgets, paths = f.uiText, {}, {}
    if not (ns.pathExists and ns.pathExists(UI.path)) then ns.addTab(UI.path, UI.title) end
    for n, id in ipairs(groups) do
        if n ~= 3 or f.combosAvailable then
            local path = UI.path .. '/' .. id
            if ns.addSubcategory and not (ns.pathExists and ns.pathExists(path)) then
                ns.addSubcategory(path, text[n])
            end
            paths[n] = ns.addSubcategory and path or UI.path
        end
    end
    for n, row in ipairs(main) do
        if available(f, row) then
            local key, path = row[1], paths[row[2]]
            local label, desc = text[3+2*n], text[4+2*n]
            local function changed(value)
                if not f.nsSyncing then f.applySetting(key, value, 'native') end
            end
            if row[4] then
                if ns.addRangeInt then
                    widgets[key] = ns.addRangeInt(path,label,desc,row[4],row[5],row[6],current(f,row),row[7],changed)
                end
            else
                widgets[key] = ns.addSwitch(path,label,desc,current(f,row),true,changed)
            end
        end
    end
    f.ns, f.nsWidgets, f.nsRegistered = ns, widgets, true
end

local function drawRow(f, row, label, help)
    local value, changed = current(f, row), false
    if type(row[4]) == 'string' then
        local options = f.uiChoices[row[4]]
        local index, picked = ImGui.Combo(label, value-1, options, #options)
        value, changed = index+1, picked
    elseif row[4] then
        value, changed = ImGui.SliderInt(label, value, row[4], row[5])
    else
        value, changed = ImGui.Checkbox(label, value)
    end
    if changed then f.applySetting(row[1], value, 'imgui') end
    if help and ImGui.IsItemHovered and ImGui.SetTooltip and ImGui.IsItemHovered() then ImGui.SetTooltip(help) end
end

function UI.draw(f)
    if not f.uiText then UI.refresh(f) end
    local text, last = f.uiText
    if ImGui.Begin(UI.title) then
        for n, row in ipairs(main) do
            local key = row[1]
            if available(f,row) and (row[2] ~= 3 or key == 'enabled' or f.enabled)
                and (f.dynamicBlades or (key ~= 'bladeAmplitude' and key ~= 'bladeResponse'))
                and (key ~= 'bulletDeflect' or f.parryEnabled) and (key ~= 'physx' or f.physxReady) then
                if last ~= row[2] and ImGui.Text then
                    if ImGui.Separator then ImGui.Separator() end
                    ImGui.Text(text[row[2]])
                    last = row[2]
                end
                drawRow(f,row,text[3+2*n],text[4+2*n])
            end
        end
        if ImGui.CollapsingHeader and ImGui.CollapsingHeader(text[advancedStart]) then
            for n, row in ipairs(advanced) do
                if available(f,row) and (row[2] ~= 3 or f.enabled)
                    and (n < 2 or n > 3 or (f.parryEnabled and f.bulletDeflectEnabled))
                    and (n < 7 or n > 8 or f.combatIndicators) then
                    drawRow(f,row,text[advancedStart+n])
                end
            end
        end
    end
    ImGui.End()
end
return UI
