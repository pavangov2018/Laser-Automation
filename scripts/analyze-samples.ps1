[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$RefreshFrames
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ConfigPath = Join-Path $scriptRoot "..\config\laser-settings.json"
}

function Get-SafeName {
    param([string]$Value)
    $invalid = [System.IO.Path]::GetInvalidFileNameChars()
    $buffer = New-Object System.Text.StringBuilder
    foreach ($char in $Value.ToCharArray()) {
        if ($invalid -contains $char) {
            [void]$buffer.Append("_")
        }
        else {
            [void]$buffer.Append($char)
        }
    }

    return $buffer.ToString()
}

function Get-ZoneRectangle {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [pscustomobject]$Zone
    )

    $x = [Math]::Max(0, [Math]::Min($Bitmap.Width - 1, [int]($Bitmap.Width * [double]$Zone.x)))
    $y = [Math]::Max(0, [Math]::Min($Bitmap.Height - 1, [int]($Bitmap.Height * [double]$Zone.y)))
    $w = [Math]::Max(1, [Math]::Min($Bitmap.Width - $x, [int]($Bitmap.Width * [double]$Zone.width)))
    $h = [Math]::Max(1, [Math]::Min($Bitmap.Height - $y, [int]($Bitmap.Height * [double]$Zone.height)))
    return [System.Drawing.Rectangle]::new($x, $y, $w, $h)
}

function Get-BrightnessStats {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [System.Drawing.Rectangle]$Rect,
        [int]$Step = 8
    )

    $sum = 0.0
    $sumSquares = 0.0
    $count = 0

    for ($y = $Rect.Top; $y -lt ($Rect.Top + $Rect.Height); $y += $Step) {
        for ($x = $Rect.Left; $x -lt ($Rect.Left + $Rect.Width); $x += $Step) {
            $pixel = $Bitmap.GetPixel($x, $y)
            $brightness = (($pixel.R * 0.299) + ($pixel.G * 0.587) + ($pixel.B * 0.114))
            $sum += $brightness
            $sumSquares += ($brightness * $brightness)
            $count += 1
        }
    }

    if ($count -eq 0) {
        return [pscustomobject]@{
            Mean = 0.0
            Variance = 0.0
        }
    }

    $mean = $sum / $count
    $variance = ($sumSquares / $count) - ($mean * $mean)

    return [pscustomobject]@{
        Mean = [Math]::Round($mean, 3)
        Variance = [Math]::Round($variance, 3)
    }
}

function Get-FrameDifference {
    param(
        [System.Drawing.Bitmap]$PreviousBitmap,
        [System.Drawing.Bitmap]$CurrentBitmap,
        [System.Drawing.Rectangle]$Rect,
        [int]$Step = 8
    )

    if ($null -eq $PreviousBitmap -or $null -eq $CurrentBitmap) {
        return 0.0
    }

    $sum = 0.0
    $count = 0

    for ($y = $Rect.Top; $y -lt ($Rect.Top + $Rect.Height); $y += $Step) {
        for ($x = $Rect.Left; $x -lt ($Rect.Left + $Rect.Width); $x += $Step) {
            $prev = $PreviousBitmap.GetPixel($x, $y)
            $curr = $CurrentBitmap.GetPixel($x, $y)
            $prevGray = (($prev.R * 0.299) + ($prev.G * 0.587) + ($prev.B * 0.114))
            $currGray = (($curr.R * 0.299) + ($curr.G * 0.587) + ($curr.B * 0.114))
            $sum += [Math]::Abs($currGray - $prevGray)
            $count += 1
        }
    }

    if ($count -eq 0) {
        return 0.0
    }

    return [Math]::Round($sum / $count, 3)
}

