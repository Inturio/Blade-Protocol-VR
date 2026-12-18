"""Generate the optional Codeware localization provider from the CET menu catalogue."""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'PhysicalCombatOverhaulVRMantis'
LUA = ROOT / 'red4ext/plugins/cyberpunkvrport/lua' / MODULE / 'settings_ui.lua'
REDS = ROOT / 'r6/scripts' / MODULE
SECTIONS = ['blades', 'movement', 'finishers', 'hud']
OPTIONS = ['physx', 'hybridEnabled', 'parryEnabled', 'bulletDeflect', 'openSensitivity', 'closeSensitivity',
           'dynamicBlades', 'bladeAmplitude', 'bladeResponse', 'chargedLeap', 'climbSlideSpeed',
           'climbBackflip', 'enabled', 'comboHits', 'comboSlow', 'resistance', 'indicators']
KEYS = SECTIONS + [key+suffix for key in OPTIONS for suffix in ('', '-help')]
IF = '@if(ModuleExists("Codeware") && ModuleExists("ModSettingsModule"))'


def generate():
    data = LUA.read_text(encoding='utf-8')
    locales = dict(re.findall(r"\['([a-z-]+)'\] = \[\[\n(.*?)\n\]\]", data, re.S))
    for alias, original in re.findall(r"rows\['([a-z-]+)'\] = rows\['([a-z-]+)'\]", data):
        locales[alias] = locales[original]
    if len(locales) != 19 or 'en-us' not in locales:
        raise ValueError('Expected 19 game locales')
    keys = set(re.findall(r'"BPVR-([^"]+)"', (REDS/'settings.reds').read_text(encoding='utf-8')))
    if set(KEYS) != keys:
        raise ValueError(keys.symmetric_difference(KEYS))
    lines = ['// Généré par tools/Build-MantisLocales.py depuis settings_ui.lua.',
             'module BladeProtocol.Localization', IF, 'import Codeware.Localization.*', '', IF,
             'public class Provider extends ModLocalizationProvider {',
             '  public func GetFallback() -> CName { return n"en-us"; }',
             '  public func GetPackage(language: CName) -> ref<ModLocalizationPackage> {',
             '    switch language {']
    for lang in locales:
        lines.append(f'      case n"{lang}": return new Texts{lang.replace("-", "")}();')
    lines.extend(['      default: return null;', '    }', '  }', '}'])
    for lang, block in locales.items():
        rows = [line.split('|') for line in block.splitlines()]
        if list(map(len, rows)) != [4]+[2]*len(OPTIONS)+[9, 6]:
            raise ValueError(f'Bad catalogue layout for {lang}')
        values = [word for row in rows for word in row]
        if any(not v or '"' in v or '\\' in v for v in values):
            raise ValueError(lang)
        lines.extend(['', IF, 'public class Texts'+lang.replace('-', '')+' extends ModLocalizationPackage {',
                      '  protected func DefineTexts() -> Void {'])
        lines.extend(f'    this.Text("BPVR-{key}", "{value}");' for key, value in zip(KEYS, values))
        lines.extend(['  }', '}'])
    return '\n'.join(lines)+'\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    output = REDS / 'localization.reds'
    result = generate()
    if parser.parse_args().check:
        if result != output.read_text(encoding='utf-8'):
            raise SystemExit('Outdated localization.reds')
    else:
        output.write_text(result, encoding='utf-8', newline='\n')
    print(f'19 locales, {len(KEYS)} game strings per locale')
