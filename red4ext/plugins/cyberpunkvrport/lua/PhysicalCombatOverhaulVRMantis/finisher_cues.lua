-- Repères Kiroshi dynamiques (style Arkham Shadow) du coup de grâce Mantis.
-- `place`, `frameIndex`, `engageTier` et `layout` sont purs ; l'affichage n'accède au jeu qu'à l'appel.
local Cues = {}

-- GAP : le repère se pose sur le corps (essai casque : à 0,30 m, il arrêtait la lame avant le corps).
Cues.NEAR, Cues.FAR, Cues.GAP, Cues.SIDE = 0.6, 1.1, 0.10, 0.15

-- Point d'ancrage du repère : sur l'axe joueur → buste, à hauteur du buste,
-- décalé vers la lame attendue (1 = gauche, 2 = droite, 0 = aucune).
function Cues.place(player, right, chest, side)
    local dx, dy = chest.x - player.x, chest.y - player.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance < 1e-6 then return {x=chest.x, y=chest.y, z=chest.z} end
    local depth = math.min(Cues.FAR, math.max(Cues.NEAR, distance - Cues.GAP))
    local shift = side == 1 and -Cues.SIDE or side == 2 and Cues.SIDE or 0
    return {
        x = player.x + dx / distance * depth + right.x * shift,
        y = player.y + dy / distance * depth + right.y * shift,
        z = chest.z,
    }
end

-- Décalage vertical du repère depuis le buste (m), selon la zone visée par l'étape.
Cues.ZONE = {cou = .32, torse = 0, ventre = -.30}

-- Animation holographique Kiroshi : 7 frames par geste, cycle 0,63 s (~11 Hz via SetTexturePart,
-- sans aucune modification de taille ni de marge InkUI pendant la boucle).
Cues.FRAMES = 7
Cues.CYCLE = 0.63

function Cues.frameIndex(phase)
    local p = (phase or 0) % Cues.CYCLE
    if p < 0 then p = p + Cues.CYCLE end
    return math.min(Cues.FRAMES - 1, math.floor(p / Cues.CYCLE * Cues.FRAMES))
end

-- Réactivité quantifiée en 3 paliers (0 = loin, 1 = approche, 2 = lame dans la zone / armée)
-- pour limiter les appels SetOpacity / SetTintColor à 2 transitions par coup.
function Cues.engageTier(engage)
    local v = engage or 0
    if v >= .72 then return 2 end
    if v >= .35 then return 1 end
    return 0
end

-- État du repère d'une étape : son geste ; pour deux lames, écarter, arracher ou le geste suivi de '_both'.
function Cues.state(step)
    if step.kind == 'finish' then return 'outward' end  -- fin libre : l'écartement en exemple
    if step.side ~= 0 or step.kind == 'outward' or step.kind == 'up' then return step.kind end
    return step.kind .. '_both'
end

local BOTH = {thrust_both = true, slash_both = true, outward = true, up = true}
local GLYPH = {thrust_both = 'thrust_both', slash_both = 'scissors', outward = 'spread', up = 'rip'}
local ANIMATED = {'thrust_left', 'thrust_right', 'slash_left', 'slash_right', 'thrust_both', 'scissors', 'spread', 'rip'}
Cues.GLYPH_SIZE = 130

