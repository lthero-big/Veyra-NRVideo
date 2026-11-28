[CmdletBinding()]
param(
    [string]$RepoRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = [System.IO.Path]::GetFullPath((Join-Path (Join-Path $PSScriptRoot '..') '..'))
}

$mergePs1 = Join-Path (Join-Path $RepoRoot 'scripts') 'merge-official-runtimes.ps1'
$mergeCmd = Join-Path (Join-Path $RepoRoot 'scripts') 'Merge-Official-GPU-Runtimes.cmd'

if (-not (Test-Path -LiteralPath $mergePs1 -PathType Leaf)) {
    throw "Missing merge script: $mergePs1"
}
if (-not (Test-Path -LiteralPath $mergeCmd -PathType Leaf)) {
    throw "Missing cmd launcher: $mergeCmd"
}

$winPsExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $winPsExe -PathType Leaf)) {
    $winPsExe = 'powershell.exe'
}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )
    if (-not $Condition) {
        throw "ASSERTION FAILED: $Message"
    }
}

function Write-TestFile {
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
    return $full
}

function Get-FileSha256 {
    param([string]$FilePath)
    return (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-ProcessCapture {
    param(
        [string]$FileName,
        [string]$Arguments
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FileName
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()

    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
        Combined = ($stdout + "`n" + $stderr)
    }
}

function Invoke-MergePs1 {
    param(
        [string]$ScriptPath,
        [string[]]$ArgsList
    )
    $escapedArgs = New-Object System.Collections.Generic.List[string]
    [void]$escapedArgs.Add('-NoProfile')
    [void]$escapedArgs.Add('-ExecutionPolicy')
    [void]$escapedArgs.Add('Bypass')
    [void]$escapedArgs.Add('-File')
    [void]$escapedArgs.Add('"' + $ScriptPath + '"')
    foreach ($a in $ArgsList) {
        if ($a -match '[\s"]') {
            [void]$escapedArgs.Add('"' + $a.Replace('"', '\"') + '"')
        }
        else {
            [void]$escapedArgs.Add($a)
        }
    }
    return Invoke-ProcessCapture -FileName $winPsExe -Arguments ($escapedArgs -join ' ')
}

function New-MockKbmTarget {
    param([string]$TargetPath)
    [void][System.IO.Directory]::CreateDirectory($TargetPath)
    $files = @{
        'veyra_qml_ui.exe'                   = 'KBM-TARGET-EXE-BYTES-V1'
        'qt.conf'                            = "[Paths]`nPrefix=.`nPlugins=.`nQmlImports=qml`nTranslations=translations`n"
        'qml\Veyra\Main.qml'                 = '// KBM Main.qml with Ps5KbmDialog'
        'qml\Veyra\Ps5KbmDialog.qml'         = '// KBM Stepless Tuning Dialog'
        'shaders\NisSdr.dxil'                = 'KBM-SHADER-DXIL-BYTES'
        'virtualcam\veyra-virtualcam64.dll'  = 'KBM-VCAM-DLL-BYTES'
        'Qt6Core.dll'                        = 'KBM-QT6CORE-BYTES'
        'BUILD-INFO.json'                    = '{"features":{"remotePlay":true,"kbm":true}}'
        'CI-BUILD.txt'                       = 'KBM CI-BUILD marker'
    }
    $hashes = @{}
    foreach ($kv in $files.GetEnumerator()) {
        $p = Write-TestFile -Root $TargetPath -RelativePath $kv.Key -Content $kv.Value
        $hashes[$kv.Key] = Get-FileSha256 -FilePath $p
    }
    return $hashes
}

function New-MockOfficialNvidiaSource {
    param([string]$SourcePath)
    [void][System.IO.Directory]::CreateDirectory($SourcePath)

    # Decoy core files that MUST NEVER overwrite target files.
    [void](Write-TestFile -Root $SourcePath -RelativePath 'veyra_qml_ui.exe' -Content 'OFFICIAL-OLD-EXE-MUST-NOT-OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'qt.conf' -Content 'OFFICIAL-OLD-QT-CONF-MUST-NOT-OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'qml\Veyra\Main.qml' -Content '// OFFICIAL OLD QML MUST NOT OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'shaders\NisSdr.dxil' -Content 'OFFICIAL-OLD-SHADER-MUST-NOT-OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'virtualcam\veyra-virtualcam64.dll' -Content 'OFFICIAL-OLD-VCAM-MUST-NOT-OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'Qt6Core.dll' -Content 'OFFICIAL-OLD-QT-MUST-NOT-OVERWRITE')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'BUILD-INFO.json' -Content '{"official":"must-not-overwrite"}')
    [void](Write-TestFile -Root $SourcePath -RelativePath 'CI-BUILD.txt' -Content 'OFFICIAL-CI-BUILD-MUST-NOT-OVERWRITE')

    # Official proprietary GPU runtimes, models, and optional resources.
    $expectedCopied = @{
        'runtime\experimental\nvngx_dlssnr.dll'                        = 'NV-DLSSNR-PAYLOAD'
        'runtime\experimental\nr-ampere\nvngx_dlssnr.dll'              = 'NV-DLSSNR-AMPERE-PAYLOAD'
        'runtime\experimental\nvngx_dlss.dll'                          = 'NV-DLSS-SR-PAYLOAD'
        'runtime\experimental\nvngx_vsr.dll'                           = 'NV-VSR-PAYLOAD'
        'runtime\experimental\nvngx_dlssg.dll'                         = 'NV-DLSSG-PAYLOAD'
        'runtime\experimental\nvngx_truehdr.dll'                       = 'NV-TRUEHDR-PAYLOAD'
        'runtime\nvidia-vfg\nvVFXVideoFrameGeneration.dll'             = 'NV-VFG-PAYLOAD'
        'runtime\rife\onnxruntime.dll'                                 = 'RIFE-ORT-PAYLOAD'
        'runtime\rife\DirectML.dll'                                    = 'RIFE-DML-PAYLOAD'
        'runtime\rife\rife_v4.26.onnx'                                 = 'RIFE-MODEL-PAYLOAD'
        'runtime\models\face_detection_yunet_2023mar.onnx'             = 'BEAUTY-YUNET-PAYLOAD'
        'runtime_local\amd\fidelityfx\amd_fidelityfx_loader_dx12.dll'  = 'FFX-LOADER-PAYLOAD'
        'runtime_local\amd\fidelityfx\amd_fidelityfx_upscaler_dx12.dll' = 'FFX-UPSCALER-PAYLOAD'
        'runtime_local\amd\fidelityfx\amd_fidelityfx_framegeneration_dx12.dll' = 'FFX-FG-PAYLOAD'
        'runtime_local\intel\experimental\libxess_fg.dll'              = 'XESS-FG-PAYLOAD'
        'runtime_local\intel\experimental\libxell.dll'                 = 'XESS-LL-PAYLOAD'
        'media\startup-music-notice.txt'                               = 'OFFICIAL-MEDIA-NOTICE'
        'vfg-runtime-manifest.json'                                    = '{"schema":1,"vfg":true}'
        'release-runtime-manifest.json'                                = '{"schema":3,"gpuPackage":"NVIDIA"}'
        'GPU-PACKAGE.txt'                                              = 'Veyra 2.2.1 / NVIDIA'
        'licenses\nvidia-vfg\NVIDIA-VFG-LICENSE.txt'                   = 'VFG-LICENSE-TEXT'
        'licenses\vfg-samples\LICENSE.txt'                             = 'VFG-SAMPLES-LICENSE-TEXT'
    }
    $hashes = @{}
    foreach ($kv in $expectedCopied.GetEnumerator()) {
        $p = Write-TestFile -Root $SourcePath -RelativePath $kv.Key -Content $kv.Value
        $hashes[$kv.Key] = Get-FileSha256 -FilePath $p
    }
    return $hashes
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("veyra-merge-test-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Write-Host "Running merge-official-runtimes tests in $tempRoot using $winPsExe"

    # ------------------------------------------------------------------
    # Test 1: -DryRun writes nothing to target directory
    # ------------------------------------------------------------------
    Write-Host '[TEST 1] -DryRun writes no files...'
    $t1Target = Join-Path $tempRoot 't1-target'
    $t1Official = Join-Path $tempRoot 't1-official'
    $t1TargetHashes = New-MockKbmTarget -TargetPath $t1Target
    [void](New-MockOfficialNvidiaSource -SourcePath $t1Official)

    $r1 = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t1Official, '-TargetDir', $t1Target, '-DryRun', '-NonInteractive')
    Assert-True ($r1.ExitCode -eq 0) "DryRun failed (exit=$($r1.ExitCode)): $($r1.Combined)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t1Target 'runtime'))) 'DryRun must not create runtime\'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t1Target 'runtime_local'))) 'DryRun must not create runtime_local\'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t1Target 'media'))) 'DryRun must not create media\'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t1Target 'GPU-PACKAGE.txt'))) 'DryRun must not write GPU-PACKAGE.txt'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t1Target 'release-runtime-manifest.json'))) 'DryRun must not write release-runtime-manifest.json'
    Assert-True ($r1.Combined -match 'DryRun') "DryRun output missing DryRun indicator: $($r1.Combined)"
    foreach ($kv in $t1TargetHashes.GetEnumerator()) {
        $actual = Get-FileSha256 -FilePath (Join-Path $t1Target $kv.Key)
        Assert-True ($actual -eq $kv.Value) "DryRun altered protected file $($kv.Key)"
    }
    Write-Host '  PASS'

    # ------------------------------------------------------------------
    # Test 2: Normal merge with single-level nested official folder + byte-for-byte protection
    # ------------------------------------------------------------------
    Write-Host '[TEST 2] Nested single-level official folder merge & protected files integrity...'
    $t2Target = Join-Path $tempRoot 't2-target'
    $t2Outer = Join-Path $tempRoot 't2-extracted-outer'
    $t2Nested = Join-Path $t2Outer 'Veyra-2.2.1-NVIDIA-win64-portable'
    $t2TargetHashes = New-MockKbmTarget -TargetPath $t2Target
    $t2SourceHashes = New-MockOfficialNvidiaSource -SourcePath $t2Nested
    # Add a sibling file in the outer folder to ensure 1-level subdir detection still triggers.
    [void](Write-TestFile -Root $t2Outer -RelativePath 'SHA256SUMS.txt' -Content 'dummy sha256')

    $r2 = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t2Outer, '-TargetDir', $t2Target, '-NonInteractive')
    Assert-True ($r2.ExitCode -eq 0) "Nested merge failed (exit=$($r2.ExitCode)): $($r2.Combined)"

    foreach ($kv in $t2SourceHashes.GetEnumerator()) {
        $dstPath = Join-Path $t2Target $kv.Key
        Assert-True (Test-Path -LiteralPath $dstPath -PathType Leaf) "Expected copied file missing: $($kv.Key)"
        $actual = Get-FileSha256 -FilePath $dstPath
        Assert-True ($actual -eq $kv.Value) "Copied file content mismatch: $($kv.Key)"
    }

    foreach ($kv in $t2TargetHashes.GetEnumerator()) {
        $actual = Get-FileSha256 -FilePath (Join-Path $t2Target $kv.Key)
        Assert-True ($actual -eq $kv.Value) "Protected KBM file was overwritten: $($kv.Key)"
    }

    # Verify NVIDIA / FidelityFX / XeSS / RIFE / Beauty report lines.
    Assert-True ($r2.Combined -match '\[已就绪\] NVIDIA DLSS NR') "Report missing NVIDIA DLSS NR ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] NVIDIA DLSSG') "Report missing NVIDIA DLSSG ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] NVIDIA VFG') "Report missing NVIDIA VFG ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] NVIDIA RTX TrueHDR') "Report missing NVIDIA TrueHDR ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[未包含\] AMD NR') "Report should mark AMD NR absent for NVIDIA package: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] AMD FidelityFX FSR') "Report missing FidelityFX FSR ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] Intel XeSS') "Report missing Intel XeSS ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] RIFE DirectML') "Report missing RIFE ready: $($r2.Combined)"
    Assert-True ($r2.Combined -match '\[已就绪\] 美颜模型') "Report missing beauty models ready: $($r2.Combined)"

    # Re-run merge to verify idempotency and no runtime\runtime double-nesting.
    $r2Repeat = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t2Outer, '-TargetDir', $t2Target, '-NonInteractive')
    Assert-True ($r2Repeat.ExitCode -eq 0) "Idempotent repeat merge failed: $($r2Repeat.Combined)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t2Target 'runtime\runtime'))) 'Repeat merge created nested runtime\runtime\'
    Write-Host '  PASS'

    # ------------------------------------------------------------------
    # Test 3: AMD package report accuracy
    # ------------------------------------------------------------------
    Write-Host '[TEST 3] AMD package detection in verification report...'
    $t3Target = Join-Path $tempRoot 't3-target'
    $t3AmdSource = Join-Path $tempRoot 't3-amd-official'
    [void](New-MockKbmTarget -TargetPath $t3Target)
    [void](Write-TestFile -Root $t3AmdSource -RelativePath 'runtime\amd-nr\LmxxfNrRuntime.dll' -Content 'AMD-NR-PAYLOAD')
    [void](Write-TestFile -Root $t3AmdSource -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_loader_dx12.dll' -Content 'FFX-LOADER')
    [void](Write-TestFile -Root $t3AmdSource -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_framegeneration_dx12.dll' -Content 'FFX-FG')

    $r3 = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t3AmdSource, '-TargetDir', $t3Target, '-NonInteractive')
    Assert-True ($r3.ExitCode -eq 0) "AMD merge failed (exit=$($r3.ExitCode)): $($r3.Combined)"
    Assert-True ($r3.Combined -match '\[已就绪\] AMD NR') "Report missing AMD NR ready: $($r3.Combined)"
    Assert-True ($r3.Combined -match '\[已就绪\] AMD FidelityFX FSR') "Report missing AMD FidelityFX FSR ready: $($r3.Combined)"
    Assert-True ($r3.Combined -match '\[未包含\] NVIDIA DLSS NR') "Report should mark NVIDIA DLSS NR absent for AMD package: $($r3.Combined)"
    Assert-True ($r3.Combined -match '\[未包含\] NVIDIA VFG') "Report should mark NVIDIA VFG absent for AMD package: $($r3.Combined)"
    Write-Host '  PASS'

    # ------------------------------------------------------------------
    # Test 4: Error guards (missing runtimes, self-overwrite, missing target exe)
    # ------------------------------------------------------------------
    Write-Host '[TEST 4] Error guards return non-zero exit codes...'
    $t4EmptySource = Join-Path $tempRoot 't4-empty-source'
    [void](Write-TestFile -Root $t4EmptySource -RelativePath 'README.txt' -Content 'not a veyra package')

    $r4MissingRt = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t4EmptySource, '-TargetDir', $t2Target, '-NonInteractive')
    Assert-True ($r4MissingRt.ExitCode -ne 0) 'Expected non-zero exit for source missing runtime/ and runtime_local/'

    $r4SelfOverwrite = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t2Target, '-TargetDir', $t2Target, '-NonInteractive')
    Assert-True ($r4SelfOverwrite.ExitCode -ne 0) 'Expected non-zero exit for same source and target directory'

    $t4NoExeTarget = Join-Path $tempRoot 't4-no-exe-target'
    [void][System.IO.Directory]::CreateDirectory($t4NoExeTarget)
    $r4NoExeFail = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t3AmdSource, '-TargetDir', $t4NoExeTarget, '-NonInteractive')
    Assert-True ($r4NoExeFail.ExitCode -ne 0) 'Expected non-zero exit when target lacks veyra_qml_ui.exe'

    $r4SkipExePass = Invoke-MergePs1 -ScriptPath $mergePs1 -ArgsList @('-OfficialDir', $t3AmdSource, '-TargetDir', $t4NoExeTarget, '-NonInteractive', '-SkipTargetExeCheck')
    Assert-True ($r4SkipExePass.ExitCode -eq 0) "Expected success with -SkipTargetExeCheck: $($r4SkipExePass.Combined)"
    Write-Host '  PASS'

    # ------------------------------------------------------------------
    # Test 5: .cmd launcher drag-and-drop simulation with spaces, parentheses, and trailing backslash
    # ------------------------------------------------------------------
    Write-Host '[TEST 5] Merge-Official-GPU-Runtimes.cmd drag-and-drop path handling...'
    $t5Target = Join-Path $tempRoot 'Target (KBM) Package'
    $t5Source = Join-Path $tempRoot 'Official (2.2.1) NVIDIA'
    $t5TargetHashes = New-MockKbmTarget -TargetPath $t5Target
    [void](Write-TestFile -Root $t5Source -RelativePath 'runtime\experimental\nvngx_dlssnr.dll' -Content 'CMD-DRAG-NR-PAYLOAD')
    [void](Write-TestFile -Root $t5Source -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_loader_dx12.dll' -Content 'CMD-FFX-LOADER')
    [void](Write-TestFile -Root $t5Source -RelativePath 'runtime_local\amd\fidelityfx\amd_fidelityfx_upscaler_dx12.dll' -Content 'CMD-FFX-SR')

    Copy-Item -LiteralPath $mergeCmd -Destination (Join-Path $t5Target 'Merge-Official-GPU-Runtimes.cmd')
    Copy-Item -LiteralPath $mergePs1 -Destination (Join-Path $t5Target 'merge-official-runtimes.ps1')

    $cmdLauncher = Join-Path $t5Target 'Merge-Official-GPU-Runtimes.cmd'
    $cmdArgs = '/c ""' + $cmdLauncher + '" "' + $t5Source + '\" -NonInteractive"'
    $r5 = Invoke-ProcessCapture -FileName 'cmd.exe' -Arguments $cmdArgs
    Assert-True ($r5.ExitCode -eq 0) "CMD drag-and-drop test failed (exit=$($r5.ExitCode)): $($r5.Combined)"
    Assert-True (Test-Path -LiteralPath (Join-Path $t5Target 'runtime\experimental\nvngx_dlssnr.dll') -PathType Leaf) 'CMD test did not copy runtime file'
    Assert-True (Test-Path -LiteralPath (Join-Path $t5Target 'runtime_local\amd\fidelityfx\amd_fidelityfx_upscaler_dx12.dll') -PathType Leaf) 'CMD test did not copy runtime_local file'
    foreach ($kv in $t5TargetHashes.GetEnumerator()) {
        $actual = Get-FileSha256 -FilePath (Join-Path $t5Target $kv.Key)
        Assert-True ($actual -eq $kv.Value) "CMD test altered protected file $($kv.Key)"
    }
    Write-Host '  PASS'

    Write-Host ''
    Write-Host 'ALL MERGE-OFFICIAL-RUNTIMES TESTS PASSED (5/5).' -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
