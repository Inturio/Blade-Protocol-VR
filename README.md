# Blade Protocol VR | Physical Combat Overhaul VR

**Inturio · Development revision 28 · 0.9.21 · Cyberpunk 2077 GOG 2.51**

Open-source combat mod for [Cyberpunk VR Port](https://github.com/dariulone/cyberpunk-vr-port). This is the experimental branch developed beyond Mantis Overhaul 1.5.1. The reference port was 0.3.0. In-headset validation of R28 is pending.

## Where to start

[init.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/init.lua) connects the CET update loop, input routing, weapon state and native calls. The Lua folder follows the historical source tree. Its runtime host for this revision is external CET. Most code comments are in French.

| System | Entry points and behavior |
| --- | --- |
| Hand placement | [blade_hand.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/blade_hand.lua) learns weapon slot transforms from wrist bones. [free_grip.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/free_grip.lua) computes contact along the handle or curved blade. [climb_ik.hpp](native/mantis/climb_ik.hpp) solves the support arm. Lua uses sides 1 and 2, native code uses 0 and 1. |
| Drop and transfer | [katana_drop.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/katana_drop.lua) and [planted_blade.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/planted_blade.lua) handle release, the temporary copy during a weapon swap, pickup with either hand and return to the equipped entity. [port_bridge.cpp](native/mantis/port_bridge.cpp) distinguishes the carrying hand from the configured weapon hand. |
| Contact and resistance | [katana_penetration.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/katana_penetration.lua), [physx_blade_math.hpp](native/mantis/physx_blade_math.hpp) and [physx_probe.cpp](native/mantis/physx_probe.cpp) handle contact, axial motion, extraction and wall pins. [wall_struggle.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/wall_struggle.lua) models the victim resisting the pin. |
| Knife | [katana.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/katana.lua) contains the trigger-driven reversal and visual attachment logic. [body_lean.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/body_lean.lua) handles the free hand and rear approach. [world_combat.reds](r6/scripts/PhysicalCombatOverhaulVRMantis/world_combat.reds) handles detection, damage reservations and repeated abdominal strikes. |
| Blood and heat | [blade_blood.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/blade_blood.lua) separates wetness from the visible stain. [blade_wipe.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/blade_wipe.lua) checks the contact face and sliding distance against the opposite upper arm or either thigh. [blade_heat.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/blade_heat.lua) controls friction heating and cooling. |
| Mantis | [blade_input.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/blade_input.lua), [hybrid_visual.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/hybrid_visual.lua), [traversal.hpp](native/mantis/traversal.hpp) and [parry.lua](red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis/parry.lua) cover deployment, hybrid arms, traversal and defensive gestures. |

## Integration with 0.3.1 and later

Review each system independently before enabling it alongside the native Rust implementation. Both implementations can constrain the same wrist, own a penetration event, consume the same grip or trigger, or write the same katana visual mask. In particular, check Pounce against the knife reversal and Act of Mercy against repeated withdrawals. Compare the behavior when switching to a pistol with a blade still lodged, then returning with the opposite hand.

## Build and verification

This repository contains source code, tests, ArchiveXL descriptors and asset generators. Game assets, compiled archives, DLLs, SDKs, raw motion exports and generated animation headers are excluded. The code alone is insufficient to install the mod.

### Lua

Run from the repository root in PowerShell with Lua 5.1.5 on PATH.

~~~powershell
$module = 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
Get-ChildItem tests/mantis*.lua | ForEach-Object {
    & lua $_.FullName $module
    if ($LASTEXITCODE) { throw $_.Name }
}
~~~

### Native plugin

Use Windows x64, MSVC with C++20, CMake 3.24 or newer, Python 3 and [maximegmd/RED4ext.SDK](https://github.com/maximegmd/RED4ext.SDK/tree/bbfb4d09a8255da54909c3d8c544e34e5901bc6b) with submodules. CMake verifies two critical SDK header hashes.

Generate the two headers from your own local WolvenKit GLB exports. Use a Mantis animation export containing `melee_equip` and `melee_unequip`, plus three victim exports containing `finisher_mantis_blades_01`. The port checkout must provide `include/Anim/MantisDeployment.hpp`. Set the environment variables below to the corresponding absolute paths.

~~~powershell
$tracks = "$PWD/build/tracks"
python tools/build_mantis_tracks.py --gltf "$env:MANTIS_GLB" --port-source "$env:PORT_SOURCE" --output "$tracks/Anim/PcoMantisTracks.generated.hpp"
python tools/build_mantis_victim_tracks.py --ma "$env:VICTIM_MA" --mb "$env:VICTIM_MB" --wa "$env:VICTIM_WA" --output "$tracks/Anim/PcoVictimTracks.generated.hpp"
cmake -S native/mantis -B build/native -A x64 "-DRED4EXT_SDK=$env:RED4EXT_SDK" "-DMANTIS_TRACK_DIR=$tracks"
cmake --build build/native --config Release
ctest --test-dir build/native -C Release --output-on-failure
~~~

Five native tests are built by default. The other two require additional CMake arguments. Set `MANTIS_RIG_FIXTURE` to an upstream tree containing the 766-joint Mantis fixture, and set `MANTIS_TEST_PORT` and `MANTIS_TEST_MINHOOK` to an offline copy of the reference port DLL and a MinHook checkout respectively. Keep the DLL copy outside the game.

The exported source tree passed 24 Lua suites and all seven native tests with local prerequisites, including previously generated animation headers. This does not establish compatibility with port 0.3.1.5.

### Assets and attribution

[tools](tools) contains the local generators. Some require intermediate game exports, NumPy, Pillow and WolvenKit CLI 10.0.0-beta.1. The knife generator checks the input archive hash. The archive inputs are intentionally external.

## Contributing

Issues and pull requests are welcome. For gameplay changes, please include the game and VR port versions, the gesture you tested, and what you observed. If you have only run automated tests, mention which ones.

## License

Blade Protocol VR is available under the [MIT License](LICENSE). Copyright (c) 2026 Inturio.

See [third-party notices](THIRD_PARTY_NOTICES.md) for the original Cyberpunk VR Port copyright and MIT license.
