[CmdletBinding()]
param(
    [string]$OfficialDir = '',
    [string]$TargetDir = '',
    [switch]$DryRun,
    [switch]$NonInteractive,
    [switch]$SkipTargetExeCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$OutputEncoding = $utf8NoBom
try {
    [Console]::OutputEncoding = $utf8NoBom
}
catch {
    try {
        $utf8Out = New-Object System.IO.StreamWriter([Console]::OpenStandardOutput(), $utf8NoBom)
        $utf8Out.AutoFlush = $true
        [Console]::SetOut($utf8Out)
    }
    catch {}
}
try { [Console]::InputEncoding = $utf8NoBom } catch {}

function Write-Banner {
    param([string]$Text)
    Write-Host ''
    Write-Host '======================================================================' -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host '======================================================================' -ForegroundColor Cyan
}

function Write-Info {
    param([string]$Text)
    Write-Host "[INFO] $Text" -ForegroundColor Gray
}

function Write-Ok {
    param([string]$Text)
    Write-Host "[ OK ] $Text" -ForegroundColor Green
}

function Write-WarnLine {
    param([string]$Text)
    Write-Host "[WARN] $Text" -ForegroundColor Yellow
}

function Write-ErrLine {
    param([string]$Text)
    Write-Host "[ERR ] $Text" -ForegroundColor Red
}

function Clean-PathInput {
    param([string]$RawPath)
    if ($null -eq $RawPath) {
        return ''
    }
    $cleaned = $RawPath.Trim()
    while ($cleaned.Length -ge 2) {
        $first = $cleaned[0]
        $last = $cleaned[$cleaned.Length - 1]
        if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
            $cleaned = $cleaned.Substring(1, $cleaned.Length - 2).Trim()
        }
        else {
            break
        }
    }
    return $cleaned
}

function Resolve-CanonicalDirectory {
    param([string]$InputPath)
    $cleaned = Clean-PathInput -RawPath $InputPath
    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        return ''
    }
    $expanded = [Environment]::ExpandEnvironmentVariables($cleaned)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    $full = [System.IO.Path]::GetFullPath($expanded)
    if (Test-Path -LiteralPath $full -PathType Container) {
        $item = Get-Item -LiteralPath $full
        if ($null -ne $item -and $null -ne $item.FullName) {
            $full = [System.IO.Path]::GetFullPath($item.FullName)
        }
    }
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