function Get-MotionBlobCount {
    param(
        [System.Drawing.Bitmap]$PreviousBitmap,
        [System.Drawing.Bitmap]$CurrentBitmap,
        [System.Drawing.Rectangle]$Rect,
        [double]$PixelThreshold,
        [int]$MinBlobCells
    )

    if ($null -eq $PreviousBitmap -or $null -eq $CurrentBitmap) {
        return 0
    }

    $cellSize = 12
    $cols = [Math]::Max(1, [Math]::Floor($Rect.Width / $cellSize))
    $rows = [Math]::Max(1, [Math]::Floor($Rect.Height / $cellSize))
    $grid = @()

    for ($row = 0; $row -lt $rows; $row += 1) {
        $gridRow = New-Object bool[] $cols
        for ($col = 0; $col -lt $cols; $col += 1) {
            $startX = $Rect.Left + ($col * $cellSize)
            $startY = $Rect.Top + ($row * $cellSize)
            $sum = 0.0
            $count = 0

            for ($y = $startY; $y -lt [Math]::Min($startY + $cellSize, $Rect.Bottom); $y += 4) {
                for ($x = $startX; $x -lt [Math]::Min($startX + $cellSize, $Rect.Right); $x += 4) {
                    $prev = $PreviousBitmap.GetPixel($x, $y)
                    $curr = $CurrentBitmap.GetPixel($x, $y)
                    $prevGray = (($prev.R * 0.299) + ($prev.G * 0.587) + ($prev.B * 0.114))
                    $currGray = (($curr.R * 0.299) + ($curr.G * 0.587) + ($curr.B * 0.114))
                    $sum += [Math]::Abs($currGray - $prevGray)
                    $count += 1
                }
            }

            $avgDifference = if ($count -gt 0) { $sum / $count } else { 0.0 }
            $gridRow[$col] = $avgDifference -ge $PixelThreshold
        }

        $grid += ,$gridRow
    }

    $visited = @{}
    $blobCount = 0

    for ($row = 0; $row -lt $rows; $row += 1) {
        for ($col = 0; $col -lt $cols; $col += 1) {
            $key = "$row,$col"
            if (-not $grid[$row][$col] -or $visited.ContainsKey($key)) {
                continue
            }

            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Row = $row; Col = $col })
            $visited[$key] = $true
            $cells = 0

            while ($queue.Count -gt 0) {
                $current = $queue.Dequeue()
                $cells += 1
                foreach ($direction in @(
                    @{ Row = -1; Col = 0 },
                    @{ Row = 1; Col = 0 },
                    @{ Row = 0; Col = -1 },
                    @{ Row = 0; Col = 1 }
                )) {
                    $nextRow = $current.Row + $direction.Row
                    $nextCol = $current.Col + $direction.Col
                    if ($nextRow -lt 0 -or $nextCol -lt 0 -or $nextRow -ge $rows -or $nextCol -ge $cols) {
                        continue
                    }

                    $nextKey = "$nextRow,$nextCol"
                    if ($visited.ContainsKey($nextKey) -or -not $grid[$nextRow][$nextCol]) {
                        continue
                    }

                    $visited[$nextKey] = $true
                    $queue.Enqueue([pscustomobject]@{ Row = $nextRow; Col = $nextCol })
                }
            }

            if ($cells -ge $MinBlobCells) {
                $blobCount += 1
            }
        }
    }

    return $blobCount
}

function Get-StatusLabel {
    param(
        [double]$MachineMotion,
        [double]$OperatorMotion,
        [double]$BedStateChange,
        [pscustomobject]$Thresholds,
        [bool]$InLoadingCycle,
        [int]$IdleSeconds
    )

    if ($InLoadingCycle -or $OperatorMotion -ge [double]$Thresholds.loadingMotion -or $BedStateChange -ge [double]$Thresholds.bedStateChange) {
        return "Loading/Unloading"
    }

    if ($MachineMotion -ge [double]$Thresholds.machineRunning) {
        return "Running"
    }

    if ($IdleSeconds -ge 120) {
        return "Unproductive Stop"
    }

    if ($OperatorMotion -ge [double]$Thresholds.operatorActive) {
        return "Idle With Operator Activity"
    }

    return "Idle"
}

function Test-SheetPresent {
    param(
        [double]$BedVariance,
        [pscustomobject]$Thresholds
    )

    return $BedVariance -ge [double]$Thresholds.sheetPresenceVariance
}

