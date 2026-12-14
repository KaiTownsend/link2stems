<#
StemTools setup
===============
Sets up four commands that work from any cmd window:

  audiodownload <link>   best audio from a YouTube link, as WAV
  videodownload <link>   H.264 / AAC MP4 (up to 1080p)
  stemsplit [name|path]  split a song into 8 stems (Drums, Bass, Vocals, Keys,
                         Guitar, Orchestra, Synth, Other)
  stemdownload <link>    audiodownload, then stemsplit

What it installs if missing: yt-dlp, ffmpeg and deno (through winget),
Ultimate Vocal Remover 6 and six separation models (about 3 GB in total).
Nothing needs administrator rights. Running it again updates an existing
install: it starts from the folders already in use and only downloads what
is new.

Run it straight from the web (this opens the setup window):
  powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/KaiTownsend/stemtools-setup/main/windows/StemTools-Setup-Windows.ps1 | iex"
Or from a saved copy, without the window:
  powershell -ExecutionPolicy Bypass -File StemTools-Setup-Windows.ps1 -NoGui `
      -AudioDir D:\a -VideoDir D:\v -StemsDir D:\s -BinDir C:\tools
Add -DryRun to see what it would do without changing anything.
#>
param(
    [string]$AudioDir = 'C:\StemTools\audio',
    [string]$VideoDir = 'C:\StemTools\video',
    [string]$StemsDir = 'C:\StemTools\stems',
    [string]$BinDir   = 'C:\StemTools\bin',
    [switch]$NoGui,
    [switch]$DryRun,
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- settings ---
$UvrVersion   = 'v6.0.1'   # the version this setup was tested with
$UvrReleases  = "https://github.com/Anjok07/ultimatevocalremovergui/releases/download/$UvrVersion"
$UvrDefault   = Join-Path $env:LOCALAPPDATA 'Programs\Ultimate Vocal Remover 6'
$UvrUninstKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{744FA7A0-2DC3-4C20-96A6-211B09B8E5DC}_is1'

# File names are the ones UVR expects; links come from UVR's own Download Center lists.
$Models = [ordered]@{
    'model_scnet_ep_54_sdr_9.8051.ckpt' = 'https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.13/model_scnet_ep_54_sdr_9.8051.ckpt'
    'xlance_key_mss.ckpt'               = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/key_mss.pth'
    'xlance_gtr_mss.ckpt'               = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/gtr_mss.pth'
    'xlance_orch_mss.ckpt'              = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss.pth'
    'xlance_orch_mss1.ckpt'             = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss1.pth'
    'xlance_syn_mss1.ckpt'              = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/syn_mss1.pth'
}

# Updating: when StemTools is already set up on this PC, start from its folders
# (anything given on the command line still wins).
$script:Updating = $false
try {
    $existing = Get-Command 'stemsplit.cmd' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) {
        $oldBin = Split-Path -Parent $existing.Source
        $old = Get-Content -LiteralPath (Join-Path $oldBin 'stemtools.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $PSBoundParameters.ContainsKey('AudioDir') -and $old.audioDir) { $AudioDir = $old.audioDir }
        if (-not $PSBoundParameters.ContainsKey('VideoDir') -and $old.videoDir) { $VideoDir = $old.videoDir }
        if (-not $PSBoundParameters.ContainsKey('StemsDir') -and $old.stemsDir) { $StemsDir = $old.stemsDir }
        if (-not $PSBoundParameters.ContainsKey('BinDir')) { $BinDir = $oldBin }
        $script:Updating = $true
    }
}
catch { $script:Updating = $false }

# ----------------------------------------------------------------- helpers ---
$script:LogBox = $null

function Write-Log([string]$msg) {
    if ($script:LogBox) {
        $script:LogBox.AppendText("$msg`r`n")
        [System.Windows.Forms.Application]::DoEvents()
    }
    else { Write-Host $msg }
}

# Runs a program hidden and waits for it, keeping the window responsive.
function Invoke-Wait([string]$exe, [string]$arguments) {
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $null = $p.Handle   # keeps the exit code readable after the process ends
    while (-not $p.HasExited) {
        if ($script:LogBox) { [System.Windows.Forms.Application]::DoEvents() }
        Start-Sleep -Milliseconds 150
    }
    return $p.ExitCode
}

function Get-File([string]$url, [string]$dest) {
    $code = Invoke-Wait 'curl.exe' "-L --fail -sS -o `"$dest`" `"$url`""
    if ($code -ne 0) { throw "Download failed ($code): $url" }
}

