# CI helper: stages the pinned Chiaki (PS5 Remote Play) and moonlight-common-c
# source trees outside the Veyra repo, applies the reviewed Chiaki patches
# 0001..0005, and runs the repository's own provenance verification scripts.
# Verification is never skipped, even when restoring from CI cache.
param(
    [Parameter(Mandatory = $true)][string]$VeyraRoot,
    [Parameter(Mandatory = $true)][string]$WorkRoot,
    [string]$ManifestOut = ""
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$VeyraRoot = (Resolve-Path -LiteralPath $VeyraRoot).Path
New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null
$WorkRoot = (Resolve-Path -LiteralPath $WorkRoot).Path

$rpLockPath = Join-Path $VeyraRoot 'scripts/remoteplay/dependency-lock.json'
$mlLockPath = Join-Path $VeyraRoot 'scripts/moonlight/dependency-lock.json'
$rpLock = Get-Content -LiteralPath $rpLockPath -Raw -Encoding utf8 | ConvertFrom-Json
$mlLock = Get-Content -LiteralPath $mlLockPath -Raw -Encoding utf8 | ConvertFrom-Json

$chiakiRepo = [string]$rpLock.chiaki_repository
$chiakiCommit = [string]$rpLock.chiaki_commit
$chiakiClean = Join-Path $WorkRoot 'chiaki-clean'
$chiakiStage = Join-Path $WorkRoot 'chiaki-stage'

$moonlightRepo = [string]$mlLock.moonlight_common_c.repository
$moonlightCommit = [string]$mlLock.moonlight_common_c.commit
$moonlightDir = Join-Path $WorkRoot 'moonlight-common-c'

$chiakiPatches = @(
    '0001-chiaki-msvc-vla-compat.patch',
    '0002-chiaki-video-metadata.patch',
    '0003-chiaki-feedback-history.patch',
    '0004-chiaki-pad-proc-no.patch',
    '0005-chiaki-udp-receive-buffer.patch'
)

function Invoke-Git([string[]]$GitArgs) {
    & git -c core.autocrlf=false -c core.eol=lf -c advice.detachedHead=false @GitArgs
    if ($LASTEXITCODE -ne 0) {
        throw "git $($GitArgs -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Initialize-PinnedCheckout([string]$RepoUrl, [string]$Commit, [string]$TargetDir) {
    $needsClone = $true
    if (Test-Path -LiteralPath (Join-Path $TargetDir '.git')) {
        try {
            $head = (& git -C $TargetDir rev-parse HEAD 2>$null).Trim()
            if ($LASTEXITCODE -eq 0 -and $head -eq $Commit) {
                $needsClone = $false
            }
        } catch {
            $needsClone = $true
        }
    }
    if ($needsClone) {
        if (Test-Path -LiteralPath $TargetDir) {
            Remove-Item -LiteralPath $TargetDir -Recurse -Force
        }
        Write-Host "Cloning $RepoUrl @ $Commit -> $TargetDir"
        Invoke-Git @('init', '-q', $TargetDir)
        Invoke-Git @('-C', $TargetDir, 'config', 'core.autocrlf', 'false')
        Invoke-Git @('-C', $TargetDir, 'config', 'core.eol', 'lf')
        Invoke-Git @('-C', $TargetDir, 'remote', 'add', 'origin', $RepoUrl)
        Invoke-Git @('-C', $TargetDir, 'fetch', '-q', '--depth', '1', 'origin', $Commit)
        Invoke-Git @('-C', $TargetDir, 'checkout', '-q', 'FETCH_HEAD')
        $head = (& git -C $TargetDir rev-parse HEAD).Trim()
        if ($head -ne $Commit) {
            throw "$RepoUrl resolved to $head, expected $Commit"
        }
    } else {
        Write-Host "Reusing cached checkout $TargetDir @ $Commit"
    }
    Invoke-Git @('-C', $TargetDir, 'submodule', 'sync', '--recursive')
    Invoke-Git @('-C', $TargetDir, 'submodule', 'update', '--init', '--recursive')
}

# 1. Clean pinned Chiaki checkout + patched worktree stage
Initialize-PinnedCheckout -RepoUrl $chiakiRepo -Commit $chiakiCommit -TargetDir $chiakiClean

$stageReady = $false
if (Test-Path -LiteralPath (Join-Path $chiakiStage '.git')) {
    try {
        $stageHead = (& git -C $chiakiStage rev-parse HEAD 2>$null).Trim()
        if ($LASTEXITCODE -eq 0 -and $stageHead -eq $chiakiCommit) {
            $stageReady = $true
        }
    } catch {
        $stageReady = $false
    }
}
if (-not $stageReady) {
    if (Test-Path -LiteralPath $chiakiStage) {
        Remove-Item -LiteralPath $chiakiStage -Recurse -Force
    }
    & git -C $chiakiClean worktree prune
    Invoke-Git @('-C', $chiakiClean, 'worktree', 'add', '--detach', $chiakiStage, $chiakiCommit)
    Invoke-Git @('-C', $chiakiStage, 'config', 'core.autocrlf', 'false')
    Invoke-Git @('-C', $chiakiStage, 'config', 'core.eol', 'lf')
}
Invoke-Git @('-C', $chiakiStage, 'submodule', 'sync', '--recursive')
Invoke-Git @('-C', $chiakiStage, 'submodule', 'update', '--init', '--recursive')

foreach ($name in $chiakiPatches) {
    $patch = Join-Path $VeyraRoot "scripts/remoteplay/patches/$name"
    $savedPref = $ErrorActionPreference
    $savedNative = $PSNativeCommandUseErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $PSNativeCommandUseErrorActionPreference = $false
        & git -C $chiakiStage apply --reverse --check $patch 2>$null
        $alreadyApplied = ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $savedPref
        $PSNativeCommandUseErrorActionPreference = $savedNative
    }
    if (-not $alreadyApplied) {
        Write-Host "Applying Chiaki patch $name"
        Invoke-Git @('-C', $chiakiStage, 'apply', '--check', $patch)
        Invoke-Git @('-C', $chiakiStage, 'apply', $patch)
    }
}

$verifyChiaki = Join-Path $VeyraRoot 'scripts/remoteplay/verify-chiaki-stage.py'
& python $verifyChiaki --stage $chiakiStage --clean $chiakiClean
if ($LASTEXITCODE -ne 0) {
    throw "Chiaki stage verification failed with exit code $LASTEXITCODE"
}

# 2. Pinned moonlight-common-c checkout (with ENet and nanors submodules)
Initialize-PinnedCheckout -RepoUrl $moonlightRepo -Commit $moonlightCommit -TargetDir $moonlightDir

$verifyMoonlight = Join-Path $VeyraRoot 'scripts/moonlight/verify-moonlight-stage.py'
& python $verifyMoonlight --source $moonlightDir --lock $mlLockPath
if ($LASTEXITCODE -ne 0) {
    throw "Moonlight stage verification failed with exit code $LASTEXITCODE"
}

if ($ManifestOut) {
    $manifest = [ordered]@{
        chiaki = [ordered]@{
            repository = $chiakiRepo
            commit     = $chiakiCommit
            patches    = $chiakiPatches
            cleanDir   = $chiakiClean
            stageDir   = $chiakiStage
        }
        moonlight = [ordered]@{
            repository = $moonlightRepo
            commit     = $moonlightCommit
            sourceDir  = $moonlightDir
        }
    }
    $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ManifestOut -Encoding utf8
}

if ($env:GITHUB_ENV) {
    "CHIAKI_CLEAN_DIR=$chiakiClean" >> $env:GITHUB_ENV
    "CHIAKI_STAGE_DIR=$chiakiStage" >> $env:GITHUB_ENV
    "MOONLIGHT_SOURCE_DIR=$moonlightDir" >> $env:GITHUB_ENV
}
Write-Host "Streaming dependencies staged and verified."
