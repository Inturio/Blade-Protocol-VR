-- Tests hors jeu des règles du coup de grâce Mantis (modules purs).
-- Usage : lua tests/mantis_finisher.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
local Combo = dofile(path .. '/finisher_combo.lua')
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

local F = Combo.FINISHERS
check('trois coups de grâce de 3, 4 et 6 gestes', #F.clouage.steps == 3 and #F.decapitation.steps == 4
    and #F.demembrement.steps == 6)
check('mur → clouage', Combo.select(true, nil) == 'clouage' and Combo.select(true, 'demembrement') == 'clouage')
check('premier en terrain dégagé : démembrement', Combo.select(false, nil) == 'demembrement')
check('alternance sans répétition', Combo.select(false, 'demembrement') == 'decapitation'
    and Combo.select(false, 'decapitation') == 'demembrement')
check('fins : bras pour le clouage, tête pour la décapitation, rien pour le démembrement',
    #F.clouage.ending.sever == 2 and F.decapitation.ending.sever[1] == 'HEAD' and #F.demembrement.ending.sever == 0)
local c = Combo.new(F.clouage, 0)
check('le combo garde son coup de grâce', c.finisher == F.clouage)
check('clouage : estoc droit accepté', c:feed({side=2, kind='thrust'}, 1.0) == 'accepted')
check('trop vite ignoré sans progresser', c:feed({side=1, kind='thrust'}, 1.2) == 'too_fast' and c.index == 2)
check('mauvaise lame ignorée sans annuler (étape simple)', c:feed({side=2, kind='thrust'}, 1.5) == 'wrong' and c.index == 2)
c:feed({side=1, kind='thrust'}, 2.0)
check('étape double : geste non attendu ignoré en silence', c:feed({side=1, kind='thrust'}, 3.0) == 'ignored')
check('écarter : première lame en attente', c:feed({side=1, kind='outward'}, 3.5) == 'pending')
check('seconde lame 0,1 s après : jamais trop rapide, fin', c:feed({side=2, kind='outward'}, 3.6) == 'final' and c.done)
local d = Combo.new(F.decapitation, 0)
d:feed({side=1, kind='slash'}, 1); d:feed({side=2, kind='slash'}, 1.5)
d:feed({side=1, kind='thrust'}, 2.0)
check('étape double non finale : acceptée sans terminer', d:feed({side=2, kind='thrust'}, 2.2) == 'accepted'
    and not d.done and d:expected().zone == 'cou')
check('étape double : la même lame deux fois ne suffit pas', d:feed({side=1, kind='slash'}, 3.0) == 'pending'
    and d:feed({side=1, kind='slash'}, 3.3) == 'pending' and not d.done)
local k = Combo.new(F.decapitation, 0)
k:feed({side=1, kind='slash'}, 1); k:feed({side=2, kind='slash'}, 1.5); k:feed({side=1, kind='thrust'}, 2.0)
check('fenêtre de 0,6 s dépassée : attente remise à zéro', k:feed({side=2, kind='thrust'}, 2.65) == 'pending')
local m = Combo.new(F.decapitation, 0)
m:feed({side=1, kind='slash'}, 1); m:feed({side=2, kind='slash'}, 1.5); m:feed({side=1, kind='thrust'}, 2.0)
m:keep(1)
check("lame plantée gardée : l'autre lame compte même 2 s après", m:feed({side=2, kind='thrust'}, 4.0) == 'accepted')
local n = Combo.new(F.decapitation, 0)
n:feed({side=1, kind='slash'}, 1); n:feed({side=2, kind='slash'}, 1.5); n:feed({side=1, kind='thrust'}, 2.0)
n:keep(1); n:drop(1)
check("lame ressortie : l'attente tombe, l'autre lame repart seule", n:feed({side=2, kind='thrust'}, 2.2) == 'pending')
check('l\'ancien enchaînement unique a disparu', Combo.LEGACY == nil and Combo.SEQUENCE_01 == nil)

local e = Combo.new(F.demembrement, 0)
local base = {playerDrift=0, bladesOut=true, menu=false, targetDead=false, playerDown=false}
check('inactivité de 8 s annule', e:check(base, 7.9) == nil and e:check(base, 8.01) == 'idle')
local g = Combo.new(F.demembrement, 0)
g:feed({side=2, kind='thrust'}, 5.0)
check('un coup accepté relance le délai d\'inactivité', g:check(base, 12.9) == nil and g:check(base, 13.01) == 'idle')

local f = Combo.new(F.demembrement, 0)
local far = {playerDrift=1.6, bladesOut=true}
check('éloignement bref toléré', f:check(far, 1.0) == nil and f:check(far, 1.39) == nil)
check('éloignement de 0,4 s annule', f:check(far, 1.41) == 'range')
local h = Combo.new(F.demembrement, 0)
h:check(far, 1.0); h:check({playerDrift=1.0, bladesOut=true}, 1.2)
check('revenir sous 1,5 m remet le chronomètre à zéro', h:check(far, 1.3) == nil and h:check(far, 1.65) == nil)
check('recul de la cible seul n\'annule pas', Combo.new(F.demembrement, 0):check({playerDrift=0.3, bladesOut=true}, 1) == nil)
check('lame rangée annule', Combo.new(F.demembrement, 0):check({playerDrift=0, bladesOut=false}, 1) == 'blade')
check('menu, cible morte, V à terre', Combo.new(F.demembrement,0):check({bladesOut=true, playerDrift=0, menu=true},1) == 'menu'
    and Combo.new(F.demembrement,0):check({bladesOut=true, playerDrift=0, targetDead=true},1) == 'target'
    and Combo.new(F.demembrement,0):check({bladesOut=true, playerDrift=0, playerDown=true},1) == 'player')
check('un combo terminé ne s\'annule plus', c:check({playerDrift=5, bladesOut=false}, 100) == nil)


local Cues = dofile(path .. '/finisher_cues.lua')
local function near(a, b) return math.abs(a - b) < 1e-4 end
local origin, right = {x=0, y=0, z=0}, {x=1, y=0, z=0}
local function planar(p) return math.sqrt(p.x^2 + p.y^2) end
local p = Cues.place(origin, right, {x=0, y=1.2, z=1.25}, 0)
-- Essai casque du 2 décembre : à 30 cm devant le buste, le repère arrêtait la lame avant le corps.
check('cible à 1,2 m : repère sur le corps, plafonné à 1,1 m', near(planar(p), 1.1) and near(p.z, 1.25))
check('cible à 0,85 m : repère à 0,75 m, 10 cm devant le buste',
    near(planar(Cues.place(origin, right, {x=0, y=0.85, z=1.3}, 0)), 0.75))
check('cible à 3 m : repère plafonné à 1,1 m', near(planar(Cues.place(origin, right, {x=0, y=3, z=1.3}, 0)), 1.1))
check('cible à 0,7 m : repère à 0,6 m au moins', near(planar(Cues.place(origin, right, {x=0, y=0.7, z=1.3}, 0)), 0.6))
local l, r, c = Cues.place(origin, right, {x=0, y=1.2, z=1.25}, 1), Cues.place(origin, right, {x=0, y=1.2, z=1.25}, 2), p
check('lame gauche : décalage de 0,15 m à gauche', near(l.x, -0.15) and near(l.y, 1.1))
check('lame droite : décalage de 0,15 m à droite', near(r.x, 0.15) and near(r.y, 1.1))
check('deux lames : aucun décalage', near(c.x, 0) and near(c.y, 1.1))
check('le repère suit la direction de la cible', near(Cues.place({x=1, y=1, z=0}, {x=0, y=-1, z=0}, {x=2.2, y=1, z=1.2}, 0).x, 2.1))


local function parts(specs)
    local found = {}
    for _, spec in ipairs(specs) do found[spec.part] = (found[spec.part] or 0) + 1 end
    return found
end
local function first(specs, part)
    for _, spec in ipairs(specs) do if spec.part == part then return spec end end
end
-- Pictogrammes dynamiques V3 (style Arkham Shadow, Choix C) : 7 frames par geste via SetTexturePart.
local thrust = Cues.layout('thrust', 2, 0)
check('estoc droit : première frame dynamique de la lame droite, seule', #thrust == 1 and thrust[1].part == 'thrust_right_0'
    and thrust[1].tint == 'strike' and thrust[1].x == 0 and thrust[1].y == 0 and thrust[1].tier == 0)
check('estoc gauche : frame dynamique gauche', #Cues.layout('thrust', 1, 0) == 1
    and Cues.layout('thrust', 1, 0)[1].part == 'thrust_left_0')
local slash = Cues.layout('slash', 1, 0)
check('taille gauche : première frame dynamique du croissant gauche', #slash == 1 and slash[1].part == 'slash_left_0')
check('taille droite : première frame dynamique du croissant droit', Cues.layout('slash', 2, 0)[1].part == 'slash_right_0')
check('animation cyclique sur 7 frames sans saut', Cues.frameIndex(0) == 0 and Cues.frameIndex(.10) == 1
    and Cues.frameIndex(.36) == 4 and Cues.frameIndex(.62) == 6 and Cues.frameIndex(.63) == 0)
check('taille gauche avance bien de frame en frame', Cues.layout('slash', 1, .20)[1].part == 'slash_left_2'
    and Cues.layout('slash', 1, .37)[1].part == 'slash_left_4')
check("état du repère : genre de l'étape, ou geste des deux lames", Cues.state({side=0, kind='slash'}) == 'slash_both'
    and Cues.state({side=2, kind='thrust'}) == 'thrust' and Cues.state({side=0, kind='thrust'}) == 'thrust_both'
    and Cues.state({side=0, kind='outward'}) == 'outward' and Cues.state({side=0, kind='up'}) == 'up')
local both = Cues.layout('thrust_both', 0, 0)
check('estoc des deux lames : deux lames animées, sans losange', #both == 1
    and both[1].part == 'thrust_both_0' and not parts(both).kill)
local final = Cues.layout('thrust_both', 0, .36, true, .9)
check('étape finale : losange rouge en plus et réactivité palier 2',
    parts(final).kill == 1 and first(final, 'kill').tint == 'final' and final[1].part == 'thrust_both_4' and final[1].tier == 2)
check("écarter : animation d'écartement", #Cues.layout('outward', 0, .18) == 1
    and parts(Cues.layout('outward', 0, .18)).spread_2 == 1)
check('taille croisée : ciseaux animés au cou (variante C)', #Cues.layout('slash_both', 0, .28) == 1
    and parts(Cues.layout('slash_both', 0, .28)).scissors_3 == 1)
check('arracher : animation verticale montante', #Cues.layout('up', 0, .36) == 1
    and parts(Cues.layout('up', 0, .36)).rip_4 == 1)
check('paliers réactifs quantifiés en 3 niveaux', Cues.engageTier(0) == 0 and Cues.engageTier(.34) == 0
    and Cues.engageTier(.4) == 1 and Cues.engageTier(.8) == 2)
local old = {blade_left = true, blade_right = true, arc_left = true, arc_right = true, crossed = true}
local listedOnce = #Cues.PARTS == 4 + 8 * (Cues.FRAMES + 1)
local seen = {}
for _, part in ipairs(Cues.PARTS) do
    if old[part] or seen[part] then listedOnce = false end
    seen[part] = true
end
check("l'atlas compte 4 pièces d'état + 8 gestes x (7 frames + alias) sans doublon", listedOnce)
check('zones : cou au-dessus du buste, ventre en dessous', Cues.ZONE.cou > 0 and Cues.ZONE.torse == 0 and Cues.ZONE.ventre < 0)
local listed = {}
for _, part in ipairs(Cues.PARTS) do listed[part] = (listed[part] or 0) + 1 end
for _, state in ipairs({'ready', 'thrust', 'slash', 'thrust_both', 'slash_both', 'outward', 'up', 'confirm', 'wrong'}) do
    for fi = 0, Cues.FRAMES - 1 do
        for part, n in pairs(parts(Cues.layout(state, 1, fi * (Cues.CYCLE / Cues.FRAMES), true))) do
            check("pièce de l'atlas prévue pour " .. state .. ' : ' .. part, (listed[part] or 0) >= n)
        end
    end
end
local burst1, burst2 = first(Cues.layout('confirm', 0, .2), 'burst'), first(Cues.layout('confirm', 0, .8), 'burst')
check('validation : éclat fixe sans recalcul par image', burst1 and burst2 and burst1.size == burst2.size
    and burst1.alpha == burst2.alpha and burst1.tint == 'confirm')
local wrong1, wrong2 = first(Cues.layout('wrong', 1, .1), 'cross'), first(Cues.layout('wrong', 1, .5), 'cross')
check('erreur : croix rouge fixe sans recalcul par image', wrong1 and wrong2 and wrong1.tint == 'wrong'
    and wrong1.x == 0 and wrong2.x == 0 and wrong1.alpha == wrong2.alpha)
local ready = Cues.layout('ready', 0, 0)
check('cible repérée : anneau discret seul', #ready == 1 and ready[1].part == 'ring' and ready[1].alpha <= .5)
local pulse1, pulse2 = Cues.layout('thrust', 2, 0)[1], Cues.layout('thrust', 2, .3)[1]
-- La taille reste fixe : seule la vignette UV (SetTexturePart) change pendant la boucle d'animation.
check("la taille du repère reste constante pendant l'animation (zéro recalcul layout)", pulse1.size == pulse2.size
    and pulse1.x == pulse2.x and pulse1.y == pulse2.y and pulse1.part ~= pulse2.part)
Vector2, inkMargin, HDRColor = {new=function(v) return v end}, {new=function(v) return v end}, {new=function(v) return v end}
CName = {new=function(v) return v end}
local function widget(part)
    local w = {calls=0, layoutCalls=0, uvCalls=0, part=part}
    for _, name in ipairs({'SetSize', 'SetMargin'}) do
        w[name] = function(self) self.calls = self.calls+1; self.layoutCalls = self.layoutCalls+1 end
    end
    w.SetTintColor = function(self, c) self.calls = self.calls+1; self.tint = c end
    w.SetOpacity = function(self, a) self.calls = self.calls+1; self.opacity = a end
    w.SetTexturePart = function(self, p) self.calls = self.calls+1; self.uvCalls = self.uvCalls+1; self.part = p end
    w.SetVisible = function(self, value) self.calls = self.calls+1; self.shown = value end
    return w
end
local card = {scale=1, images={
    {widget=widget('ring'), state={part='ring', shown=false}},
    {widget=widget('kill'), state={part='kill', shown=false}},
}}
local strike = {.37, .96, 1}
check('un premier repère règle son image principale', Cues.apply(card, Cues.layout('thrust', 2, 0, false, 0), strike, .7) > 0)
check('dans la même frame de 90 ms, aucun réglage ne repart au moteur',
    Cues.apply(card, Cues.layout('thrust', 2, .03, false, 0), strike, .7) == 0)
local layoutBefore = card.images[1].widget.layoutCalls
local uvBefore = card.images[1].widget.uvCalls
check('à la frame suivante (90 ms plus tard), seul SetTexturePart repart : zéro appel layout',
    Cues.apply(card, Cues.layout('thrust', 2, .10, false, 0), strike, .7) == 1
    and card.images[1].widget.layoutCalls == layoutBefore
    and card.images[1].widget.uvCalls == uvBefore + 1
    and card.images[1].widget.part == 'thrust_right_1')
local r0, o0 = card.images[1].widget.tint.Red, card.images[1].widget.opacity
Cues.apply(card, Cues.layout('thrust', 2, .10, false, .85), strike, .7)
check('quand la lame approche (palier 2), la teinte s’éclaircit et l’opacité monte sans toucher au layout',
    card.images[1].widget.tint.Red > r0 and card.images[1].widget.opacity > o0
    and card.images[1].widget.layoutCalls == layoutBefore)
Cues.apply(card, Cues.layout('slash_both', 0, .28, true, 0), strike, .7)
check('étape finale affiche le losange rouge dans le 2e slot', card.images[2].widget.shown == true
    and card.images[2].widget.part == 'kill')
Cues.apply(card, Cues.layout('ready', 0, 0), strike, .7)
check('hors étape finale, le 2e slot est masqué', card.images[2].widget.shown == false
    and card.images[1].widget.part == 'ring')

-- Essai casque du 2 décembre : aucune fin ne projette le corps.
check('no ending pushes the body', F.decapitation.ending.impulse == nil and F.demembrement.ending.impulse == nil
    and F.clouage.ending.impulse == nil)

-- Combo libre (essai casque du 10 décembre 2026) : aucun schéma, chaque coup fait son effet.
do
    check('libre : la fin attend six coups par défaut', Combo.MIN_HITS == 6 and Combo.new(Combo.FREE, 0).minHits == 6
        and Combo.new(Combo.FREE, 0, 3).minHits == 3)
    local long = Combo.new(Combo.FREE, 0)
    for i = 1, 5 do long:feed({side=i % 2 + 1, kind='slash', zone='torse'}, i) end
    check("libre : après cinq coups, la taille au cou n'achève pas encore", long:feed({side=2, kind='slash', zone='cou'}, 6) == 'accepted'
        and not long.done and long.hits == 6)
    check('libre : après six coups, la taille au cou décapite', long:feed({side=1, kind='slash', zone='cou'}, 7) == 'final'
        and long.ending == 'decapitation')
    local early2 = Combo.new(Combo.FREE, 0)
    early2:feed({side=1, kind='thrust'}, 1); early2:plant(1); early2:feed({side=2, kind='thrust'}, 1); early2:plant(2)
    check('libre : deux lames plantées avant six coups ne proposent pas encore la fin', early2:expected().side == 3)
    -- Les règles qui suivent sont éprouvées avec la fin ouverte après deux coups (réglage minimal du menu).
    for _, minimum in ipairs({2, 6, 9}) do
        local regular = Combo.new(Combo.FREE, 0, minimum)
        for hit = 1, minimum + 1 do
            assert(regular:feed({kind='slash',zone='ventre',side=1},hit) == 'accepted')
        end
        check('un combo de tailles a une fin sans décapitation au seuil + 2',
            regular:feed({side=2,kind='slash',zone='ventre'},minimum+2) == 'final'
            and regular.done and regular.ending == 'impact' and regular.hits == minimum+2)
        check('aucune recoupe imposée à la fin par impact',
            #Combo.FINISHERS.impact.ending.sever == 0 and regular:feed({side=2,kind='slash'},minimum+3) == 'wrong')
    end
    local paired = Combo.new(Combo.FREE, 0, 2)
    for n=1,2 do paired:feed({side=n,kind='thrust'},n); paired:plant(n) end
    check('une nouvelle taille réelle quand les deux lames sont plantées peut aussi conclure',
        paired:feed({side=1,kind='slash',contact=true},3) == 'accepted'
        and paired:feed({side=2,kind='thrust',contact=true},4) == 'final' and paired.ending == 'impact')
    local targeted = Combo.new(Combo.FREE, 0)
    targeted:feed({side=1,kind='slash',zone='torse',body=true},1)
    check('une entaille centrale ne consomme aucun bras',targeted.effect == 'cut' and not next(targeted.cut))
    targeted:feed({side=1,kind='slash',zone='torse',part='LEFT_ARM'},2)
    check('le côté anatomique prime sur la manette',targeted.effect == 'sever' and targeted.cut.LEFT_ARM)
    targeted:feed({side=2,kind='slash',zone='torse',part='LEFT_ARM'},3)
    check('changer de main ne recoupe pas le même membre',targeted.effect == 'cut')
    local unified = Combo.new(Combo.FREE, 0)
    unified:feed({side=2,kind='slash',zone='torse'},1)
    check('un coup sans part enregistre le nom canonique du bras tranché', unified.effect == 'sever' and unified.cut.LEFT_ARM)
    unified:feed({side=2,kind='slash',zone='torse',part='LEFT_ARM'},2)
    check('un coup ultérieur sur le même bras ne tente pas de le recouper', unified.effect == 'cut')
    local c = Combo.new(Combo.FREE, 0, 2)
    check("libre : n'importe quelle lame ouvre", c:expected().side == 3 and Combo.allows(c:expected(), 1)
        and Combo.allows(c:expected(), 2))
    check('libre : la gauche taille au buste et tranche son bras', c:feed({side=1, kind='slash', zone='torse'}, 1) == 'accepted'
        and c.effect == 'sever')
    check('libre : la même lame trop vite est ignorée sans croix', c:feed({side=1, kind='slash', zone='torse'}, 1.05) == 'ignored')
    check('libre : la même lame retaille sans retrancher', c:feed({side=1, kind='slash', zone='torse'}, 1.5) == 'accepted'
        and c.effect == 'cut')
    check('libre : une taille au ventre entaille', Combo.new(Combo.FREE, 0):feed({side=2, kind='slash', zone='ventre'}, 1) == 'accepted')
    local early = Combo.new(Combo.FREE, 0, 2)
    early:feed({side=2, kind='thrust', zone='torse'}, 1)
    check("libre : une taille au cou avant deux coups n'achève pas", early:feed({side=1, kind='slash', zone='cou'}, 1.2) == 'accepted'
        and not early.done)
    check('libre : après deux coups, la taille au cou décapite', c:feed({side=2, kind='slash', zone='cou'}, 2) == 'final'
        and c.done and c.ending == 'decapitation')
    local k = Combo.new(Combo.FREE, 0, 2)
    k:feed({side=1, kind='thrust', zone='ventre'}, 1); k:plant(1)
    k:feed({side=2, kind='thrust', zone='ventre'}, 1.1); k:plant(2)
    check('libre : deux lames plantées proposent la fin', k:expected().kind == 'finish' and Combo.finishes(k:expected(), 'outward')
        and Combo.finishes(k:expected(), 'up') and not Combo.finishes(k:expected(), 'thrust'))
    check("libre : écarter une lame attend l'autre", k:feed({side=1, kind='outward'}, 1.5) == 'pending')
    check("libre : un autre geste de l'autre lame ne finit pas", k:feed({side=2, kind='up'}, 1.6) == 'pending' and not k.done)
    check('libre : arracher les deux lames ouvre le ventre', k:feed({side=1, kind='up'}, 1.7) == 'final' and k.ending == 'demembrement')
    local o = Combo.new(Combo.FREE, 0, 2)
    o:feed({side=1, kind='thrust'}, 1); o:plant(1); o:feed({side=2, kind='thrust'}, 1); o:plant(2)
    o:feed({side=2, kind='outward'}, 1.5)
    check('libre : écarter les deux lames arrache les bras', o:feed({side=1, kind='outward'}, 1.6) == 'final' and o.ending == 'clouage')
    o = Combo.new(Combo.FREE, 0, 2)
    o:feed({side=1, kind='thrust'}, 1); o:plant(1); o:feed({side=2, kind='thrust'}, 1); o:plant(2); o:drop(2)
    check('libre : une lame ressortie retire la fin proposée', o:expected().side == 3)
    check("libre : la fin par défaut d'un ennemi tombé ne tranche rien", #Combo.FREE.ending.sever == 0)
end

print(string.format('Mantis finisher: %d checks passed', count))
