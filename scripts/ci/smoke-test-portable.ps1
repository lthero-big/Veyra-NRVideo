[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$StageDir,
    [string]$QtRootDir = '',
    [string]$WorkRoot = 'C:\smoke',
    [int]$ExitAfterMs = 2500,
    [int]$TimeoutMs = 30000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedStage = [System.IO.Path]::GetFullPath($StageDir)
$exePath = Join-Path $resolvedStage 'veyra_qml_ui.exe'
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw "Staged executable not found: $exePath"
}

$qtConfPath = Join-Path $resolvedStage 'qt.conf'
if (-not (Test-Path -LiteralPath $qtConfPath -PathType Leaf)) {
    throw "Staged qt.conf not found: $qtConfPath"
}

Write-Host '=== Portable Package Smoke Test Suite ==='
Write-Host "StageDir : $resolvedStage"
Write-Host "QtRootDir: $QtRootDir"
Write-Host "WorkRoot : $WorkRoot"
Write-Host '--- qt.conf ---'
Get-Content -LiteralPath $qtConfPath | Write-Host

# Inspect embedded Qt6Core.dll path metadata for diagnostic traceability.
$qtCorePath = Join-Path $resolvedStage 'Qt6Core.dll'
if (Test-Path -LiteralPath $qtCorePath -PathType Leaf) {
    $rawAscii = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($qtCorePath))
    foreach ($tag in 'qt_prfxpath=', 'qt_plugpath=', 'qt_qml2path=', 'qt_qmlpath=') {
        $idx = $rawAscii.IndexOf($tag, [System.StringComparison]::Ordinal)
        if ($idx -ge 0) {
            $end = $rawAscii.IndexOf([char]0, $idx)
            if ($end -gt $idx) {
                Write-Host "Qt6Core.dll embedded: $($rawAscii.Substring($idx, [Math]::Min($end - $idx, 200)))"
            }
        }
    }
}

if (Test-Path -LiteralPath $WorkRoot) {
    Remove-Item -LiteralPath $WorkRoot -Recurse -Force
}
[void][System.IO.Directory]::CreateDirectory($WorkRoot)

function Format-CommandLineArgs {
    param([string[]]$ArgList)
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($a in $ArgList) {
        if ($a -match '[\s"]') {
            [void]$parts.Add('"' + $a.Replace('"', '\"') + '"')
        }
        else {
            [void]$parts.Add($a)
        }
    }
    return ($parts -join ' ')
}

