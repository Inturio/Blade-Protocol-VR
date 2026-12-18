-- Règles des coups de grâce Mantis interactifs. Module pur : aucune dépendance au jeu.
-- Côtés : 1 = gauche, 2 = droite, 0 = les deux lames. Pour une étape à deux lames, `kind` est le geste
-- attendu de chaque lame : 'thrust' (estoc), 'slash' (taille), 'outward' (écarter), 'up' (arracher).
local Combo = {}
Combo.__index = Combo

Combo.TOO_FAST = 0.25
Combo.FINAL_WINDOW = 0.60   -- en casque, les deux lames arrivent rarement à moins de 0,2 s
Combo.IDLE = 8.0
Combo.DRIFT = 1.5
Combo.DRIFT_TIME = 0.4

-- Les trois coups de grâce de la conception du 2 décembre 2026. Zones : 'cou', 'torse', 'ventre'.
-- Effets : 'pin' (la lame reste dedans), 'cut' (entaille), 'sever' (membre tranché), 'final'.
Combo.FINISHERS = {
    impact = {name='impact', ending={sever={}, stagger=true}, steps={}},
    clouage = {name='clouage', ending={sever={'LEFT_ARM', 'RIGHT_ARM'}, stagger=false}, steps={
        {side=2, kind='thrust', zone='torse', effect='pin'}, {side=1, kind='thrust', zone='torse', effect='pin'},
        {side=0, kind='outward', zone='torse', effect='final'}}},
    decapitation = {name='decapitation', ending={sever={'HEAD'}, stagger=true}, steps={
        {side=1, kind='slash', zone='torse', effect='cut'}, {side=2, kind='slash', zone='torse', effect='cut'},
        {side=0, kind='thrust', zone='ventre', effect='pin'}, {side=0, kind='slash', zone='cou', effect='final'}}},
    demembrement = {name='demembrement', ending={sever={}, stagger=true, gore='belly'}, steps={
        {side=2, kind='thrust', zone='ventre', effect='pin'}, {side=1, kind='thrust', zone='ventre', effect='pin'},
        {side=2, kind='slash', zone='torse', effect='sever'}, {side=1, kind='slash', zone='torse', effect='sever'},
        {side=0, kind='thrust', zone='ventre', effect='pin'}, {side=0, kind='up', zone='ventre', effect='final'}}},
}

-- Combo libre (essai casque du 10 décembre 2026 : le schéma imposé par les pictogrammes bridait le joueur).
-- Côté 3 = l'une ou l'autre lame. Chaque coup fait son effet sur-le-champ : un estoc plante la lame, une taille au
-- buste ou au cou tranche le bras de ce côté, une taille au ventre entaille. Après MIN_HITS coups, le joueur finit
-- quand il veut : les deux lames plantées, il les écarte (bras arrachés) ou les arrache vers le haut (ventre ouvert) ;
-- ou il taille le cou (tête). La fin dépend de ce qu'il a fait.
-- Essai casque du 10 décembre (21 h 34) : à 2, la fin s'ouvrait au troisième geste et la cible mourait en 1,5 s.
-- Réglable dans le menu (« Coups avant la fin »).
Combo.MIN_HITS = 6
Combo.FREE_TOO_FAST = 0.16  -- par lame
Combo.FREE = {name='libre', free=true, steps={}, ending={sever={}, stagger=true}}
local OPEN = {side=3, free=true}
local FINISH = {side=0, kind='finish', zone='ventre', effect='final', free=true}

-- Vrai si l'étape laisse frapper cette lame. Une fin libre accepte l'écartement comme l'arrachage.
function Combo.allows(step, side)
    return step.side == 0 or step.side == 3 or step.side == side
end

function Combo.finishes(step, kind)
    if step.kind == 'finish' then return kind == 'outward' or kind == 'up' end
    return kind == step.kind
end

-- Contexte : un mur derrière l'ennemi impose le clouage ; sinon les deux autres alternent.
function Combo.select(wall, lastOpen)
    if wall then return 'clouage' end
    return lastOpen == 'demembrement' and 'decapitation' or 'demembrement'
end

function Combo.new(finisher, now, minHits)
    return setmetatable({finisher=finisher, steps=finisher.steps, index=1, done=false, lastAccepted=nil,
        lastProgress=now, pending=nil, driftSince=nil, free=finisher.free == true, hits=0, inside={}, cut={},
        lastSide={}, effect=nil, ending=nil, minHits=math.max(1, math.floor(minHits or Combo.MIN_HITS))}, Combo)
end

function Combo:expected()
    if not self.free then return self.steps[self.index] end
    if self.inside[1] and self.inside[2] and self.hits >= self.minHits then return FINISH end
    return OPEN