function Get-Frames {
    param(
        [string]$VideoPath,
        [string]$FrameDirectory,
        [string]$FfmpegPath,
        [int]$Fps,
        [switch]$Refresh
    )

    if ($Refresh -and (Test-Path $FrameDirectory)) {
        Remove-Item $FrameDirectory -Recurse -Force
    }

    if (-not (Test-Path $FrameDirectory)) {
        New-Item -ItemType Directory -Path $FrameDirectory | Out-Null
    }

    $existing = @(Get-ChildItem $FrameDirectory -Filter "frame_*.jpg" -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($existing.Count -eq 0) {
        & $FfmpegPath -y -i $VideoPath -vf "fps=$Fps,scale=320:-1" (Join-Path $FrameDirectory "frame_%04d.jpg") | Out-Null
    }

    return @(Get-ChildItem $FrameDirectory -Filter "frame_*.jpg" | Sort-Object Name)
}

function Analyze-Video {
    param(
        [System.IO.FileInfo]$Video,
        [pscustomobject]$Config
    )

    $safeName = Get-SafeName $Video.BaseName
    $frameDirectory = Join-Path $Config.tempFolder $safeName
    $frames = Get-Frames -VideoPath $Video.FullName -FrameDirectory $frameDirectory -FfmpegPath $Config.ffmpegPath -Fps $Config.analysisFps -Refresh:$RefreshFrames
    if ($frames.Count -eq 0) {
        throw "No frames were extracted for $($Video.FullName)."
    }

    $thresholds = $Config.motionThresholds
    $events = New-Object System.Collections.Generic.List[object]
    $timeline = New-Object System.Collections.Generic.List[object]
    $previousBitmap = $null
    $previousStableBedMean = $null
    $loadingCycle = $false
    $idleSeconds = 0
    $sheetCount = 0
    $maxPeopleBlobs = 0
    $status = "Idle"
    $sheetPresent = $false
    $loadingStartSecond = $null
    $machineRunningSeconds = 0
    $serviceWindowOpen = $false
    $serviceWindowHadLoading = $false
    $sheetCountedInCurrentWindow = $false
    $hadConfirmedRun = $false
    $runningConfirmSeconds = [int]$thresholds.runningConfirmSeconds
    $loadingConfirmSeconds = [int]$thresholds.loadingConfirmSeconds

    foreach ($frame in $frames) {
        $bitmap = [System.Drawing.Bitmap]::new($frame.FullName)
        try {
            $bedRect = Get-ZoneRectangle -Bitmap $bitmap -Zone $Config.zones.bedZone
            $machineRect = Get-ZoneRectangle -Bitmap $bitmap -Zone $Config.zones.machineZone
            $frontRect = Get-ZoneRectangle -Bitmap $bitmap -Zone $Config.zones.frontZone
            $controlRect = Get-ZoneRectangle -Bitmap $bitmap -Zone $Config.zones.controlZone

            $bedStats = Get-BrightnessStats -Bitmap $bitmap -Rect $bedRect
            $machineMotion = Get-FrameDifference -PreviousBitmap $previousBitmap -CurrentBitmap $bitmap -Rect $machineRect
            $frontMotion = Get-FrameDifference -PreviousBitmap $previousBitmap -CurrentBitmap $bitmap -Rect $frontRect
            $controlMotion = Get-FrameDifference -PreviousBitmap $previousBitmap -CurrentBitmap $bitmap -Rect $controlRect
            $operatorMotion = [Math]::Round([Math]::Max($frontMotion, $controlMotion), 3)
            $bedStateChange = if ($null -eq $previousStableBedMean) { 0.0 } else { [Math]::Round([Math]::Abs($bedStats.Mean - $previousStableBedMean), 3) }
            $motionBlobs = Get-MotionBlobCount -PreviousBitmap $previousBitmap -CurrentBitmap $bitmap -Rect $machineRect -PixelThreshold ([double]$thresholds.blobPixelThreshold) -MinBlobCells ([int]$thresholds.blobCellThreshold)
            $sheetPresentNow = Test-SheetPresent -BedVariance $bedStats.Variance -Thresholds $thresholds
            if ($motionBlobs -gt $maxPeopleBlobs) {
                $maxPeopleBlobs = $motionBlobs
            }

            $hasOperatorActivity = $operatorMotion -ge [double]$thresholds.operatorActive
            $isLoadingState = $operatorMotion -ge [double]$thresholds.loadingMotion -or $bedStateChange -ge [double]$thresholds.bedStateChange
            $isMachineRunning = $machineMotion -ge [double]$thresholds.machineRunning

            if ($isMachineRunning) {
                $machineRunningSeconds += 1
            }
            else {
                $machineRunningSeconds = 0
            }

            $runningConfirmed = $machineRunningSeconds -ge $runningConfirmSeconds

            if ($runningConfirmed) {
                if ($serviceWindowOpen -and $serviceWindowHadLoading -and -not $sheetCountedInCurrentWindow) {
                    $sheetCount += 1
                    $sheetCountedInCurrentWindow = $true
                    $events.Add([pscustomobject]@{
                        second = $timeline.Count
                        type = "sheet_processed"
                        description = "One sheet counted after loading/unloading and confirmed machine run."
                    })
                }

                $serviceWindowOpen = $false
                $serviceWindowHadLoading = $false
                $sheetCountedInCurrentWindow = $false
                $hadConfirmedRun = $true
            }
            elseif ($hadConfirmedRun -and -not $serviceWindowOpen) {
                $serviceWindowOpen = $true
                $serviceWindowHadLoading = $false
                $sheetCountedInCurrentWindow = $false
            }

            if ($isLoadingState) {
                if (-not $loadingCycle) {
                    $loadingStartSecond = $timeline.Count
                    $events.Add([pscustomobject]@{
                        second = $timeline.Count
                        type = "loading_started"
                        description = "Sheet handling started."
                    })
                }

                $loadingCycle = $true
                if ($serviceWindowOpen) {
                    $serviceWindowHadLoading = $true
                }
            }
            elseif ($loadingCycle) {
                $elapsedLoadingSeconds = if ($null -ne $loadingStartSecond) { $timeline.Count - $loadingStartSecond } else { 0 }
                $events.Add([pscustomobject]@{
                    second = $timeline.Count
                    type = "loading_finished"
                    description = "Sheet handling settled."
                })
                if ($serviceWindowOpen -and $elapsedLoadingSeconds -ge $loadingConfirmSeconds) {
                    $serviceWindowHadLoading = $true
                }
                $loadingCycle = $false
                $loadingStartSecond = $null
                $previousStableBedMean = $bedStats.Mean
            }
            elseif ($null -eq $previousStableBedMean) {
                $previousStableBedMean = $bedStats.Mean
            }
            elseif (-not $isMachineRunning -and -not $hasOperatorActivity) {
                $previousStableBedMean = [Math]::Round((($previousStableBedMean * 0.8) + ($bedStats.Mean * 0.2)), 3)
            }

            if ($isMachineRunning -or $hasOperatorActivity -or $loadingCycle) {
                $idleSeconds = 0
            }
            else {
                $idleSeconds += 1
                if ($idleSeconds -eq [int]$Config.idleStopSeconds) {
                    $events.Add([pscustomobject]@{
                        second = $timeline.Count
                        type = "unproductive_stop"
                        description = "No machine or operator activity for 120 seconds."
                    })
                }
            }

            if ($motionBlobs -gt [int]$Config.unknownPersonThreshold) {
                $events.Add([pscustomobject]@{
                    second = $timeline.Count
                    type = "unknown_person"
                    description = "More than two moving figures detected near the machine."
                })
            }

            $status = Get-StatusLabel -MachineMotion $machineMotion -OperatorMotion $operatorMotion -BedStateChange $bedStateChange -Thresholds $thresholds -InLoadingCycle:$loadingCycle -IdleSeconds $idleSeconds
            $timeline.Add([pscustomobject]@{
                second = $timeline.Count
                status = $status
                machineMotion = $machineMotion
                operatorMotion = $operatorMotion
                bedStateChange = $bedStateChange
                sheetPresent = $sheetPresentNow
                movingBlobs = $motionBlobs
                idleSeconds = $idleSeconds
            })
            $sheetPresent = $sheetPresentNow

            if (-not $loadingCycle -and -not $hasOperatorActivity -and -not $isMachineRunning) {
                $previousStableBedMean = [Math]::Round((($previousStableBedMean * 0.9) + ($bedStats.Mean * 0.1)), 3)
            }
        }
        finally {
            if ($null -ne $previousBitmap) {
                $previousBitmap.Dispose()
            }

            $previousBitmap = $bitmap
        }
    }

    if ($null -ne $previousBitmap) {
        $previousBitmap.Dispose()
    }

    return [pscustomobject]@{
        fileName = $Video.Name
        fullPath = $Video.FullName
        durationSeconds = $timeline.Count
        analyzedAt = (Get-Date).ToString("s")
        sheetCount = $sheetCount
        maxMovingBlobs = $maxPeopleBlobs
        finalStatus = $status
        events = $events
        timeline = $timeline
    }
}

if (-not (Test-Path $ConfigPath)) {
    throw "Config file not found: $ConfigPath"
}

$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
foreach ($folder in @($config.outputFolder, $config.tempFolder)) {
    if (-not (Test-Path $folder)) {
        New-Item -ItemType Directory -Path $folder | Out-Null
    }
}

$videos = @(Get-ChildItem $config.sampleFolder -Filter *.mp4 | Sort-Object Name)
if ($videos.Count -eq 0) {
    throw "No MP4 files found in $($config.sampleFolder)."
}

$videoResults = @(
foreach ($video in $videos) {
    Analyze-Video -Video $video -Config $config
}
)

$totalSheets = ($videoResults | Measure-Object -Property sheetCount -Sum).Sum
$analysis = [pscustomobject]@{
    generatedAt = (Get-Date).ToString("s")
    shiftResetTime = $config.shiftResetTime
    idleStopSeconds = $config.idleStopSeconds
    sampleFolder = $config.sampleFolder
    totalSheets = $totalSheets
    videos = @($videoResults)
}

$analysisPath = Join-Path $config.outputFolder "analysis.json"
$analysis | ConvertTo-Json -Depth 8 | Set-Content -Path $analysisPath -Encoding UTF8
Write-Host "Analysis written to $analysisPath"
