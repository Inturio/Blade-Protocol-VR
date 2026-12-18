param(
    [Parameter(Mandatory)] [string] $WolvenKit,
    [Parameter(Mandatory)] [string] $SourceEffects,
    [Parameter(Mandatory)] [string] $BaseAssets,
    [Parameter(Mandatory)] [string] $Work
)
$ErrorActionPreference = 'Stop'
$workspace = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$build = (Resolve-Path -LiteralPath (Join-Path $workspace 'build')).Path
$Work = [IO.Path]::GetFullPath($Work)
if (!$Work.StartsWith($build + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
    (Test-Path -LiteralPath $Work)) { throw 'Choisir un nouveau répertoire sous build.' }
$WolvenKit = (Resolve-Path -LiteralPath $WolvenKit).Path
if ((Get-FileHash -LiteralPath $WolvenKit).Hash -ne 'D7BA3CE3FCD479DCC3E608627E549007879FAE307587B973D7A0A2ACD2C5267B') {
    throw 'Empreinte de WolvenKit CLI 10.0.0-beta.1 inattendue.'
}
$archiveName = 'PhysicalCombatOverhaulVRMantisAssets'
$archive = "$archiveName.archive"
$xl = "$archive.xl"
$manifest = '.pco-mantis-assets.json'
$source = (Resolve-Path -LiteralPath $BaseAssets).Path
$meta = Get-Content -Raw -LiteralPath (Join-Path $source $manifest) | ConvertFrom-Json
if ($meta.package -cne $archiveName -or $meta.schema -ne 1) { throw 'Manifeste ArchiveXL inattendu.' }
foreach ($file in $archive, $xl) {
    if ((Get-FileHash -LiteralPath (Join-Path $source $file)).Hash -ne $meta.sha256.PSObject.Properties[$file].Value) {
        throw "Empreinte invalide pour $file"
    }
}
function Run-WolvenKit {
    & $WolvenKit @args
    if ($LASTEXITCODE -ne 0) { throw "Échec WolvenKit $args" }
}
function Read-Decal($jsonPath) {
    $data = Get-Content -Raw -LiteralPath $jsonPath | ConvertFrom-Json
    $decals = @($data.Data.RootChunk.events | ForEach-Object Data | Where-Object '$type' -eq 'effectTrackItemDecal')
    if ($decals.Count -ne 1 -or $decals[0].decalRenderMode -ne 'DRM_AllStatic' -or
        $decals[0].randomRotation -ne 0 -or $decals[0].additionalRotation -ne 0) {
        throw "Décal mural source inattendu dans $jsonPath"
    }
    return @{document=$data; decal=$decals[0]}
}

$payload = Join-Path $Work $archiveName
$out = Join-Path $Work 'dist'
$verify = Join-Path $Work 'verify'
$json = Join-Path $Work 'json'
$null = New-Item -ItemType Directory -Force -Path $payload, $out, $verify, $json
Run-WolvenKit unbundle (Join-Path $source $archive) -o $payload
$expected = @{}
$original = Get-ChildItem -LiteralPath $payload -Recurse -File
if ($original.Count -lt 4) { throw 'Ressources Mantis existantes manquantes.' }
foreach ($item in $original) {
    $relative = $item.FullName.Substring($payload.Length+1)
    if ($relative -notmatch '^pco_vr[\\/]mantis[\\/]scratch_(concrete|metal)\.effect$') {
        $expected[$relative] = (Get-FileHash -LiteralPath $item.FullName).Hash
    }
}
$effects = Join-Path $payload 'pco_vr/mantis'
$null = New-Item -ItemType Directory -Force -Path $effects
foreach ($material in 'concrete','metal') {
    $file = "scratch_$material.effect"
    $sourceEffect = Join-Path $SourceEffects "base/fx/weapons/impacts/$material/melee/imp_${material}_decal_knife.effect.json"
    $parsed = Read-Decal $sourceEffect
    $scale = $parsed.decal.scale.Data.value
    $scale.X, $scale.Y, $scale.Z = .040, .009, .080
    $edited = Join-Path $json "$file.json"
    $parsed.document | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $edited -Encoding utf8
    Run-WolvenKit convert deserialize $edited -o $effects
}
Run-WolvenKit pack $payload -o $out
Run-WolvenKit unbundle (Join-Path $out $archive) -o $verify
foreach ($relative in $expected.Keys) {
    if ((Get-FileHash -LiteralPath (Join-Path $verify $relative)).Hash -ne $expected[$relative]) {
        throw "Ressource existante modifiée : $relative"
    }
}
foreach ($material in 'concrete','metal') {
    $file = "scratch_$material.effect"
    Run-WolvenKit convert serialize (Join-Path $verify "pco_vr/mantis/$file") -o $verify
    $decal = (Read-Decal (Join-Path $verify "$file.json")).decal
    $scale = $decal.scale.Data.value
    if ([Math]::Abs($scale.X - .040) -gt .0001 -or [Math]::Abs($scale.Y - .009) -gt .0001 -or
        [Math]::Abs($scale.Z - .080) -gt .0001 -or $decal.material.DepotPath.'$value' -notmatch "_${material}_mat_katana\.mi$") {
        throw "Décal repaqueté invalide : $file"
    }
}
Copy-Item -LiteralPath (Join-Path $source $xl) -Destination (Join-Path $out $xl)
$meta.sha256.PSObject.Properties[$archive].Value = (Get-FileHash -LiteralPath (Join-Path $out $archive)).Hash
$meta | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $out $manifest) -Encoding utf8
Write-Output "Archive vérifiée : $out"
