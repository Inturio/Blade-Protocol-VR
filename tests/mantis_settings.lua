local UI = dofile(assert(arg[1]) .. '/settings_ui.lua')
local lang, count = 'fr-fr', 0
local function check(value) assert(value); count = count+1 end
local f = {combosAvailable=true, hybridAvailable=true, hybrid={}, backflipAvailable=true,
    enabled=true, parryEnabled=true, bulletDeflectEnabled=true, combatIndicators=true, physxReady=true, dynamicBlades=true}
Game = {GetSettingsSystem=function()
    return {GetVar=function(_, path, key)
        assert(path == '/language' and key == 'OnScreen')
        return {GetValue=function() return {value=lang} end}
    end}
end}
local tab, calls = {subcategories={}}, 0
local function add(_, label, desc)
    calls = calls+1
    return {label=label,desc=desc}
end
local ns = {
    data={pcoMantisVR=tab},
    addTab=function(_, name) assert(name == 'Blade Protocol VR – Mantis Overhaul') end,
    addSubcategory=function(path,name) tab.subcategories[path:match('[^/]+$')]={label=name} end,
    addSwitch=add, addRangeInt=add,
}
UI.register(f,ns)
check(calls==16 and not f.nsWidgets.chargedLeap and f.nsWidgets.indicators.label=='Repères de cible')
local shown
local function field(label, value) shown[label]=true; return value,false end
ImGui = {Begin=function(name) assert(name==UI.title); return true end, End=function() end,
    Text=function(label) shown[label]=true end, CollapsingHeader=function() return true end,
    Checkbox=field, SliderInt=field, Combo=field}
for locale in ('en-us fr-fr de-de es-es es-mx pt-br pl-pl ru-ru ua-ua tr-tr it-it cz-cz hu-hu jp-jp kr-kr zh-cn zh-tw th-th ar-ar'):gmatch('%S+') do
    lang, shown = locale, {}
    UI.refresh(f)
    UI.draw(f)
    check(f.uiLang==lang and #f.uiText==54 and calls==16)
    for _, widget in pairs(f.nsWidgets) do
        check(shown[widget.label] and #widget.desc>0)
    end
    check(tab.subcategories.blades.label==f.uiText[1] and shown[f.uiText[1]])
    check(not shown[f.uiText[48]])
    f.katanaDrop={}; UI.draw(f); f.katanaDrop=nil
    check(shown[f.uiText[48]])
    check(shown[f.uiText[47]] and f.uiChoices.colors[3]==f.uiText[54])
end
f.dynamicBlades,shown=false,{}
UI.draw(f)
check(shown[f.nsWidgets.dynamicBlades.label] and not shown[f.nsWidgets.bladeAmplitude.label] and not shown[f.nsWidgets.bladeResponse.label])
lang = 'xx-xx'
UI.refresh(f)
check(f.uiLang=='en-us' and f.nsWidgets.indicators.label=='Target markers')
lang = 'FR_FR'
UI.refresh(f)
check(f.uiLang=='fr-fr' and f.nsWidgets.indicators.label=='Repères de cible')
Game.GetSettingsSystem = nil
UI.refresh(f)
check(f.uiLang=='fr-fr')
local fAll = {combosAvailable=true, hybridAvailable=true, hybrid={}, backflipAvailable=true, chargedLeapAvailable=true,
    enabled=true, parryEnabled=true, bulletDeflectEnabled=true, combatIndicators=true, physxReady=true, dynamicBlades=true}
calls = 0
UI.register(fAll, ns)
check(calls==17 and fAll.nsWidgets.chargedLeap ~= nil)
print('Mantis settings: '..count..' checks passed')