function Test-Tool([string]$name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

# Picks up PATH changes made by installers without needing a new window.
function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Install-WingetTool([string]$command, [string]$wingetId) {
    if (Test-Tool $command) { Write-Log "  ${command}: already installed"; return }
    if ($DryRun) { Write-Log "  ${command}: MISSING, would install $wingetId with winget"; return }
    if (-not (Test-Tool 'winget')) {
        throw "winget was not found. Install 'App Installer' from the Microsoft Store, then run this setup again."
    }
    Write-Log "  ${command}: installing $wingetId ..."
    $code = Invoke-Wait 'winget' "install --id $wingetId -e --silent --accept-source-agreements --accept-package-agreements"
    Update-SessionPath
    if (-not (Test-Tool $command)) { throw "$command still not found after winget finished (exit code $code)." }
    Write-Log "  ${command}: installed"
}

function Get-UvrCli {
    $dirs = @($UvrDefault)
    $key = Get-ItemProperty -Path $UvrUninstKey -ErrorAction SilentlyContinue
    if ($key -and $key.InstallLocation) { $dirs += $key.InstallLocation }
    foreach ($d in $dirs) {
        $cli = Join-Path $d 'UVR_CLI.exe'
        if (Test-Path -LiteralPath $cli) { return $cli }
    }
    return $null
}

# UVR ships one build per graphics card family; returns the files of the right one.
function Get-UvrBuild {
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $all = $gpus -join ' | '
    $v = $UvrVersion
    if ($all -match 'RTX\s*50\d\d') {
        return @{ Name = 'NVIDIA RTX 50 series'; Files = @("UVR_${v}_RTX50_setup.exe", "UVR_${v}_RTX50_setup-1.bin") }
    }
    if ($all -match 'NVIDIA') {
        return @{ Name = 'NVIDIA'; Files = @("UVR_${v}_setup.exe") }
    }
    if ($all -match 'Radeon.*RX\s*[79]\d\d\d') {
        return @{ Name = 'AMD Radeon RX 7000 / 9000'; Files = @("UVR_${v}_AMD_setup.exe", "UVR_${v}_AMD_setup-1.bin", "UVR_${v}_AMD_setup-2.bin") }
    }
    if ($all -match 'Radeon|Intel.*Arc') {
        return @{ Name = 'DirectML (older AMD, Intel Arc)'; Files = @("UVR_${v}_DirectML_setup.exe") }
    }
    return @{ Name = 'standard (no supported graphics card found, will run on the CPU and be slow)'; Files = @("UVR_${v}_setup.exe") }
}

function Install-Uvr {
    $cli = Get-UvrCli
    if ($cli) { Write-Log "  UVR: already installed"; return $cli }
    $build = Get-UvrBuild
    if ($DryRun) {
        Write-Log "  UVR: MISSING, would install the $($build.Name) build: $($build.Files -join ', ')"
        return $null
    }
    $tmp = Join-Path $env:TEMP ('stemtools-uvr-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        Write-Log "  UVR: downloading the $($build.Name) build (about 2 GB, this takes a while) ..."
        Get-File "$UvrReleases/SHA256SUMS.txt" (Join-Path $tmp 'SHA256SUMS.txt')
        $sums = @{}
        foreach ($line in Get-Content -LiteralPath (Join-Path $tmp 'SHA256SUMS.txt')) {
            $parts = $line.Trim() -split '\s+', 2
            if ($parts.Count -eq 2) { $sums[$parts[1].Trim()] = $parts[0].Trim().ToUpper() }
        }
        foreach ($f in $build.Files) {
            Write-Log "       $f"
            $dest = Join-Path $tmp $f
            Get-File "$UvrReleases/$f" $dest
            $hash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToUpper()
            if (-not $sums.ContainsKey($f) -or $sums[$f] -ne $hash) { throw "Checksum mismatch for $f. Nothing was installed." }
        }
        Write-Log "  UVR: checksums match, installing ..."
        $setup = Join-Path $tmp $build.Files[0]
        $code = Invoke-Wait $setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'
        $cli = Get-UvrCli
        if (-not $cli) { throw "UVR was not found after its installer finished (exit code $code)." }
        Write-Log "  UVR: installed"
        return $cli
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Install-Models([string]$cli) {
    if (-not $cli) { Write-Log "  models: would download $($Models.Count) models"; return }
    $dest = Join-Path (Split-Path -Parent $cli) 'models\MDX_Net_Models'
    foreach ($name in $Models.Keys) {
        $out = Join-Path $dest $name
        if (Test-Path -LiteralPath $out) { Write-Log "  model ${name}: already there"; continue }
        if ($DryRun) { Write-Log "  model ${name}: MISSING, would download"; continue }
        Write-Log "  model ${name}: downloading ..."
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        Get-File $Models[$name] "$out.part"
        Move-Item -LiteralPath "$out.part" -Destination $out -Force
    }
}

function Add-ToUserPath([string]$dir) {
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($current -split ';' | Where-Object { $_ })
    $want = $dir.TrimEnd('\')
    if ($entries | Where-Object { $_.TrimEnd('\') -ieq $want }) { Write-Log "  PATH: already contains $dir"; return }
    if ($DryRun) { Write-Log "  PATH: would add $dir"; return }
    [Environment]::SetEnvironmentVariable('Path', (($entries + $dir) -join ';'), 'User')
    Write-Log "  PATH: added $dir"
}

# ------------------------------------------------- the files that get written ---
$ToolScript = @'
# StemTools: audiodownload / videodownload / stemsplit / stemdownload
# Written by StemTools-Setup. Folders are read from stemtools.config.json beside this file.
param([string]$Command, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)

$cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'stemtools.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
# --synth (stemsplit and stemdownload): find the Synth before the Orchestra.
$synthFirst = @($Rest) -contains '--synth'
$Rest = @($Rest | Where-Object { $_ -ne '--synth' })
$arg = (($Rest -join ' ').Trim()).Trim('"')
$audioExt = '.wav', '.flac', '.mp3', '.m4a', '.aiff', '.aif', '.ogg', '.opus'

# The separation chain. Every step keeps its remainder, so the eight stems still
# add up to the original mix:
#   1. a 4-stem model takes out Drums, Bass and Vocals
#   2. melodic sounds that leaked into the Drums are moved back into the remainder
#   3. Keys, then Guitar, are pulled out of the remainder
#   4. Synth is found with the 48 kHz models: orchestra first, then synth from
#      what is left (the other way round, the synth model takes the strings too)
#   5. Orchestra is taken from "remainder minus Synth" with the 44.1 kHz
#      orchestra model, which sounds clearer; whatever is left is Other
# The synth and orchestra models both take most of what they are given, so the
# one that goes first wins. With --synth, for songs that are mostly synths, steps
# 4 and 5 become: Synth straight from the remainder, then Orchestra and Other.
$models = @{
    FourStem      = '4S-SCNet-XL-ZFTurbo'
    Keys          = 'xlance_key_mss.ckpt'
    Guitar        = 'xlance_gtr_mss.ckpt'
    Orchestra     = 'xlance_orch_mss.ckpt'
    OrchestraFind = 'xlance_orch_mss1.ckpt'
    SynthFind     = 'xlance_syn_mss1.ckpt'
}

function Stop-WithError([string]$msg) { Write-Host $msg -ForegroundColor Red; exit 1 }

# With no link after the command, ask for it. A pasted answer is read as plain
# text, so a link containing "&" is safe (after the command, cmd cuts the line there).
function Get-Link {
    if ($arg) { return $arg }
    $typed = (Read-Host 'Paste the link and press Enter').Trim().Trim('"')
    if (-not $typed) { Stop-WithError 'No link given.' }
    $typed
}

function Get-Audio([string]$url) {
    New-Item -ItemType Directory -Force -Path $cfg.audioDir | Out-Null
    # yt-dlp writes the saved file's path here, so stemdownload splits this song
    # even when it was downloaded before and is not the newest file in the folder.
    $pathFile = Join-Path $env:TEMP ('stemtools-' + [guid]::NewGuid().ToString('N') + '.txt')
    yt-dlp --no-playlist --no-mtime -f 'bestaudio/best' -x --audio-format wav --print-to-file 'after_move:filepath' $pathFile -o (Join-Path $cfg.audioDir '%(title)s.%(ext)s') $url
    $code = $LASTEXITCODE
    $script:LastAudio = $null
    if (Test-Path -LiteralPath $pathFile) {
        $script:LastAudio = @(Get-Content -LiteralPath $pathFile -Encoding UTF8 | Where-Object { $_.Trim() })[-1]
        Remove-Item -LiteralPath $pathFile -Force -ErrorAction SilentlyContinue
    }
    if ($code -ne 0) { Stop-WithError 'Download failed.' }
    Write-Host ''
    Write-Host "Saved to: $($cfg.audioDir)"
}

function Get-Video([string]$url) {
    New-Item -ItemType Directory -Force -Path $cfg.videoDir | Out-Null
    yt-dlp --no-playlist --no-mtime -S 'vcodec:h264,res,fps,acodec:m4a' --merge-output-format mp4 -o (Join-Path $cfg.videoDir '%(title)s.%(ext)s') $url
    if ($LASTEXITCODE -ne 0) { Stop-WithError 'Download failed.' }
    Write-Host ''
    Write-Host "Saved to: $($cfg.videoDir)"
}

# Nothing = newest file in the audio folder; a full path = that file;
# anything else = newest file in the audio folder whose name contains it.
function Resolve-Song([string]$query) {
    if ($query -and (Test-Path -LiteralPath $query -PathType Leaf)) { return Get-Item -LiteralPath $query }
    $found = @(Get-ChildItem -LiteralPath $cfg.audioDir -File -ErrorAction SilentlyContinue |
        Where-Object { $audioExt -contains $_.Extension.ToLower() } |
        Sort-Object LastWriteTime -Descending)
    if ($query) {
        $needle = $query.ToLower()
        $found = @($found | Where-Object { $_.Name.ToLower().Contains($needle) })
        if ($found.Count -eq 0) { Stop-WithError "No file in $($cfg.audioDir) has '$query' in its name." }
    }
    elseif ($found.Count -eq 0) { Stop-WithError "No audio files found in $($cfg.audioDir)." }
    return $found[0]
}

function Split-Song($file) {
    $uvr = $cfg.uvrCli
    if (-not (Test-Path -LiteralPath $uvr)) { Stop-WithError "UVR was not found at: $uvr" }
    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) { Stop-WithError 'ffmpeg was not found. Run the StemTools setup again.' }

    $base = $file.BaseName
    $out  = Join-Path $cfg.stemsDir $base
    $work = Join-Path $env:TEMP ('stemsplit-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $work, $out | Out-Null
    $started = Get-Date

    # 32-bit float keeps the in-between files from clipping.
    function Invoke-Model($model, $inputPath, $outDir) {
        & $uvr separate --method mdx --model $model --output $outDir --format WAV --defaults --set 'wav_type_set=32-bit Float' $inputPath 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { Stop-WithError "Model '$model' failed." }
    }
    function Get-StemFile($dir, $stem) {
        $f = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name.EndsWith("_($stem).wav") })
        if ($f.Count -ne 1) { Stop-WithError "Expected one '$stem' file in $dir, found $($f.Count)." }
        $f[0]
    }
    function Save-Stem($fileItem, $stem) {
        Move-Item -LiteralPath $fileItem.FullName -Destination (Join-Path $out "$base ($stem).wav") -Force
    }

    # Adds two files of the same length, or subtracts the second from the first.
    # (amix ignores the sign of a weight, so to subtract, the second file is inverted first.)
    function Merge-Audio($first, $second, [bool]$subtract, $outPath) {
        $graph = 'amix=inputs=2:normalize=0'
        if ($subtract) { $graph = "[1:a]aeval='-val(ch)':c=same[inverted];[0:a][inverted]$graph" }
        & ffmpeg -v error -y -i $first -i $second -filter_complex $graph -c:a pcm_f32le $outPath
        if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not combine two files.' }
        Get-Item -LiteralPath $outPath
    }
    function Invoke-Step($number, $label, $model, $inputPath) {
        Write-Host "  $number/$stepCount  $label"
        $dir = Join-Path $work "step$number"
        Invoke-Model $model $inputPath $dir
        $dir
    }

    $stepCount = 7
    if ($synthFirst) { $stepCount = 6 }
    try {
        if ($synthFirst) { Write-Host "Splitting (synth first): $($file.Name)" } else { Write-Host "Splitting: $($file.Name)" }
        $d = Invoke-Step 1 'Drums, Bass, Vocals' $models.FourStem $file.FullName
        foreach ($s in 'Bass', 'Vocals') { Save-Stem (Get-StemFile $d $s) $s }
        $drums = Get-StemFile $d 'Drums'
        $rest  = Get-StemFile $d 'Other'

        $d = Invoke-Step 2 'Drums clean-up' $models.Orchestra $drums.FullName
        Save-Stem (Get-StemFile $d 'No Orchestra') 'Drums'
        $rest = Merge-Audio $rest.FullName (Get-StemFile $d 'Orchestra').FullName $false (Join-Path $work 'rest.wav')

        $d = Invoke-Step 3 'Keys' $models.Keys $rest.FullName
        Save-Stem (Get-StemFile $d 'Keys') 'Keys'
        $d = Invoke-Step 4 'Guitar' $models.Guitar (Get-StemFile $d 'No Keys').FullName
        Save-Stem (Get-StemFile $d 'Guitar') 'Guitar'
        $rest = Get-StemFile $d 'No Guitar'

        if ($synthFirst) {
            $d = Invoke-Step 5 'Synth' $models.SynthFind $rest.FullName
            Save-Stem (Get-StemFile $d 'Synthesizer') 'Synth'
            $d = Invoke-Step 6 'Orchestra' $models.Orchestra (Get-StemFile $d 'No Synthesizer').FullName
        }
        else {
            $d = Invoke-Step 5 'Synth (pass 1 of 2)' $models.OrchestraFind $rest.FullName
            $d = Invoke-Step 6 'Synth (pass 2 of 2)' $models.SynthFind (Get-StemFile $d 'No Orchestra').FullName
            $synth = Get-StemFile $d 'Synthesizer'
            $noSynth = Merge-Audio $rest.FullName $synth.FullName $true (Join-Path $work 'no-synth.wav')
            Save-Stem $synth 'Synth'
            $d = Invoke-Step 7 'Orchestra' $models.Orchestra $noSynth.FullName
        }
        Save-Stem (Get-StemFile $d 'Orchestra') 'Orchestra'
        Save-Stem (Get-StemFile $d 'No Orchestra') 'Other'
    }
    finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

    # A stem that is above -40 dB for less than a second in total has nothing in it
    # worth a track: it is folded into Other and its file is not kept.
    function Get-LoudSeconds($path) {
        $text = (& ffmpeg -hide_banner -nostats -i $path -af 'silencedetect=noise=-40dB:d=0.1' -f null - 2>&1 | Out-String)
        $m = [regex]::Match($text, 'Duration: (\d+):(\d+):([\d.]+)')
        if (-not $m.Success) { return [double]::MaxValue }   # could not measure: keep the stem
        [double]$total = [double]$m.Groups[1].Value * 3600 + [double]$m.Groups[2].Value * 60 + [double]$m.Groups[3].Value
        [double]$quiet = 0
        foreach ($x in [regex]::Matches($text, 'silence_duration: ([\d.]+)')) { $quiet += [double]$x.Groups[1].Value }
        $total - $quiet
    }
    $empty = @()
    foreach ($stem in 'Drums', 'Bass', 'Vocals', 'Keys', 'Guitar', 'Synth', 'Orchestra') {
        if ((Get-LoudSeconds (Join-Path $out "$base ($stem).wav")) -lt 1.0) { $empty += $stem }
    }
    if ($empty.Count -gt 0) {
        $other  = Join-Path $out "$base (Other).wav"
        $merged = Join-Path $out "$base (Other).merging.wav"
        $inputs = @('-i', $other)
        foreach ($stem in $empty) { $inputs += '-i'; $inputs += (Join-Path $out "$base ($stem).wav") }
        & ffmpeg -v error -y @inputs -filter_complex "amix=inputs=$($empty.Count + 1):normalize=0" -c:a pcm_f32le $merged
        if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not fold the empty stems into Other.' }
        Move-Item -LiteralPath $merged -Destination $other -Force
        foreach ($stem in $empty) {
            $path = Join-Path $out "$base ($stem).wav"
            Remove-Item -LiteralPath $path, "$path.asd" -Force -ErrorAction SilentlyContinue
        }
        Write-Host "  Nothing in: $($empty -join ', ') (folded into Other)"
    }

    # The untouched song goes next to its stems. "#" sorts ahead of letters and
    # digits, so it stays at the top of the folder when sorted by name.
    Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $out "# Full Song - $base$($file.Extension)") -Force

    $secs = [int]((Get-Date) - $started).TotalSeconds
    Write-Host ''
    Write-Host "Done in $secs s. Stems saved to: $out"
    if (-not $env:STEMSPLIT_NOOPEN) { Start-Process explorer.exe -ArgumentList "`"$out`"" }
}

switch ($Command) {
    'audio' { Get-Audio (Get-Link) }
    'video' { Get-Video (Get-Link) }
    'split' { Split-Song (Resolve-Song $arg) }
    'stemdownload' {
        Get-Audio (Get-Link)
        if (-not $script:LastAudio -or -not (Test-Path -LiteralPath $script:LastAudio -PathType Leaf)) {
            Stop-WithError 'The download finished but its file could not be found, so nothing was split.'
        }
        Split-Song (Get-Item -LiteralPath $script:LastAudio)
    }
    default { Stop-WithError 'Commands: audiodownload, videodownload, stemsplit, stemdownload' }
}
'@

# Each command is a tiny .cmd that hands everything typed after it to the script above.
$Wrappers = @{
    'audiodownload.cmd' = 'audio'
    'videodownload.cmd' = 'video'
    'stemsplit.cmd'     = 'split'
    'stemdownload.cmd'  = 'stemdownload'
}

function Write-Commands([string]$cli) {
    if ($DryRun) { Write-Log "  commands: would write $($Wrappers.Count) commands to $BinDir"; return }
    New-Item -ItemType Directory -Force -Path $BinDir, $AudioDir, $VideoDir, $StemsDir | Out-Null

    [IO.File]::WriteAllText((Join-Path $BinDir 'stemtools.ps1'), $ToolScript, (New-Object Text.UTF8Encoding($true)))

    $config = [ordered]@{ audioDir = $AudioDir; videoDir = $VideoDir; stemsDir = $StemsDir; uvrCli = $cli } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $BinDir 'stemtools.config.json'), $config, (New-Object Text.UTF8Encoding($false)))

    foreach ($name in $Wrappers.Keys) {
        $body = "@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0stemtools.ps1`" $($Wrappers[$name]) %*`r`n"
        [IO.File]::WriteAllText((Join-Path $BinDir $name), $body, [Text.Encoding]::ASCII)
    }
    Write-Log "  commands: written to $BinDir"
}

# ------------------------------------------------------------------- setup ---
function Invoke-Setup {
    if ($DryRun) { Write-Log 'DRY RUN: nothing will be changed.' }
    if ($script:Updating) { Write-Log 'StemTools is already set up here: updating it.' }
    Write-Log "Folders"
    Write-Log "  audio    $AudioDir"
    Write-Log "  video    $VideoDir"
    Write-Log "  stems    $StemsDir"
    Write-Log "  commands $BinDir"

    Write-Log "Download tools"
    Install-WingetTool 'yt-dlp' 'yt-dlp.yt-dlp'
    Install-WingetTool 'ffmpeg' 'Gyan.FFmpeg'
    # yt-dlp needs a JavaScript runtime for YouTube, and deno is the one it uses
    # without extra options (Node.js alone leaves it warning about missing formats).
    Install-WingetTool 'deno' 'DenoLand.Deno'

    Write-Log "Stem separator"
    $cli = Install-Uvr
    Install-Models $cli

    Write-Log "Commands"
    Write-Commands $cli
    Add-ToUserPath $BinDir

    Write-Log ''
    if ($DryRun) { Write-Log 'Dry run finished.' }
    else { Write-Log 'All done. Open a NEW cmd window and try:  stemdownload <link>' }
}

# --------------------------------------------------------------------- GUI ---
function New-SetupForm {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'StemTools Setup'
    $form.ClientSize = New-Object System.Drawing.Size(640, 520)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12)
    $intro.Size = New-Object System.Drawing.Size(608, 54)
    $intro.Text = "Sets up the audiodownload, videodownload, stemsplit and stemdownload commands. " +
                  "Installs yt-dlp, ffmpeg, Ultimate Vocal Remover 6 and its models if they are missing " +
                  "(about 3 GB of downloads on a fresh PC). Choose where things go:"
    $form.Controls.Add($intro)

    $rows = @(
        @{ Label = 'Downloaded audio'; Value = $AudioDir },
        @{ Label = 'Downloaded video'; Value = $VideoDir },
        @{ Label = 'Stems';            Value = $StemsDir },
        @{ Label = 'Commands';         Value = $BinDir }
    )
    $script:Boxes = @()
    $y = 74
    foreach ($row in $rows) {
        $label = New-Object System.Windows.Forms.Label
        $label.Location = New-Object System.Drawing.Point(16, ($y + 3))
        $label.Size = New-Object System.Drawing.Size(120, 20)
        $label.Text = $row.Label
        $form.Controls.Add($label)

        $box = New-Object System.Windows.Forms.TextBox
        $box.Location = New-Object System.Drawing.Point(140, $y)
        $box.Size = New-Object System.Drawing.Size(394, 23)
        $box.Text = $row.Value
        $form.Controls.Add($box)
        $script:Boxes += $box

        $browse = New-Object System.Windows.Forms.Button
        $browse.Location = New-Object System.Drawing.Point(542, ($y - 1))
        $browse.Size = New-Object System.Drawing.Size(82, 25)
        $browse.Text = 'Browse...'
        $browse.Tag = $box
        $browse.Add_Click({
            $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
            $dialog.SelectedPath = $this.Tag.Text
            if ($dialog.ShowDialog() -eq 'OK') { $this.Tag.Text = $dialog.SelectedPath }
        })
        $form.Controls.Add($browse)
        $y += 32
    }

    $log = New-Object System.Windows.Forms.TextBox
    $log.Location = New-Object System.Drawing.Point(16, ($y + 6))
    $log.Size = New-Object System.Drawing.Size(608, 250)
    $log.Multiline = $true
    $log.ReadOnly = $true
    $log.ScrollBars = 'Vertical'
    $log.Font = New-Object System.Drawing.Font('Consolas', 9)
    $form.Controls.Add($log)

    $install = New-Object System.Windows.Forms.Button
    $install.Location = New-Object System.Drawing.Point(434, 480)
    $install.Size = New-Object System.Drawing.Size(92, 28)
    $install.Text = if ($script:Updating) { 'Update' } else { 'Install' }
    $form.Controls.Add($install)
    $form.AcceptButton = $install

    $close = New-Object System.Windows.Forms.Button
    $close.Location = New-Object System.Drawing.Point(532, 480)
    $close.Size = New-Object System.Drawing.Size(92, 28)
    $close.Text = 'Close'
    $close.Add_Click({ $script:Form.Close() })
    $form.Controls.Add($close)

    $install.Add_Click({
        $script:AudioDir = $script:Boxes[0].Text.Trim()
        $script:VideoDir = $script:Boxes[1].Text.Trim()
        $script:StemsDir = $script:Boxes[2].Text.Trim()
        $script:BinDir   = $script:Boxes[3].Text.Trim()
        if (@($script:AudioDir, $script:VideoDir, $script:StemsDir, $script:BinDir) -contains '') {
            [System.Windows.Forms.MessageBox]::Show('Please fill in all four folders.', 'StemTools Setup') | Out-Null
            return
        }
        $script:InstallButton.Enabled = $false
        $script:LogBox.Clear()
        try { Invoke-Setup }
        catch { Write-Log ''; Write-Log "ERROR: $($_.Exception.Message)" }
        finally { $script:InstallButton.Enabled = $true }
    })

    # Click handlers run after this function has returned, so they reach the
    # controls through script-level variables.
    $script:Form = $form
    $script:InstallButton = $install
    $script:LogBox = $log
    return $form
}

# -------------------------------------------------------------------- main ---
if ($SelfTest) {
    $form = New-SetupForm
    # Opens the window briefly, presses Install in dry-run mode and prints the log.
    $DryRun = $true
    $form.Show()
    $script:InstallButton.PerformClick()
    $script:LogBox.Text
    $form.Close()
    return
}

if ($NoGui -or $DryRun) {
    Invoke-Setup
}
else {
    $form = New-SetupForm
    [void]$form.ShowDialog()
}