end

-- Combo libre : une lame entre dans la chair ou en ressort.
function Combo:plant(side)
    self.inside[side] = true
end

local function freeFeed(self, hit, now)
    local last = self.lastSide[hit.side]
    if last and now - last < Combo.FREE_TOO_FAST then return 'ignored' end
    if self:expected() == FINISH and not (hit.contact and (hit.kind == 'slash' or hit.kind == 'thrust')) then
        if hit.kind ~= 'outward' and hit.kind ~= 'up' then return 'ignored' end
        local pending = self.pending
        if pending and pending.side ~= hit.side and pending.kind == hit.kind
            and (pending.kept or now - pending.at <= Combo.FINAL_WINDOW) then
            self.pending, self.done, self.effect = nil, true, 'final'
            self.ending = hit.kind == 'outward' and 'clouage' or 'demembrement'
            self.lastAccepted, self.lastProgress = now, now
            return 'final'
        end
        self.pending, self.effect = {side=hit.side, kind=hit.kind, at=now}, 'final'
        return 'pending'
    end
    if hit.kind ~= 'thrust' and hit.kind ~= 'slash' then return 'ignored' end
    self.lastSide[hit.side], self.lastAccepted, self.lastProgress = now, now, now
    if hit.kind == 'slash' and hit.zone == 'cou' and self.hits >= self.minHits then
        self.done, self.effect, self.ending = true, 'final', 'decapitation'
        return 'final'
    end
    self.hits = self.hits + 1
    self.index = self.hits + 1
    -- Deux contacts après le signal laissent le temps de choisir une finition.
    -- Une suite de coups ordinaires aboutit aussi, sans imposer une coupe.
    if self.hits >= self.minHits + 2 then
        self.done, self.effect, self.ending = true, 'final', 'impact'
        return 'final'
    end
    if hit.kind == 'thrust' then
        self.effect = 'pin'
    elseif hit.part or hit.zone == 'jambe' or hit.body then
        self.effect = hit.part and not self.cut[hit.part] and 'sever' or 'cut'
        if hit.part then self.cut[hit.part] = true end
    elseif hit.zone ~= 'ventre' then
        local part = hit.side == 2 and 'LEFT_ARM' or 'RIGHT_ARM'
        if not self.cut[part] then
            self.cut[part], self.effect = true, 'sever'
        else
            self.effect = 'cut'
        end
    else
        self.effect = 'cut'
    end
    return 'accepted'
end

function Combo:accept(now)
    self.lastAccepted, self.lastProgress = now, now
    if self.index == #self.steps then
        self.done = true
    else
        self.index = self.index + 1
    end
end

function Combo:feed(hit, now)
    if self.done then return 'wrong' end
    if self.free then return freeFeed(self, hit, now) end
    self.effect = self:expected().effect
    if self.lastAccepted and now - self.lastAccepted < Combo.TOO_FAST then return 'too_fast' end
    local step = self:expected()
    if step.side == 0 then
        -- Deux lames différentes, chacune par le geste attendu, à moins de FINAL_WINDOW. Un autre geste est
        -- ignoré en silence : les premières images d'un écartement ne doivent pas afficher d'erreur.
        if hit.kind ~= step.kind then return 'ignored' end
        local pending = self.pending
        if pending and pending.side ~= hit.side and (pending.kept or now - pending.at <= Combo.FINAL_WINDOW) then
            self.pending = nil
            self:accept(now)
            return self.done and 'final' or 'accepted'
        end
        self.pending = {side=hit.side, at=now}
        return 'pending'
    end
    if hit.side ~= step.side or hit.kind ~= step.kind then return 'wrong' end
    self:accept(now)
    return self.done and 'final' or 'accepted'
end

-- Une lame plantée d'une étape à deux lames garde sa place tant qu'elle reste dans la chair : l'autre lame
-- peut la rejoindre plus tard. Ressortie, elle perd sa place.
function Combo:keep(side)
    if self.pending and self.pending.side == side then self.pending.kept = true end
end

function Combo:drop(side)
    self.inside[side] = nil
    if self.pending and self.pending.side == side then self.pending = nil end
end

function Combo:check(ctx, now)
    if self.done then return nil end
    if ctx.menu then return 'menu' end
    if ctx.targetDead then return 'target' end
    if ctx.playerDown then return 'player' end
    if not ctx.bladesOut then return 'blade' end
    if (ctx.playerDrift or 0) > Combo.DRIFT then
        self.driftSince = self.driftSince or now
        if now - self.driftSince >= Combo.DRIFT_TIME then return 'range' end
    else
        self.driftSince = nil
    end
    if now - self.lastProgress > Combo.IDLE then return 'idle' end
    return nil
end

return Combo
