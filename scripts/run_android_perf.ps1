<#
.SYNOPSIS
Reproducible Android profile-mode 50-swipe performance benchmark for MediaFlow Demo.

.DESCRIPTION
Runs the standardized 50-swipe (29 down + 21 up) + 30s memory-settle flow in Flutter
profile mode (`--dart-define=PERF_TRACE=true`), capturing:
- Pure swipe-window FrameTiming (build/raster P50/P90/P99 and >budget %)
- Preload-hit vs preload-miss first-frame latency
- PSS memory before swipes, right after 50 swipes, and after 30s idle settle
- Max concurrent ExoPlayerImpl instances from logcat
- Optional CPU+GPU lowest-frequency cap simulation with continuous 0.5s readback
  monitoring and guaranteed restoration in `finally`.
#>
param(
  [string]$DeviceSerial = "",
  [ValidateSet("normal", "throttled", "both")]
  [string]$Mode = "both",
  [ValidateSet("true", "false")]
  [string]$EnablePreload = "true",
  [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ClientDir = Join-Path $RepoRoot "client"
$ServerDir = Join-Path $RepoRoot "server"

if (-not $DeviceSerial) {
  $attached = @(& adb devices | Select-Object -Skip 1 | Where-Object { $_ -match "^(\S+)\s+device\b" } | ForEach-Object { $Matches[1] })
  if ($attached.Count -eq 0) {
    throw "No connected Android device found. Connect a device or pass -DeviceSerial <serial>."
  }
  if ($attached.Count -gt 1) {
    throw "Multiple Android devices connected ($($attached.Count)). Pass -DeviceSerial <serial> explicitly."
  }
  $DeviceSerial = $attached[0]
}

$model = (& adb -s $DeviceSerial shell getprop ro.product.model).Trim()
$androidVer = (& adb -s $DeviceSerial shell getprop ro.build.version.release).Trim()
Write-Output "Target device model=$model (Android $androidVer), EnablePreload=$EnablePreload, Mode=$Mode"

$preloadFlag = $EnablePreload.ToLower()
$apkPath = Join-Path $ClientDir "build\app\outputs\flutter-apk\app-profile.apk"

if (-not $SkipBuild) {
  Push-Location $ClientDir
  try {
    Write-Output "Building profile APK (PERF_TRACE=true, ENABLE_PRELOAD=$preloadFlag) ..."
    & flutter build apk --profile --target-platform android-arm64 `
      --dart-define=API_BASE_URL=http://127.0.0.1:8090 `
      --dart-define=PERF_TRACE=true `
      --dart-define=ENABLE_PRELOAD=$preloadFlag
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk failed ($LASTEXITCODE)" }
  } finally {
    Pop-Location
  }
}

$venvPy = Join-Path $ServerDir ".venv\Scripts\python.exe"
$pythonExe = if (Test-Path $venvPy) { $venvPy } else { "python" }

$startedServer = $null
$portBusy = Get-NetTCPConnection -State Listen -LocalPort 8090 -ErrorAction SilentlyContinue
if (-not $portBusy) {
  $startedServer = Start-Process -FilePath $pythonExe -ArgumentList "-m","app.main" `
    -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden
  Start-Sleep -Seconds 2
}

function Invoke-SwipeRun {
  param(
    [string]$Label,
    [string]$ExpectedCapPattern = ""
  )

  Write-Output "================ $Label (PRELOAD=$preloadFlag) ================"
  & adb -s $DeviceSerial shell am force-stop io.example.mediaflow_demo
  & adb -s $DeviceSerial logcat -c

  $monProc = $null
  if ($ExpectedCapPattern) {
    $shScript = @'
rm -f /data/local/tmp/mf_freq.log
for i in $(seq 1 260); do
  p=""
  for d in /sys/devices/system/cpu/cpufreq/policy*; do
    name="${d##*/}"
    val=$(cat "$d/scaling_max_freq")
    p="${p}${name}=${val};"
  done
  g1=$(cat /sys/class/kgsl/kgsl-3d0/max_gpuclk 2>/dev/null)
  g2=$(cat /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null)
  echo "s=${i};${p}gpu_clk=${g1};gpu_df=${g2}" >> /data/local/tmp/mf_freq.log
  sleep 0.5
done
'@ -replace "`r`n", "`n"
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($shScript))
    & adb -s $DeviceSerial shell "echo $b64 | base64 -d > /data/local/tmp/mf_mon.sh && chmod 755 /data/local/tmp/mf_mon.sh"
    $monProc = Start-Process -FilePath "adb" -ArgumentList "-s",$DeviceSerial,"shell","sh /data/local/tmp/mf_mon.sh" -PassThru -WindowStyle Hidden
  }

  try {
    & adb -s $DeviceSerial shell "input keyevent 224; wm dismiss-keyguard; am start -W -n io.example.mediaflow_demo/com.ryanheise.audioservice.AudioServiceActivity" |
      Select-String -Pattern "Status|TotalTime" | ForEach-Object { Write-Output $_.Line }
    Start-Sleep -Seconds 5

    $pssBefore = (& adb -s $DeviceSerial shell dumpsys meminfo io.example.mediaflow_demo | Select-String -Pattern "TOTAL PSS:" | Select-Object -First 1).Line.Trim()
    Write-Output "$Label MEM_BEFORE: $pssBefore"

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    for ($i = 1; $i -le 29; $i++) {
      & adb -s $DeviceSerial shell input swipe 632 2100 632 500 150
      Start-Sleep -Milliseconds 160
    }
    for ($i = 1; $i -le 21; $i++) {
      & adb -s $DeviceSerial shell input swipe 632 500 632 2100 150
      Start-Sleep -Milliseconds 160
    }
    $sw.Stop()
    Write-Output "$Label SWIPES_GESTURE_MS=$($sw.ElapsedMilliseconds)"

    # Wait up to 4.5s for 50th swipe video ready + PERF_WINDOW_DONE flush
    Start-Sleep -Seconds 5
    $pssAfter = (& adb -s $DeviceSerial shell dumpsys meminfo io.example.mediaflow_demo | Select-String -Pattern "TOTAL PSS:" | Select-Object -First 1).Line.Trim()
    Write-Output "$Label MEM_AFTER: $pssAfter"

    Start-Sleep -Seconds 30
    $pss30 = (& adb -s $DeviceSerial shell dumpsys meminfo io.example.mediaflow_demo | Select-String -Pattern "TOTAL PSS:" | Select-Object -First 1).Line.Trim()
    Write-Output "$Label MEM_AFTER_30S: $pss30"
  } finally {
    if ($monProc) {
      Stop-Process -Id $monProc.Id -Force -ErrorAction SilentlyContinue
      $monLines = @(& adb -s $DeviceSerial shell "cat /data/local/tmp/mf_freq.log 2>/dev/null; rm -f /data/local/tmp/mf_freq.log /data/local/tmp/mf_mon.sh" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "^s=" })
      $reverted = @($monLines | Where-Object { $_ -notmatch $ExpectedCapPattern })
      Write-Output "$Label FREQ_MONITOR_SAMPLES=$($monLines.Count) REVERTED_SAMPLES=$($reverted.Count)"
      if ($reverted.Count -gt 0) {
        Write-Output "$Label WARNING_FREQ_REVERTED_SAMPLE=$($reverted[0])"
      }
    }
  }

  & adb -s $DeviceSerial logcat -d -s flutter | Select-String -Pattern "PERF_WINDOW_" | ForEach-Object { Write-Output $_.Line }

  $exoLines = @(& adb -s $DeviceSerial logcat -d -s ExoPlayerImpl)
  $active = New-Object "System.Collections.Generic.HashSet[string]"
  $maxExo = 0
  foreach ($line in $exoLines) {
    if ($line -match "Init ([0-9a-f]+) ") {
      [void]$active.Add($Matches[1])
      if ($active.Count -gt $maxExo) { $maxExo = $active.Count }
    } elseif ($line -match "Release ([0-9a-f]+) ") {
      [void]$active.Remove($Matches[1])
    }
  }
  Write-Output "$Label MAX_EXOPLAYER=$maxExo FINAL_ACTIVE=$($active.Count) EXO_EVENTS=$($exoLines.Count)"
}

$origPolicies = @{}
$origGpuDf = ""
$origGpuClk = ""

try {
  & adb -s $DeviceSerial reverse tcp:8090 tcp:8090 | Out-Null
  & adb -s $DeviceSerial install -r -t $apkPath | Select-Object -Last 1

  $policyList = @(& adb -s $DeviceSerial shell "for d in /sys/devices/system/cpu/cpufreq/policy*; do echo `$d; done" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  foreach ($p in $policyList) {
    $origPolicies[$p] = (& adb -s $DeviceSerial shell "cat $p/scaling_max_freq").Trim()
  }
  $origGpuDf = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null").Trim()
  $origGpuClk = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/max_gpuclk 2>/dev/null").Trim()

  $origSummary = ($origPolicies.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name.Split('/')[-1])=$($_.Value)" }) -join " "
  Write-Output "ORIG_FREQ $origSummary gpu_df=$origGpuDf gpu_clk=$origGpuClk"

  if ($Mode -in @("normal", "both")) {
    Invoke-SwipeRun -Label "NORMAL"
  }

  if ($Mode -in @("throttled", "both")) {
    $expectedParts = @()
    foreach ($p in ($policyList | Sort-Object)) {
      $minVal = (& adb -s $DeviceSerial shell "cat $p/cpuinfo_min_freq").Trim()
      & adb -s $DeviceSerial shell "echo $minVal > $p/scaling_max_freq"
      $rb = (& adb -s $DeviceSerial shell "cat $p/scaling_max_freq").Trim()
      if ($rb -ne $minVal) { throw "Failed to lock $p to $minVal (readback=$rb)" }
      $expectedParts += "$($p.Split('/')[-1])=$minVal"
    }

    $gpuAvail = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/devfreq/available_frequencies 2>/dev/null").Trim()
    $gpuMin = ""
    if ($gpuAvail) {
      $nums = @($gpuAvail -split "\s+" | Where-Object { $_ -match "^\d+$" } | ForEach-Object { [int64]$_ } | Sort-Object)
      if ($nums.Count -gt 0) {
        $gpuMin = "$($nums[0])"
        if ($origGpuDf) { & adb -s $DeviceSerial shell "echo $gpuMin > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq" }
        if ($origGpuClk) { & adb -s $DeviceSerial shell "echo $gpuMin > /sys/class/kgsl/kgsl-3d0/max_gpuclk" }
      }
    }

    $rbSummary = ($policyList | Sort-Object | ForEach-Object { "$($_.Split('/')[-1])=$((& adb -s $DeviceSerial shell "cat $_/scaling_max_freq").Trim())" }) -join " "
    $rbG1 = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/max_gpuclk 2>/dev/null").Trim()
    $rbG2 = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null").Trim()
    Write-Output "THROTTLED_READBACK $rbSummary gpu_clk=$rbG1 gpu_df=$rbG2"

    $pattern = ($expectedParts -join ";") + ";"
    if ($gpuMin) { $pattern += "gpu_clk=$gpuMin;gpu_df=$gpuMin" }
    Invoke-SwipeRun -Label "THROTTLED" -ExpectedCapPattern $pattern
  }
} finally {
  if ($origPolicies.Count -gt 0) {
    foreach ($kv in $origPolicies.GetEnumerator()) {
      & adb -s $DeviceSerial shell "echo $($kv.Value) > $($kv.Key)/scaling_max_freq"
    }
    if ($origGpuDf) { & adb -s $DeviceSerial shell "echo $origGpuDf > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq" }
    if ($origGpuClk) { & adb -s $DeviceSerial shell "echo $origGpuClk > /sys/class/kgsl/kgsl-3d0/max_gpuclk" }

    $restoredSummary = ($origPolicies.Keys | Sort-Object | ForEach-Object { "$($_.Split('/')[-1])=$((& adb -s $DeviceSerial shell "cat $_/scaling_max_freq").Trim())" }) -join " "
    $reG1 = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/max_gpuclk 2>/dev/null").Trim()
    $reG2 = (& adb -s $DeviceSerial shell "cat /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null").Trim()
    Write-Output "RESTORED_READBACK $restoredSummary gpu_clk=$reG1 gpu_df=$reG2"
  }
  & adb -s $DeviceSerial shell am force-stop io.example.mediaflow_demo 2>$null
  & adb -s $DeviceSerial reverse --remove tcp:8090 2>$null
  if ($startedServer) {
    Stop-Process -Id $startedServer.Id -Force -ErrorAction SilentlyContinue
  }
}