function Write-Utf8File {
    param(
        [string]$Root,
        [string]$RelativePath,
        [string]$Content
    )
    $full = Join-Path $Root $RelativePath
    $parent = [System.IO.Path]::GetDirectoryName($full)
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::WriteAllText($full, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-VeyraSmokeCase {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$PackageDir,
        [Parameter(Mandatory = $true)][string]$DataDir,
        [Parameter(Mandatory = $true)][string]$LogFile,
        [string[]]$ExtraArgs = @(),
        [string[]]$RequiredPatterns = @(),
        [int]$CaseExitAfterMs = $ExitAfterMs,
        [switch]$DebugPlugins
    )

    Write-Host ''
    Write-Host "=== [SMOKE] $Name ==="
    $pkgExe = Join-Path $PackageDir 'veyra_qml_ui.exe'
    $logDir = [System.IO.Path]::GetDirectoryName($LogFile)
    if (-not [string]::IsNullOrWhiteSpace($logDir)) {
        [void][System.IO.Directory]::CreateDirectory($logDir)
    }
    [void][System.IO.Directory]::CreateDirectory($DataDir)

    $allArgs = New-Object System.Collections.Generic.List[string]
    [void]$allArgs.Add('--data-dir')
    [void]$allArgs.Add($DataDir)
    foreach ($arg in $ExtraArgs) {
        [void]$allArgs.Add($arg)
    }
    [void]$allArgs.Add('--exit-after')
    [void]$allArgs.Add([string]$CaseExitAfterMs)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $pkgExe
    $psi.WorkingDirectory = $PackageDir
    $psi.Arguments = Format-CommandLineArgs -ArgList $allArgs.ToArray()
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $false

    # Strip build/Qt/vcpkg environment variables and restrict PATH strictly to Windows system
    # directories so the portable package is validated as fully self-contained like on a user PC.
    foreach ($key in @($psi.Environment.Keys)) {
        if ($key -match '^(?i)(QT_|QML|Qt6_DIR|VEYRA_|VCPKG|PKG_CONFIG|CHIAKI_|MOONLIGHT_|DOVI_)') {
            [void]$psi.Environment.Remove($key)
        }
    }
    $psi.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\Wbem"
    $psi.Environment['VEYRA_LOG_FILE'] = $LogFile
    if ($DebugPlugins) {
        $psi.Environment['QT_DEBUG_PLUGINS'] = '1'
    }

    Write-Host "Launching: $pkgExe $($psi.Arguments)"
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()

    $exited = $proc.WaitForExit($TimeoutMs)
    if (-not $exited) {
        try { $proc.Kill($true) } catch {}
        $proc.WaitForExit(5000) | Out-Null
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $exitCode = if ($exited) { $proc.ExitCode } else { -1 }

    $logText = ''
    if (Test-Path -LiteralPath $LogFile -PathType Leaf) {
        $logText = Get-Content -LiteralPath $LogFile -Raw -Encoding utf8
    }

    $dumps = @(Get-ChildItem -LiteralPath $logDir -Filter '*.dmp' -File -ErrorAction SilentlyContinue)
    $failureMarker = Join-Path $logDir 'veyra-last-failure.txt'
    $hasFailureMarker = Test-Path -LiteralPath $failureMarker -PathType Leaf

    $failures = New-Object System.Collections.Generic.List[string]
    if (-not $exited) {
        [void]$failures.Add("Process timed out after $TimeoutMs ms and was killed.")
    }
    if ($exitCode -ne 0) {
        [void]$failures.Add("Unexpected exit code: $exitCode (hex: 0x$($exitCode.ToString('X8')))")
    }
    if ([string]::IsNullOrWhiteSpace($logText)) {
        [void]$failures.Add("Log file is missing or empty: $LogFile")
    }
    if ($dumps.Count -gt 0) {
        [void]$failures.Add("Crash minidump(s) created: $(($dumps | ForEach-Object Name) -join ', ')")
    }
    if ($hasFailureMarker) {
        $markerText = Get-Content -LiteralPath $failureMarker -Raw -ErrorAction SilentlyContinue
        [void]$failures.Add("Crash marker veyra-last-failure.txt created: $markerText")
    }

    if (-not [string]::IsNullOrWhiteSpace($logText)) {
        $mustHave = @('Veyra QML session started', 'exit-after elapsed: closing the window') + $RequiredPatterns
        foreach ($pattern in $mustHave) {
            if ($logText -notmatch $pattern) {
                [void]$failures.Add("Missing expected log pattern: $pattern")
            }
        }

        $forbidden = @(
            'no root object',
            'root object is not a window',
            'unhandled exception',
            'minidump written',
            '\bTypeError\b',
            '\bReferenceError\b',
            '\bSyntaxError\b',
            'is not a type',
            'module "[^"]+" is not installed',
            'Binding loop detected',
            'Cannot load.*Ps5Kbm',
            'Unable to assign.*Ps5Kbm',
            '\[ERROR\] \[qml\]'
        )
        foreach ($bad in $forbidden) {
            if ($logText -match $bad) {
                $badLines = @($logText -split "`r?`n" | Where-Object { $_ -match $bad } | Select-Object -First 5)
                [void]$failures.Add("Forbidden log pattern matched ($bad): $($badLines -join ' | ')")
            }
        }

        if ($DebugPlugins) {
            $normPkg = ($PackageDir -replace '\\', '/').TrimEnd('/')
            $qwindowsLoadedFromStage = ($logText -replace '\\', '/') -match ([regex]::Escape("$normPkg/platforms/qwindows.dll"))
            if (-not $qwindowsLoadedFromStage) {
                [void]$failures.Add("QT_DEBUG_PLUGINS did not confirm platforms/qwindows.dll loaded from staged package ($normPkg/platforms/qwindows.dll)")
            }
            if (-not [string]::IsNullOrWhiteSpace($QtRootDir)) {
                $normQt = ($QtRootDir -replace '\\', '/').TrimEnd('/')
                $leakedLines = @(($logText -split "`r?`n") | Where-Object { ($_ -replace '\\', '/') -match [regex]::Escape($normQt) } | Select-Object -First 5)
                if ($leakedLines.Count -gt 0) {
                    [void]$failures.Add("Staged app referenced build-machine QtRootDir ($normQt): $($leakedLines -join ' | ')")
                }
            }
        }
    }

    Write-Host "ExitCode=$exitCode LogBytes=$([Text.Encoding]::UTF8.GetByteCount($logText))"
    if (-not [string]::IsNullOrWhiteSpace($stdout)) { Write-Host "--- stdout ---`n$stdout" }
    if (-not [string]::IsNullOrWhiteSpace($stderr)) { Write-Host "--- stderr ---`n$stderr" }

    if ($failures.Count -gt 0) {
        Write-Host "--- FULL veyra-qml.log ($Name) ---"
        if (-not [string]::IsNullOrWhiteSpace($logText)) {
            Write-Host $logText
        }
        else {
            Write-Host '(log file missing or empty)'
        }
        Write-Host '--- END veyra-qml.log ---'
        throw "Smoke test '$Name' FAILED:`n - $($failures -join "`n - ")"
    }

    if ($DebugPlugins) {
        Write-Host "--- Plugin resolution summary ($Name) ---"
        ($logText -split "`r?`n") | Where-Object { $_ -match 'qwindows\.dll|loaded library|Veyra QML session|exit-after' } | Select-Object -First 30 | Write-Host
    }
    else {
        Write-Host "--- veyra-qml.log ($Name) ---"
        Write-Host $logText
        Write-Host '--- END veyra-qml.log ---'
    }
    Write-Host "[PASS] $Name"
}

# 1. Base startup smoke test (default home page + DuskIntro + clean exit-after)
Invoke-VeyraSmokeCase `
    -Name 'base-startup' `
    -PackageDir $resolvedStage `
    -DataDir (Join-Path $WorkRoot 'data-base') `
    -LogFile (Join-Path $WorkRoot 'logs-base\veyra-qml.log')

# 1b. Plugin isolation smoke test (QT_DEBUG_PLUGINS=1 proves qt.conf resolves qwindows.dll inside $StageDir)
Invoke-VeyraSmokeCase `
    -Name 'qt-plugin-isolation' `
    -PackageDir $resolvedStage `
    -DataDir (Join-Path $WorkRoot 'data-plugins') `
    -LogFile (Join-Path $WorkRoot 'logs-plugins\veyra-qml.log') `
    -CaseExitAfterMs 1500 `
    -DebugPlugins

# 2. PS5 dialog smoke test (--dialog ps5)
Invoke-VeyraSmokeCase `
    -Name 'dialog-ps5' `
    -PackageDir $resolvedStage `
    -DataDir (Join-Path $WorkRoot 'data-ps5') `
    -LogFile (Join-Path $WorkRoot 'logs-ps5\veyra-qml.log') `
    -ExtraArgs @('--dialog', 'ps5') `
    -RequiredPatterns @('open ps5')

# 3. PS5 Stepless KBM tuning dialog smoke test (--dialog ps5-kbm)
Invoke-VeyraSmokeCase `
    -Name 'dialog-ps5-kbm' `
    -PackageDir $resolvedStage `
    -DataDir (Join-Path $WorkRoot 'data-ps5-kbm') `
    -LogFile (Join-Path $WorkRoot 'logs-ps5-kbm\veyra-qml.log') `
    -ExtraArgs @('--dialog', 'ps5-kbm') `
    -RequiredPatterns @('open ps5-kbm')

# 4. Simulated merge of official Veyra runtime/ + runtime_local/ + manifests + startup smoke test
Write-Host ''
Write-Host '=== [SMOKE] Preparing merged official runtime copy ==='
$mergedPkg = Join-Path $WorkRoot 'merged-pkg'
$mockOfficial = Join-Path $WorkRoot 'mock-official'
Copy-Item -LiteralPath $resolvedStage -Destination $mergedPkg -Recurse -Force

$mockManifest = @'
{
  "schema": 2,
  "package": "2.2.1",
  "enforcedAtRuntime": false,
  "files": [
    {
      "name": "nvngx_dlssnr.dll",
      "path": "runtime/experimental/nr-ampere/nvngx_dlssnr.dll",
      "fileVersion": "310.7.0.0",
      "authenticode": "Valid",
      "experimental": true
    },
    {
      "name": "nvngx_dlss.dll",
      "path": "runtime/experimental/nvngx_dlss.dll",
      "fileVersion": "310.7.0.0",
      "authenticode": "Valid",
      "experimental": false
    }
  ]
}
'@
$mockNgxConfig = '{"ngxProjectId":"00000000-0000-0000-0000-000000000000","engineVersion":"1.0"}'

# Decoy files in mock official folder that MUST NOT overwrite target files
Write-Utf8File -Root $mockOfficial -RelativePath 'qt.conf' -Content '[Paths] DECOY MUST NOT OVERWRITE'
Write-Utf8File -Root $mockOfficial -RelativePath 'veyra_qml_ui.exe' -Content 'DECOY-EXE'
Write-Utf8File -Root $mockOfficial -RelativePath 'Qt6Core.dll' -Content 'DECOY-QT6CORE'

# Realistic official runtime layout (NVIDIA + FidelityFX + XeSS + RIFE + Beauty + configs/manifests)
Write-Utf8File -Root $mockOfficial -RelativePath 'release-runtime-manifest.json' -Content $mockManifest
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\release-runtime-manifest.json' -Content $mockManifest
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\config\ngx-local.json' -Content $mockNgxConfig
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nvngx_dlssnr.dll' -Content 'MOCK-NR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nr-ampere\nvngx_dlssnr.dll' -Content 'MOCK-NR-AMPERE'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nvngx_dlss.dll' -Content 'MOCK-DLSS'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nvngx_vsr.dll' -Content 'MOCK-VSR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nvngx_dlssg.dll' -Content 'MOCK-DLSSG'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\experimental\nvngx_truehdr.dll' -Content 'MOCK-TRUEHDR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\NVVideoEffects.dll' -Content 'MOCK-NVVFX'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\NVCVImage.dll' -Content 'MOCK-NVCV'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\nvngxruntime.dll' -Content 'MOCK-NVNGXRT'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\cudart64_12.dll' -Content 'MOCK-CUDART12'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\nvVFXVideoFrameGeneration.dll' -Content 'MOCK-VFG'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\nvVFXVideoSuperRes.dll' -Content 'MOCK-VFX-SR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\nvidia-vfg\nvngx_vsr.dll' -Content 'MOCK-VFX-VSR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\rife\onnxruntime.dll' -Content 'MOCK-ORT'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\rife\DirectML.dll' -Content 'MOCK-DML'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\rife\rife_v4.26.onnx' -Content 'MOCK-RIFE-MODEL'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\models\face_detection_yunet_2023mar.onnx' -Content 'MOCK-YUNET'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime\models\face_landmark.tflite' -Content 'MOCK-LANDMARK'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_loader_dx12.dll' -Content 'MOCK-FFX-LOADER'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_upscaler_dx12.dll' -Content 'MOCK-FFX-SR'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_framegeneration_dx12.dll' -Content 'MOCK-FFX-FG'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime_local\intel\experimental\libxess_fg.dll' -Content 'MOCK-XESS-FG'
Write-Utf8File -Root $mockOfficial -RelativePath 'runtime_local\intel\experimental\libxell.dll' -Content 'MOCK-XELL'
Write-Utf8File -Root $mockOfficial -RelativePath 'media\startup-music-notice.txt' -Content 'MOCK-MEDIA-NOTICE'
Write-Utf8File -Root $mockOfficial -RelativePath 'vfg-runtime-manifest.json' -Content '{"schema":1}'
Write-Utf8File -Root $mockOfficial -RelativePath 'GPU-PACKAGE.txt' -Content 'Veyra 2.2.1 / NVIDIA'

$beforeQtConfHash = (Get-FileHash -LiteralPath (Join-Path $mergedPkg 'qt.conf') -Algorithm SHA256).Hash
$beforeExeHash = (Get-FileHash -LiteralPath (Join-Path $mergedPkg 'veyra_qml_ui.exe') -Algorithm SHA256).Hash

$winPsExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $winPsExe -PathType Leaf)) { $winPsExe = 'powershell.exe' }
& $winPsExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $mergedPkg 'merge-official-runtimes.ps1') `
    -OfficialDir $mockOfficial -NonInteractive
if ($LASTEXITCODE -ne 0) {
    throw "merge-official-runtimes.ps1 failed during smoke setup with exit code $LASTEXITCODE"
}

$afterQtConfHash = (Get-FileHash -LiteralPath (Join-Path $mergedPkg 'qt.conf') -Algorithm SHA256).Hash
$afterExeHash = (Get-FileHash -LiteralPath (Join-Path $mergedPkg 'veyra_qml_ui.exe') -Algorithm SHA256).Hash
if ($beforeQtConfHash -ne $afterQtConfHash) { throw 'merge-official-runtimes.ps1 modified protected qt.conf!' }
if ($beforeExeHash -ne $afterExeHash) { throw 'merge-official-runtimes.ps1 modified protected veyra_qml_ui.exe!' }

Invoke-VeyraSmokeCase `
    -Name 'merged-official-runtimes-startup' `
    -PackageDir $mergedPkg `
    -DataDir (Join-Path $WorkRoot 'data-merged') `
    -LogFile (Join-Path $WorkRoot 'logs-merged\veyra-qml.log')

Invoke-VeyraSmokeCase `
    -Name 'merged-official-runtimes-settings-page' `
    -PackageDir $mergedPkg `
    -DataDir (Join-Path $WorkRoot 'data-merged-set') `
    -LogFile (Join-Path $WorkRoot 'logs-merged-set\veyra-qml.log') `
    -ExtraArgs @('--page', 'set')

# Verify the original $StageDir remained completely clean (no temp logs, dumps, or runtime merges leaked in)
foreach ($forbiddenDir in 'logs', 'runtime', 'runtime_local') {
    if (Test-Path -LiteralPath (Join-Path $resolvedStage $forbiddenDir)) {
        throw "Smoke test polluted staged directory with unexpected folder: $forbiddenDir"
    }
}
$strayLogs = @(Get-ChildItem -LiteralPath $resolvedStage -Recurse -File | Where-Object { $_.Extension -in '.log', '.dmp' })
if ($strayLogs.Count -gt 0) {
    throw "Smoke test left stray log/dump files in staged directory: $(($strayLogs | ForEach-Object FullName) -join ', ')"
}

Write-Host ''
Write-Host 'ALL PORTABLE PACKAGE SMOKE TESTS PASSED.' -ForegroundColor Green