function Test-SamePath {
    param(
        [string]$PathA,
        [string]$PathB
    )
    return [string]::Equals($PathA, $PathB, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-SubPath {
    param(
        [string]$ParentPath,
        [string]$ChildPath
    )
    if (Test-SamePath -PathA $ParentPath -PathB $ChildPath) {
        return $true
    }
    $prefix = $ParentPath.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    return $ChildPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-HasRuntimeFolders {
    param([string]$DirPath)
    $hasRuntime = Test-Path -LiteralPath (Join-Path $DirPath 'runtime') -PathType Container
    $hasRuntimeLocal = Test-Path -LiteralPath (Join-Path $DirPath 'runtime_local') -PathType Container
    return ($hasRuntime -or $hasRuntimeLocal)
}

function Select-OfficialDirectoryInteractive {
    $selected = ''

    # Prefer Windows native folder browser dialog (WinForms).
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = '请选择官方原版 Veyra 便携包目录（包含 runtime 或 runtime_local 文件夹）'
        $dialog.ShowNewFolderButton = $false

        $owner = New-Object System.Windows.Forms.Form
        $owner.TopMost = $true
        $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $owner.Width = 0
        $owner.Height = 0
        $owner.ShowInTaskbar = $false

        try {
            $result = $dialog.ShowDialog($owner)
            if ($result -eq [System.Windows.Forms.DialogResult]::OK -and -not [string]::IsNullOrWhiteSpace($dialog.SelectedPath)) {
                $selected = $dialog.SelectedPath
            }
        }
        finally {
            $dialog.Dispose()
            $owner.Dispose()
        }
    }
    catch {
        Write-WarnLine "无法打开 WinForms 目录选择窗口，尝试 Shell 对话框或手动输入（原因: $($_.Exception.Message)）"
        try {
            $shell = New-Object -ComObject Shell.Application
            $folder = $shell.BrowseForFolder(0, '请选择官方原版 Veyra 便携包目录（包含 runtime 或 runtime_local）', 0x00000041, 0)
            if ($null -ne $folder -and $null -ne $folder.Self -and -not [string]::IsNullOrWhiteSpace($folder.Self.Path)) {
                $selected = $folder.Self.Path
            }
        }
        catch {
            Write-WarnLine "无法打开系统目录选择窗口，将切换到命令行手动输入。"
        }
    }

    if ([string]::IsNullOrWhiteSpace($selected)) {
        Write-Host ''
        Write-Host '未通过弹窗选择目录。你可以将官方原版 Veyra 文件夹直接拖到此窗口并按回车（直接回车取消）：' -ForegroundColor Yellow
        $manual = Read-Host '官方原版 Veyra 目录路径'
        $selected = Clean-PathInput -RawPath $manual
    }

    return (Clean-PathInput -RawPath $selected)
}

function Test-ProtectedTargetRelativePath {
    param([string]$RelativePath)
    $norm = ($RelativePath -replace '/', '\').TrimStart('\')
    $protectedExact = @(
        'veyra_qml_ui.exe',
        'qt.conf',
        'BUILD-INFO.json',
        'CI-BUILD.txt',
        'Merge-Official-GPU-Runtimes.cmd',
        'merge-official-runtimes.ps1'
    )
    foreach ($item in $protectedExact) {
        if ([string]::Equals($norm, $item, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    $protectedPrefixes = @(
        'qml\',
        'shaders\',
        'virtualcam\'
    )
    foreach ($prefix in $protectedPrefixes) {
        if ($norm.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    # Never overwrite any root-level DLLs (Qt / FFmpeg / libdovi / VC++ CRT).
    if ($norm.IndexOf('\') -lt 0 -and $norm.EndsWith('.dll', [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    return $false
}

function Test-AnyRelativeFile {
    param(
        [string]$BaseDir,
        [string[]]$RelativePaths,
        [hashtable]$PlannedRelSet
    )
    $matched = New-Object System.Collections.Generic.List[string]
    foreach ($rel in $RelativePaths) {
        $normRel = ($rel -replace '/', '\').TrimStart('\')
        $key = $normRel.ToLowerInvariant()
        $existsInPlan = ($null -ne $PlannedRelSet -and $PlannedRelSet.ContainsKey($key))
        $existsOnDisk = Test-Path -LiteralPath (Join-Path $BaseDir $normRel) -PathType Leaf
        if ($existsInPlan -or $existsOnDisk) {
            [void]$matched.Add($normRel)
        }
    }
    return ,($matched.ToArray())
}

function Test-DirectoryHasExtension {
    param(
        [string]$BaseDir,
        [string]$SubDir,
        [string]$Extension,
        [hashtable]$PlannedRelSet
    )
    $normSub = ($SubDir -replace '/', '\').Trim('\')
    $prefix = ($normSub + '\').ToLowerInvariant()
    if ($null -ne $PlannedRelSet) {
        foreach ($key in $PlannedRelSet.Keys) {
            if ($key.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) -and
                $key.EndsWith($Extension, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
    }
    $fullSub = Join-Path $BaseDir $normSub
    if (Test-Path -LiteralPath $fullSub -PathType Container) {
        $files = @(Get-ChildItem -LiteralPath $fullSub -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension.Equals($Extension, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($files.Count -gt 0) {
            return $true
        }
    }
    return $false
}

function Write-RuntimeStatusReport {
    param(
        [string]$TargetRoot,
        [hashtable]$PlannedRelSet,
        [bool]$IsDryRun
    )

    $heading = if ($IsDryRun) { '预计合并后的 GPU 模型与运行库状态预览' } else { '合并后 GPU 模型与运行库校验报告' }
    Write-Host ''
    Write-Host "--- $heading ---" -ForegroundColor Cyan

    $checks = New-Object System.Collections.Generic.List[object]

    # 1. NVIDIA DLSS NR
    $nvNrMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\experimental\nvngx_dlssnr.dll',
        'runtime\experimental\nr-ampere\nvngx_dlssnr.dll',
        'runtime\experimental\nr-original\nvngx_dlssnr.dll',
        'runtime\experimental\nr-community\nvngx_dlssnr.dll',
        'runtime_local\nvidia\nvngx_dlssnr.dll'
    )
    $nvNrDetail = if ($nvNrMatches.Count -gt 0) { "检测到 $($nvNrMatches.Count) 个 NR 模块" } else { '未发现 nvngx_dlssnr.dll' }
    [void]$checks.Add([pscustomobject]@{ Name = 'NVIDIA DLSS NR (神经渲染)'; Ready = ($nvNrMatches.Count -gt 0); Detail = $nvNrDetail })

    # 2. NVIDIA DLSS SR / RTX VSR
    $nvSrMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\experimental\nvngx_dlss.dll',
        'runtime\experimental\nvngx_vsr.dll',
        'runtime_local\nvidia\nvngx_dlss.dll'
    )
    $nvSrDetail = if ($nvSrMatches.Count -gt 0) {
        $names = @($nvSrMatches | ForEach-Object { [System.IO.Path]::GetFileName($_) } | Sort-Object -Unique)
        $names -join ', '
    } else { '未发现 nvngx_dlss.dll / nvngx_vsr.dll' }
    [void]$checks.Add([pscustomobject]@{ Name = 'NVIDIA DLSS SR / RTX VSR'; Ready = ($nvSrMatches.Count -gt 0); Detail = $nvSrDetail })

    # 3. NVIDIA DLSSG
    $nvDlssgMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\experimental\nvngx_dlssg.dll',
        'runtime\experimental\dlssg-lite\nvngx_dlssg.dll',
        'runtime\experimental\fallback-dlssg-310.7\nvngx_dlssg.dll',
        'runtime_local\nvidia\nvngx_dlssg.dll'
    )
    $nvDlssgDetail = if ($nvDlssgMatches.Count -gt 0) { "检测到 $($nvDlssgMatches.Count) 个 DLSSG 模块" } else { '未发现 nvngx_dlssg.dll' }
    [void]$checks.Add([pscustomobject]@{ Name = 'NVIDIA DLSSG (DLSS 帧生成)'; Ready = ($nvDlssgMatches.Count -gt 0); Detail = $nvDlssgDetail })

    # 4. NVIDIA VFG
    $nvVfgMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\nvidia-vfg\nvVFXVideoFrameGeneration.dll'
    )
    $nvVfgDetail = if ($nvVfgMatches.Count -gt 0) { 'runtime\nvidia-vfg\nvVFXVideoFrameGeneration.dll' } else { '未发现 nvidia-vfg 运行库' }
    [void]$checks.Add([pscustomobject]@{ Name = 'NVIDIA VFG (视频帧生成 2-8X)'; Ready = ($nvVfgMatches.Count -gt 0); Detail = $nvVfgDetail })

    # 5. NVIDIA RTX TrueHDR
    $nvHdrMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\experimental\nvngx_truehdr.dll',
        'runtime_local\nvidia\nvngx_truehdr.dll'
    )
    $nvHdrDetail = if ($nvHdrMatches.Count -gt 0) { 'nvngx_truehdr.dll' } else { '未发现 nvngx_truehdr.dll' }
    [void]$checks.Add([pscustomobject]@{ Name = 'NVIDIA RTX TrueHDR'; Ready = ($nvHdrMatches.Count -gt 0); Detail = $nvHdrDetail })

    # 6. AMD NR
    $amdNrMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\amd-nr\LmxxfNrRuntime.dll',
        'runtime\amd-nr-rdna3\veyra_amd_nr_worker.exe'
    )
    $amdNrDetail = if ($amdNrMatches.Count -gt 0) {
        $names = @($amdNrMatches | ForEach-Object { [System.IO.Path]::GetFileName($_) } | Sort-Object -Unique)
        $names -join ', '
    } else { '未发现 AMD NR 运行库' }
    [void]$checks.Add([pscustomobject]@{ Name = 'AMD NR (RX 7000 / 9000)'; Ready = ($amdNrMatches.Count -gt 0); Detail = $amdNrDetail })

    # 7. AMD FidelityFX FSR
    $fsrLoader = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime_local\amd\fidelityfx\amd_fidelityfx_loader_dx12.dll'
    )
    $fsrProviders = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime_local\amd\fidelityfx\amd_fidelityfx_upscaler_dx12.dll',
        'runtime_local\amd\fidelityfx\amd_fidelityfx_framegeneration_dx12.dll'
    )
    $fsrReady = ($fsrLoader.Count -gt 0 -and $fsrProviders.Count -gt 0)
    $fsrDetail = if ($fsrReady) {
        $names = @($fsrProviders | ForEach-Object { [System.IO.Path]::GetFileName($_) })
        $names -join ', '
    } else { '未发现完整 FidelityFX DX12 组件' }
    [void]$checks.Add([pscustomobject]@{ Name = 'AMD FidelityFX FSR (超分/补帧)'; Ready = $fsrReady; Detail = $fsrDetail })

    # 8. Intel XeSS
    $xessFg = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime_local\intel\experimental\libxess_fg.dll'
    )
    $xessLl = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime_local\intel\experimental\libxell.dll'
    )
    $xessReady = ($xessFg.Count -gt 0 -and $xessLl.Count -gt 0)
    $xessDetail = if ($xessReady) { 'libxess_fg.dll + libxell.dll' } else { '未发现完整 XeSS FG 组件' }
    [void]$checks.Add([pscustomobject]@{ Name = 'Intel XeSS (帧生成)'; Ready = $xessReady; Detail = $xessDetail })

    # 9. RIFE DirectML
    $rifeOrt = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\rife\onnxruntime.dll'
    )
    $rifeDml = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\rife\DirectML.dll'
    )
    $rifeHasModel = Test-DirectoryHasExtension -BaseDir $TargetRoot -SubDir 'runtime\rife' -Extension '.onnx' -PlannedRelSet $PlannedRelSet
    $rifeReady = ($rifeOrt.Count -gt 0 -and $rifeDml.Count -gt 0 -and $rifeHasModel)
    $rifeDetail = if ($rifeReady) {
        'onnxruntime.dll + DirectML.dll + RIFE ONNX'
    } elseif ($rifeOrt.Count -gt 0 -or $rifeDml.Count -gt 0 -or $rifeHasModel) {
        '仅检测到部分 RIFE 文件（需 onnxruntime.dll + DirectML.dll + .onnx 模型）'
    } else {
        '未包含（官方默认按需下载独立组件）'
    }
    [void]$checks.Add([pscustomobject]@{ Name = 'RIFE DirectML 补帧模型'; Ready = $rifeReady; Detail = $rifeDetail })

    # 10. Beauty models
    $beautyMatches = Test-AnyRelativeFile -BaseDir $TargetRoot -PlannedRelSet $PlannedRelSet -RelativePaths @(
        'runtime\models\face_detection_yunet_2023mar.onnx',
        'runtime\models\face_detection_yunet_2026may.onnx',
        'runtime\models\face_landmark.tflite'
    )
    $beautyDetail = if ($beautyMatches.Count -gt 0) {
        $names = @($beautyMatches | ForEach-Object { [System.IO.Path]::GetFileName($_) })
        $names -join ', '
    } else { '未发现美颜检测/关键点模型' }
    [void]$checks.Add([pscustomobject]@{ Name = '美颜模型 (YuNet / FaceMesh)'; Ready = ($beautyMatches.Count -gt 0); Detail = $beautyDetail })

    foreach ($row in $checks) {
        $statusTag = if ($row.Ready) { '[已就绪]' } else { '[未包含]' }
        $color = if ($row.Ready) { 'Green' } else { 'DarkGray' }
        Write-Host ("  {0} {1} - {2}" -f $statusTag, $row.Name, $row.Detail) -ForegroundColor $color
    }
}

$exitCode = 0

try {
    Write-Banner 'Veyra 官方 GPU 超分/补帧模型包一键合并工具 (方案 1)'
    if ($DryRun) {
        Write-WarnLine '当前为 DryRun 预览模式：仅校验与统计，不会写入或修改任何文件。'
    }

    # 1. Resolve target directory (defaults to the portable root containing this script).
    $rawTarget = if ([string]::IsNullOrWhiteSpace($TargetDir)) { $PSScriptRoot } else { $TargetDir }
    $resolvedTarget = Resolve-CanonicalDirectory -InputPath $rawTarget
    if ([string]::IsNullOrWhiteSpace($resolvedTarget) -or -not (Test-Path -LiteralPath $resolvedTarget -PathType Container)) {
        throw "目标目录不存在或无效: $rawTarget"
    }

    if (-not $SkipTargetExeCheck) {
        $targetExe = Join-Path $resolvedTarget 'veyra_qml_ui.exe'
        if (-not (Test-Path -LiteralPath $targetExe -PathType Leaf)) {
            throw "目标目录中未找到 veyra_qml_ui.exe，请将本脚本放在键鼠增强版 Veyra 便携包根目录中运行。当前目标目录: $resolvedTarget"
        }
    }

    # 2. Obtain official source directory (CLI arg / drag-and-drop / interactive picker).
    $rawOfficial = Clean-PathInput -RawPath $OfficialDir
    if ([string]::IsNullOrWhiteSpace($rawOfficial)) {
        if ($NonInteractive) {
            throw '非交互模式 (-NonInteractive) 必须通过 -OfficialDir 指定官方原版 Veyra 目录路径。'
        }
        $rawOfficial = Select-OfficialDirectoryInteractive
        if ([string]::IsNullOrWhiteSpace($rawOfficial)) {
            throw '已取消操作：未指定官方原版 Veyra 目录路径。'
        }
    }

    $resolvedOfficial = Resolve-CanonicalDirectory -InputPath $rawOfficial
    if ([string]::IsNullOrWhiteSpace($resolvedOfficial) -or -not (Test-Path -LiteralPath $resolvedOfficial -PathType Container)) {
        throw "官方原版源目录不存在或不是文件夹: $rawOfficial"
    }

    # 3. Smart single-level nested directory detection (e.g. extracted outer folder).
    if (-not (Test-HasRuntimeFolders -DirPath $resolvedOfficial)) {
        $childDirs = @(Get-ChildItem -LiteralPath $resolvedOfficial -Directory -ErrorAction SilentlyContinue)
        if ($childDirs.Count -eq 1 -and (Test-HasRuntimeFolders -DirPath $childDirs[0].FullName)) {
            $resolvedOfficial = Resolve-CanonicalDirectory -InputPath $childDirs[0].FullName
            Write-Info "自动识别到单层嵌套的官方 Veyra 目录: $resolvedOfficial"
        }
    }

    if (-not (Test-HasRuntimeFolders -DirPath $resolvedOfficial)) {
        throw "源目录中未找到 runtime\ 或 runtime_local\ 文件夹，请确认选择的是官方原版 Veyra 便携包目录。当前路径: $resolvedOfficial"
    }

    # 4. Prevent self-overwrite or recursive overlap into copied directories.
    if (Test-SamePath -PathA $resolvedOfficial -PathB $resolvedTarget) {
        throw "安全保护：源目录与目标目录为同一路径，已拒绝执行以防自覆盖。路径: $resolvedTarget"
    }

    $copyDirs = @(
        'runtime',
        'runtime_local',
        'media',
        'licenses\nvidia-vfg',
        'licenses\vfg-samples'
    )
    $copyOptionalFiles = @(
        'vfg-runtime-manifest.json',
        'release-runtime-manifest.json',
        'GPU-PACKAGE.txt'
    )

    foreach ($relDir in $copyDirs) {
        $srcDirCheck = Join-Path $resolvedOfficial $relDir
        if (Test-Path -LiteralPath $srcDirCheck -PathType Container) {
            $canonSrcSub = Resolve-CanonicalDirectory -InputPath $srcDirCheck
            if (Test-SubPath -ParentPath $canonSrcSub -ChildPath $resolvedTarget) {
                throw "安全保护：目标目录位于源目录的 $relDir 内部，已拒绝执行以防递归复制。"
            }
        }
    }

    Write-Info "官方源目录: $resolvedOfficial"
    Write-Info "键鼠目标目录: $resolvedTarget"

    # 5. Build exact file copy plan strictly from allowlisted directories and optional metadata files.
    $copyPlan = New-Object System.Collections.Generic.List[object]
    $plannedRelSet = @{}
    $matchedSections = New-Object System.Collections.Generic.List[string]

    foreach ($relDir in $copyDirs) {
        $srcDirPath = Join-Path $resolvedOfficial $relDir
        if (-not (Test-Path -LiteralPath $srcDirPath -PathType Container)) {
            continue
        }
        $canonSrcDir = Resolve-CanonicalDirectory -InputPath $srcDirPath
        $dirFiles = @(Get-ChildItem -LiteralPath $canonSrcDir -Recurse -File -Force -ErrorAction Stop)
        $sectionCount = 0
        foreach ($file in $dirFiles) {
            $subRel = $file.FullName.Substring($canonSrcDir.Length).TrimStart('\', '/')
            $targetRel = Join-Path $relDir $subRel
            if (Test-ProtectedTargetRelativePath -RelativePath $targetRel) {
                throw "安全保护触发：拒绝写入受保护路径 $targetRel"
            }
            $dstFilePath = Join-Path $resolvedTarget $targetRel
            [void]$copyPlan.Add([pscustomobject]@{
                SourcePath   = $file.FullName
                TargetPath   = $dstFilePath
                RelativePath = $targetRel
                Length       = [int64]$file.Length
            })
            $plannedRelSet[$targetRel.ToLowerInvariant()] = $true
            $sectionCount++
        }
        if ($sectionCount -gt 0) {
            [void]$matchedSections.Add("$relDir\ ($sectionCount 个文件)")
        }
    }

    foreach ($relFile in $copyOptionalFiles) {
        $srcFilePath = Join-Path $resolvedOfficial $relFile
        if (-not (Test-Path -LiteralPath $srcFilePath -PathType Leaf)) {
            continue
        }
        if (Test-ProtectedTargetRelativePath -RelativePath $relFile) {
            throw "安全保护触发：拒绝写入受保护路径 $relFile"
        }
        $item = Get-Item -LiteralPath $srcFilePath -Force
        $dstFilePath = Join-Path $resolvedTarget $relFile
        [void]$copyPlan.Add([pscustomobject]@{
            SourcePath   = $item.FullName
            TargetPath   = $dstFilePath
            RelativePath = $relFile
            Length       = [int64]$item.Length
        })
        $plannedRelSet[$relFile.ToLowerInvariant()] = $true
        [void]$matchedSections.Add($relFile)
    }

    if ($copyPlan.Count -eq 0) {
        throw "源目录中的 runtime\ 与 runtime_local\ 不包含任何可复制的文件。路径: $resolvedOfficial"
    }

    [int64]$totalBytes = 0
    foreach ($entry in $copyPlan) {
        $totalBytes += $entry.Length
    }
    $totalMB = [Math]::Round(($totalBytes / 1MB), 2)

    Write-Host ''
    Write-Info ("待处理内容: {0}" -f ($matchedSections -join ' | '))
    Write-Info '受保护项（绝不覆盖）: veyra_qml_ui.exe, qt.conf, qml\, shaders\, virtualcam\, 根目录 DLL, BUILD-INFO.json, CI-BUILD.txt'

    if ($DryRun) {
        Write-Host ''
        Write-WarnLine ("[DryRun] 预计将复制 {0} 个文件，总体积 {1:N2} MB（本次未写入任何文件）。" -f $copyPlan.Count, $totalMB)
        Write-RuntimeStatusReport -TargetRoot $resolvedTarget -PlannedRelSet $plannedRelSet -IsDryRun $true
        Write-Host ''
        Write-Ok 'DryRun 预览完成，目标目录保持原样未修改。'
    }
    else {
        Write-Host ''
        Write-Info ("开始复制 {0} 个文件（共 {1:N2} MB）..." -f $copyPlan.Count, $totalMB)
        $copiedCount = 0
        foreach ($entry in $copyPlan) {
            $dstParent = [System.IO.Path]::GetDirectoryName($entry.TargetPath)
            if (-not [string]::IsNullOrWhiteSpace($dstParent)) {
                [void][System.IO.Directory]::CreateDirectory($dstParent)
            }
            [System.IO.File]::Copy($entry.SourcePath, $entry.TargetPath, $true)
            $copiedCount++
        }

        Write-Host ''
        Write-Ok ("合并复制完成：共复制 {0} 个文件，总体积 {1:N2} MB。" -f $copiedCount, $totalMB)
        Write-RuntimeStatusReport -TargetRoot $resolvedTarget -PlannedRelSet $null -IsDryRun $false
        Write-Host ''
        Write-Host '下一步：现在可以直接双击目标目录中的 veyra_qml_ui.exe 启动 Veyra' -ForegroundColor Green
        Write-Host '（同时享有官方 GPU 超分/补帧能力与 PS5 键鼠无极映射功能）。' -ForegroundColor Green
    }
}
catch {
    $exitCode = 1
    Write-Host ''
    Write-ErrLine $_.Exception.Message
}
finally {
    if (-not $NonInteractive) {
        try {
            Write-Host ''
            [void](Read-Host '按回车键退出...')
        }
        catch {
            # Ignore when stdin is unavailable.
        }
    }
}

exit $exitCode
