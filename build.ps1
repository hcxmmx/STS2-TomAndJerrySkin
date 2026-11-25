param(
    [Parameter(Mandatory = $true)]
    [string]$GameDir,
    [Parameter(Mandatory = $true)]
    [string]$Godot,
    [string]$AssetRoot = '',
    [switch]$NoPrune
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$godotProject = Join-Path $repoRoot 'Godot'
$outDir = Join-Path $repoRoot 'dist\Hcxmmx_TomAndJerry_Skin'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

if ($AssetRoot -and (Test-Path -LiteralPath $AssetRoot)) {
    foreach ($sub in @('FencerJerry\Assets', 'FencerTom\Assets', 'Shared\LoadingShowcase', 'Shared\UI', 'images')) {
        $src = Join-Path $AssetRoot $sub
        $dst = Join-Path $godotProject $sub
        if (Test-Path -LiteralPath $src) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        }
    }
}

Write-Host '[1/3] Building C# mod DLL...'
& dotnet build (Join-Path $repoRoot 'Hcxmmx_TomAndJerry_Skin.csproj') -c Release -p:Sts2Dir="$GameDir" -p:NuGetAudit=false --nologo
if ($LASTEXITCODE -ne 0) { throw 'C# build failed.' }

$builtDll = Join-Path $repoRoot '.godot\mono\temp\bin\Release\Hcxmmx_TomAndJerry_Skin.dll'
if (-not (Test-Path -LiteralPath $builtDll)) {
    $builtDll = Get-ChildItem -Path (Join-Path $repoRoot 'bin\Release') -Filter 'Hcxmmx_TomAndJerry_Skin.dll' -Recurse | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $builtDll -or -not (Test-Path -LiteralPath $builtDll)) {
    throw 'Built Hcxmmx_TomAndJerry_Skin.dll not found.'
}

Write-Host '[2/3] Importing UI overrides & packing Godot runtime PCK...'
$overrideImagesSrc = Join-Path $godotProject 'images'
if (-not (Test-Path -LiteralPath $overrideImagesSrc)) {
    throw "Missing local assets under $godotProject (pass -AssetRoot pointing to your local Godot assets folder)."
}

$overrideImportProj = Join-Path $repoRoot 'build-local\OverrideImport'
$overrideImagesDst = Join-Path $overrideImportProj 'images'
New-Item -ItemType Directory -Path $overrideImportProj -Force | Out-Null
$overrideGodotProjFile = Join-Path $overrideImportProj 'project.godot'
if (-not (Test-Path -LiteralPath $overrideGodotProjFile)) {
    @('config_version=5', '', '[application]', 'config/name="OverrideImport"') | Set-Content -LiteralPath $overrideGodotProjFile -Encoding UTF8
}
if (Test-Path -LiteralPath $overrideImagesDst) {
    Remove-Item -LiteralPath $overrideImagesDst -Recurse -Force
}
Copy-Item -LiteralPath $overrideImagesSrc -Destination $overrideImagesDst -Recurse -Force
& $Godot --headless --path $overrideImportProj --editor --import --quit
if ($LASTEXITCODE -ne 0) { throw 'Godot override import failed.' }

if (-not $NoPrune) {
    & python (Join-Path $repoRoot 'tools\prune_pack_manifest.py')
    if ($LASTEXITCODE -ne 0) { throw 'Pack manifest pruning failed.' }
}

& $Godot --headless --path $godotProject --script res://PackMod.gd
if ($LASTEXITCODE -ne 0) { throw 'Mod PCK build failed.' }

Write-Host '[3/3] Assembling dist\Hcxmmx_TomAndJerry_Skin...'
Copy-Item -LiteralPath $builtDll -Destination (Join-Path $outDir 'Hcxmmx_TomAndJerry_Skin.dll') -Force
Copy-Item -LiteralPath (Join-Path $repoRoot 'Hcxmmx_TomAndJerry_Skin.json') -Destination (Join-Path $outDir 'Hcxmmx_TomAndJerry_Skin.json') -Force
Write-Host "BUILD_COMPLETE -> $outDir"