-- Mise en page d'un repère (pure). Coordonnées en unités du repère, centrées sur l'anneau.
-- Chaque élément : pièce de l'atlas, position, taille, teinte ('strike', 'final', 'wrong', 'confirm'), opacité, palier réactif.
-- `final` ajoute le losange rouge du dernier geste.
function Cues.layout(state, side, phase, final, engage)
    local specs = {}
    local function add(part, x, y, size, tint, alpha, tier)
        specs[#specs+1] = {part=part, x=x, y=y, size=size, tint=tint, alpha=alpha or 1, tier=tier or 0}
    end
    local frame = Cues.frameIndex(phase)
    local tier = Cues.engageTier(engage)
    if state == 'ready' then
        add('ring', 0, 0, 70, 'strike', .45, 0)
    elseif state == 'thrust' or state == 'slash' then
        local base = state .. (side == 1 and '_left' or '_right')
        add(base .. '_' .. frame, 0, 0, Cues.GLYPH_SIZE, 'strike', 1, tier)
    elseif BOTH[state] then
        add(GLYPH[state] .. '_' .. frame, 0, 0, Cues.GLYPH_SIZE, 'strike', 1, tier)
    elseif state == 'confirm' then
        add('burst', 0, 0, 125, 'confirm', 1, 0)
    elseif state == 'wrong' then
        add('cross', 0, 0, 96, 'wrong', 1, 0)
    end
    if final and (BOTH[state] or state == 'thrust' or state == 'slash') then add('kill', 0, -78, 36, 'final', 1, 0) end
    return specs
end

Cues.ATLAS = 'pco_mantis_ui\\finisher_cues.inkatlas'
Cues.PARTS = {'ring', 'burst', 'cross', 'kill'}
for _, base in ipairs(ANIMATED) do
    Cues.PARTS[#Cues.PARTS+1] = base
    for f = 0, Cues.FRAMES - 1 do
        Cues.PARTS[#Cues.PARTS+1] = base .. '_' .. f
    end
end
Cues.SLOTS = 2 -- PCOMantisCue1 (geste/état dynamique) + PCOMantisCue2 (losange final optionnel)
Cues.TINTS = {
    strike = {.99, .91, .28}, final = {1, .23, .23}, wrong = {1, .23, .23}, confirm = {1, 1, 1},
}
-- Couleurs proposées pour les coups (réglage du panneau Mantis VR).
Cues.PRESETS = {
    {name='Jaune Kiroshi', rgb={.99, .91, .28}}, {name='Cyan', rgb={.37, .96, 1}}, {name='Blanc', rgb={1, 1, 1}},
}

-- Construit le repère : un canevas et deux images réutilisées par changement d'UV (SetTexturePart).
function Cues.build(window, scale)
    local canvas = inkCanvas.new()
    canvas:SetName(CName.new('PCOMantisFinisherCue'))
    canvas:SetAnchor(inkEAnchor.TopLeft)
    canvas:SetAnchorPoint(Vector2.new({X=0, Y=0}))
    canvas:SetSize(Vector2.new({X=320 * scale, Y=160 * scale}))
    canvas:SetVisible(false)
    canvas:Reparent(window)
    local card = {canvas=canvas, window=window, scale=scale, images={}, shown=false}
    local atlas = ResRef.FromName(Cues.ATLAS)
    for i = 1, Cues.SLOTS do
        local image = inkImage.new()
        image:SetName(CName.new('PCOMantisCue' .. i))
        image:SetAnchor(inkEAnchor.TopLeft)
        image:SetAnchorPoint(Vector2.new({X=.5, Y=.5}))
        image:SetAtlasResource(atlas)
        image:SetTexturePart(CName.new(i == 1 and 'ring' or 'kill'))
        image:SetVisible(false)
        image:Reparent(canvas)
        card.images[i] = {widget=image, state={part=i == 1 and 'ring' or 'kill', shown=false}}
    end
    return card
end

local TIER_MIX = {[0] = 0, [1] = .16, [2] = .36}
local TIER_BOOST = {[0] = 0, [1] = .12, [2] = .26}

-- Applique une mise en page : couleur, opacité et réactivité (paliers quantifiés).
-- Pendant l'animation d'un geste, seuls les changements d'UV (SetTexturePart à ~11 Hz) partent au moteur :
-- zéro appel SetSize / SetMargin. Rend le nombre de réglages envoyés.
function Cues.apply(card, specs, strikeRgb, opacity)
    local calls = 0
    for i = 1, #card.images do
        local image = card.images[i]
        local state = image.state or {}
        image.state = state
        local spec = specs[i]
        local w = image.widget
        if spec then
            local s = card.scale
            local size, left, top = spec.size * s, (160 + spec.x) * s, (80 + spec.y) * s
            local baseRgb = spec.tint == 'strike' and strikeRgb or Cues.TINTS[spec.tint]
            local tier = spec.tint == 'strike' and (spec.tier or 0) or 0
            local mix = TIER_MIX[tier] or 0
            local r = baseRgb[1] + (1 - baseRgb[1]) * mix
            local g = baseRgb[2] + (1 - baseRgb[2]) * mix
            local b = baseRgb[3] + (1 - baseRgb[3]) * mix
            local alpha = math.max(0, math.min(1, spec.alpha * opacity + (TIER_BOOST[tier] or 0)))
            if state.part ~= spec.part then
                state.part, calls = spec.part, calls + 1
                image.part = spec.part
                w:SetTexturePart(CName and CName.new(spec.part) or spec.part)
            end
            if state.size ~= size then
                state.size, calls = size, calls + 1
                w:SetSize(Vector2.new({X=size, Y=size}))
            end
            if state.left ~= left or state.top ~= top then
                state.left, state.top, calls = left, top, calls + 1
                w:SetMargin(inkMargin.new({left=left, top=top, right=0, bottom=0}))
            end
            if state.r ~= r or state.g ~= g or state.b ~= b then
                state.r, state.g, state.b, calls = r, g, b, calls + 1
                w:SetTintColor(HDRColor.new({Red=r, Green=g, Blue=b, Alpha=1}))
            end
            if state.alpha ~= alpha then
                state.alpha, calls = alpha, calls + 1
                w:SetOpacity(alpha)
            end
            if state.shown ~= true then
                state.shown, calls = true, calls + 1
                w:SetVisible(true)
            end
        elseif state.shown ~= false then
            state.shown, calls = false, calls + 1
            w:SetVisible(false)
        end
    end
    return calls
end

return Cues
