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
Ultimate Vocal Remover 6 and five separation models (about 3 GB in total).
Nothing needs administrator rights.

Run StemTools-Setup-Windows.cmd for the window, or from a shell:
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
    'xlance_syn_mss.ckpt'               = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/syn_mss.pth'
}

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
$arg = (($Rest -join ' ').Trim()).Trim('"')
$audioExt = '.wav', '.flac', '.mp3', '.m4a', '.aiff', '.aif', '.ogg', '.opus'

# The separation chain: a 4-stem model takes out Drums, Bass and Vocals, then each
# model below pulls one instrument out of what is left. Every step keeps its
# remainder, so the eight stems still add up to the original mix.
$fourStem = '4S-SCNet-XL-ZFTurbo'
$steps = @(
    @{ Model = 'xlance_key_mss.ckpt';  Stem = 'Keys';      UvrStem = 'Keys';        UvrRest = 'No Keys' },
    @{ Model = 'xlance_gtr_mss.ckpt';  Stem = 'Guitar';    UvrStem = 'Guitar';      UvrRest = 'No Guitar' },
    @{ Model = 'xlance_orch_mss.ckpt'; Stem = 'Orchestra'; UvrStem = 'Orchestra';   UvrRest = 'No Orchestra' },
    @{ Model = 'xlance_syn_mss.ckpt';  Stem = 'Synth';     UvrStem = 'Synthesizer'; UvrRest = 'No Synthesizer' }
)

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

    try {
        $total = $steps.Count + 1
        Write-Host "Splitting: $($file.Name)"
        Write-Host "  1/$total  Drums, Bass, Vocals"
        $d0 = Join-Path $work 'step1'
        Invoke-Model $fourStem $file.FullName $d0
        foreach ($s in 'Drums', 'Bass', 'Vocals') { Save-Stem (Get-StemFile $d0 $s) $s }
        $remainder = Get-StemFile $d0 'Other'

        $i = 2
        foreach ($step in $steps) {
            Write-Host "  $i/$total  $($step.Stem)"
            $dir = Join-Path $work "step$i"
            Invoke-Model $step.Model $remainder.FullName $dir
            Save-Stem (Get-StemFile $dir $step.UvrStem) $step.Stem
            $remainder = Get-StemFile $dir $step.UvrRest
            $i++
        }
        Save-Stem $remainder 'Other'
    }
    finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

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
    Write-Log "Folders"
    Write-Log "  audio    $AudioDir"
    Write-Log "  video    $VideoDir"
    Write-Log "  stems    $StemsDir"
    Write-Log "  commands $BinDir"

    Write-Log "Download tools"
    Install-WingetTool 'yt-dlp' 'yt-dlp.yt-dlp'
    Install-WingetTool 'ffmpeg' 'Gyan.FFmpeg'
    # yt-dlp needs a JavaScript runtime for YouTube; Node.js also counts.
    if (Test-Tool 'node') { Write-Log '  JavaScript runtime: Node.js found' } else { Install-WingetTool 'deno' 'DenoLand.Deno' }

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
    $install.Text = 'Install'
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
