<#
link2stems setup
================
Sets up four commands that work from any cmd window ("link2stems uninstall" removes them):

  audiodownload <link>   best audio from a YouTube link, as WAV
  videodownload <link>   H.264 / AAC MP4 (up to 1080p)
  stemsplit [name|path]  split a song into 7 stems (Drums, Bass, Vocals, Keys,
                         Guitar, Synth, Other)
  stemdownload <link>    audiodownload, then stemsplit

Installs what is missing: yt-dlp, ffmpeg and deno (through winget), Ultimate
Vocal Remover 6 and six separation models. Running it again updates an
existing install.

Run it straight from the web (this opens the setup window):
  powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/KaiTownsend/link2stems/main/windows/link2stems-Setup-Windows.ps1 | iex"
Or from a saved copy, without the window:
  powershell -ExecutionPolicy Bypass -File link2stems-Setup-Windows.ps1 -NoGui `
      -AudioDir D:\a -VideoDir D:\v -StemsDir D:\s -BinDir C:\tools
Add -DryRun to see what it would do without changing anything.
#>
param(
    [string]$AudioDir = 'C:\link2stems\audio',
    [string]$VideoDir = 'C:\link2stems\video',
    [string]$StemsDir = 'C:\link2stems\stems',
    [string]$BinDir   = 'C:\link2stems\bin',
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

$Models = [ordered]@{
    'model_scnet_ep_54_sdr_9.8051.ckpt' = 'https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.13/model_scnet_ep_54_sdr_9.8051.ckpt'
    'xlance_key_mss.ckpt'               = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/key_mss.pth'
    'xlance_gtr_mss.ckpt'               = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/gtr_mss.pth'
    'xlance_orch_mss.ckpt'              = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss.pth'
    'xlance_orch_mss1.ckpt'             = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss1.pth'
    'xlance_syn_mss1.ckpt'              = 'https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/syn_mss1.pth'
    'BS-Roformer-Resurrection.ckpt'     = 'https://huggingface.co/pcunwa/BS-Roformer-Resurrection/resolve/main/BS-Roformer-Resurrection.ckpt'
}

# Where Ableton Live looks for the user's own samples, so the stems show up in its browser.
# The User Library can be moved; the newest Live version's settings say where it is.
function Get-AbletonStems {
    $library = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Ableton\User Library'
    try {
        $settings = Get-ChildItem -Path (Join-Path $env:APPDATA 'Ableton\Live *\Preferences\Library.cfg') -ErrorAction Stop |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $m = [regex]::Match((Get-Content -LiteralPath $settings.FullName -Raw), '(?s)<UserLibrary>.*?<ProjectName Value="([^"]+)".*?<ProjectPath Value="([^"]+)"')
        if ($m.Success) { $library = (Join-Path $m.Groups[2].Value $m.Groups[1].Value) -replace '/', '\' }
    }
    catch {}
    if (Test-Path -LiteralPath $library) { Join-Path $library 'Samples\Stems' }
}
$script:DefaultStems = $StemsDir
$StemsGiven = $PSBoundParameters.ContainsKey('StemsDir')

# Updating: start from the folders already in use.
$script:Updating = $false
try {
    $existing = Get-Command 'stemsplit.cmd' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) {
        $oldBin = Split-Path -Parent $existing.Source
        # Installs from before the rename keep their settings in stemtools.config.json.
        $oldConfig = Join-Path $oldBin 'link2stems.config.json'
        if (-not (Test-Path -LiteralPath $oldConfig)) { $oldConfig = Join-Path $oldBin 'stemtools.config.json' }
        $old = Get-Content -LiteralPath $oldConfig -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $PSBoundParameters.ContainsKey('AudioDir') -and $old.audioDir) { $AudioDir = $old.audioDir }
        if (-not $PSBoundParameters.ContainsKey('VideoDir') -and $old.videoDir) { $VideoDir = $old.videoDir }
        if (-not $PSBoundParameters.ContainsKey('StemsDir') -and $old.stemsDir) { $StemsDir = $old.stemsDir }
        if (-not $PSBoundParameters.ContainsKey('BinDir')) { $BinDir = $oldBin }
        $script:Updating = $true
    }
}
catch { $script:Updating = $false }

# What this setup installs itself (not what was already on the PC), kept for "link2stems uninstall".
$script:Installed = @{ tools = @(); models = @(); uvr = $false }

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
    $script:Installed.tools += $wingetId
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
    $tmp = Join-Path $env:TEMP ('link2stems-uvr-' + [guid]::NewGuid().ToString('N'))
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
        $script:Installed.uvr = $true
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
        $script:Installed.models += $name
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
# link2stems: audiodownload / videodownload / stemsplit / stemdownload
param([string]$Command, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)

$cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'link2stems.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
# --to <folder>: for other programs that split songs with this one.
$to = $null
$toAt = [array]::IndexOf(@($Rest), '--to')
if ($toAt -ge 0) {
    $to = "$(@($Rest)[$toAt + 1])".Trim().Trim('"')
    $Rest = @(for ($i = 0; $i -lt $Rest.Count; $i++) { if ($i -ne $toAt -and $i -ne $toAt + 1) { $Rest[$i] } })
}
$known = '--orch', '--orchonly', '--strings', '--brass', '--woodwinds', '--novocal', '--nosynth', '--skipempty'
$tags = @($known | Where-Object { @($Rest) -contains $_ })
$skipEmpty  = $tags -contains '--skipempty'
$noVocal    = $tags -contains '--novocal'
$noSynth    = $tags -contains '--nosynth'
$orchOnly   = $tags -contains '--orchonly'
# --strings, --brass, --woodwinds: the orchestra split, for a song with only those sections.
$only = @('Strings', 'Brass', 'Woodwinds' | Where-Object { $tags -contains "--$($_.ToLower())" })
$orchSplit  = $orchOnly -or $only.Count -gt 0 -or ($tags -contains '--orch')
$withStrings = $only.Count -eq 0 -or $only -contains 'Strings'
$Rest = @($Rest | Where-Object { $_ -and $_ -notin $known })
$arg = (($Rest -join ' ').Trim()).Trim('"')
$audioExt = '.wav', '.flac', '.mp3', '.m4a', '.aiff', '.aif', '.ogg', '.opus'

# Each step keeps its remainder, so the stems still add up to the original mix.
# The orchestra is only looked for with --orch. The synth and orchestra models both
# take most of what they are given, so with --orch both get the same sound and each
# part of it goes to the one that claimed it harder.
$models = @{
    FourStem      = '4S-SCNet-XL-ZFTurbo'
    Keys          = 'xlance_key_mss.ckpt'
    Guitar        = 'xlance_gtr_mss.ckpt'
    Orchestra     = 'xlance_orch_mss.ckpt'
    OrchestraFind = 'xlance_orch_mss1.ckpt'
    SynthFind     = 'xlance_syn_mss1.ckpt'
    Vocals        = 'BS-Roformer-Resurrection.ckpt'
}

function Stop-WithError([string]$msg) { Write-Host $msg -ForegroundColor Red; exit 1 }

function Show-Help {
    foreach ($line in @(
        'link2stems',
        '',
        '  audiodownload <link>     save a YouTube link''s audio as WAV',
        '  videodownload <link>     save a YouTube link as MP4',
        '  stemdownload <link>      download a song and split it into stems',
        '  stemsplit [song name]    split a song you already downloaded (the newest one if no name)',
        '',
        'Tags, added after the link or the song name. They can be combined.',
        '',
        '  Orchestra:',
        '  --orch         also split the orchestra into Strings, Brass and Woodwinds',
        '  --strings      like --orch, when strings are the only section: all of the orchestra goes to Strings',
        '  --brass        like --orch, when brass is the only section: all of the orchestra goes to Brass',
        '  --woodwinds    like --orch, when woodwinds are the only section: all of it goes to Woodwinds',
        '                 (two of these together keep those two sections)',
        '  --orchonly     only the orchestra and the drums, for music with nothing else in it',
        '',
        '  Other:',
        '  --novocal      no Vocals stem, for songs without singing',
        '  --nosynth      no Synth stem, for songs without synths (quicker, and nothing can be taken for a synth)',
        '  --skipempty    cut the silence before the music starts',
        '',
        'Example:  stemdownload <link> --brass --novocal',
        '',
        '  link2stems uninstall     remove link2stems from this computer'
    )) { Write-Host $line }
}
if (@($Rest) -contains '--help' -or ($Command -eq 'link2stems' -and $Rest.Count -eq 0)) { Show-Help; exit 0 }
$unknown = @($Rest | Where-Object { $_ -like '--*' -and $_ -ne '--yes' })
if ($unknown.Count -gt 0) { Stop-WithError "The tag `"$($unknown[0])`" doesn't exist. Type link2stems --help to see the tags." }

# What the setup and these commands installed themselves, as opposed to what was already on the PC.
$installedFile = Join-Path $PSScriptRoot 'link2stems.installed.json'
function Get-Installed {
    $had = @{ tools = @(); models = @(); uvr = $false }
    try {
        $saved = Get-Content -LiteralPath $installedFile -Raw -ErrorAction Stop | ConvertFrom-Json
        $had.tools  = @($saved.tools | Where-Object { $_ })
        $had.models = @($saved.models | Where-Object { $_ })
        $had.uvr    = [bool]$saved.uvr
    } catch {}
    $had
}

# A link typed at the prompt can contain "&" (after the command, cmd cuts the line there).
function Get-Link {
    if ($arg) { return $arg }
    $typed = (Read-Host 'Paste the link and press Enter').Trim().Trim('"')
    if (-not $typed) { Stop-WithError 'No link given.' }
    $typed
}

function Get-Audio([string]$url) {
    New-Item -ItemType Directory -Force -Path $cfg.audioDir | Out-Null
    # yt-dlp writes the saved file's path here.
    $pathFile = Join-Path $env:TEMP ('link2stems-' + [guid]::NewGuid().ToString('N') + '.txt')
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
    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) { Stop-WithError 'ffmpeg was not found. Run the link2stems setup again.' }

    $base = $file.BaseName
    if ($toAt -ge 0) { $base = 'Song' }
    # The tags go in the folder's name, so splitting a song again another way keeps both.
    $suffix = ''
    if ($tags.Count -gt 0) { $suffix = " ($(($tags | ForEach-Object { $_.TrimStart('-') }) -join ', '))" }
    # Windows programs cannot open a path of more than 259 characters. The song's name is in the
    # folder and in every file, so a long one is shortened: "[Official Video]" and the like go
    # first, then the end. 34 is the longest stem label plus ".wav.asd", which Ableton adds.
    $room = [Math]::Max(20, [Math]::Floor((259 - $cfg.stemsDir.Length - $suffix.Length - 34) / 2))
    if ($base.Length -gt $room) { $base = ($base -replace '(?i)\s*[\[(][^\])]*(official|video|audio|lyric|visuali[sz]er)[^\])]*[\])]', '').Trim() }
    if ($base.Length -gt $room) { $base = $base.Substring(0, $room) }
    $base = $base.TrimEnd(' ', '-', '.', ',', '(', '[')
    if (-not $base) { $base = 'Song' }
    $out  = Join-Path $cfg.stemsDir "$base$suffix"
    $stemNames = 'Keys', 'Vocals', 'Synth', 'Guitar', 'Drums', 'Bass', 'Strings', 'Brass', 'Woodwinds', 'Unsorted Orchestra', 'Other'
    # --to: the split is made in a folder of its own and the stems are moved when all of them are
    # ready, so one that fails leaves nothing behind.
    if ($toAt -ge 0) {
        if (-not $to -or $to -like '--*') { Stop-WithError '--to needs a folder after it.' }
        try {
            $to = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($to)
            [void][IO.Directory]::CreateDirectory($to)
        }
        catch { Stop-WithError "The folder '$to' could not be made." }
        if ($to.TrimEnd('\').Length + 23 -gt 259) { Stop-WithError "The path of the folder '$to' is too long for Windows." }
        $there = @($stemNames | Where-Object { Test-Path -LiteralPath (Join-Path $to "$_.wav") })
        if ($there.Count -gt 0) { Stop-WithError "'$to' already has stems in it ($($there[0]).wav). Choose another folder." }
        $out = $script:stage = Join-Path $env:TEMP ('link2stems-' + [guid]::NewGuid().ToString('N') + '-stems')
    }
    # A stem from an earlier split that another program has open cannot be replaced.
    foreach ($old in @(Get-ChildItem -LiteralPath $out -File -Filter '*.wav' -ErrorAction SilentlyContinue)) {
        try { $old.Open('Open', 'ReadWrite', 'None').Dispose() }
        catch { Stop-WithError "'$($old.Name)' is open in another program (Ableton, for example). Close it there, then run this again." }
    }
    $work = Join-Path $env:TEMP ('link2stems-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $work, $out | Out-Null
    $started = Get-Date

    # The order the stems are numbered in. Stems from an earlier split are cleared first,
    # so splitting again with other switches leaves nothing stale behind.
    $anyStem = ($stemNames -join '|')
    $oldStem = '^(\d+ (' + $anyStem + ') - ' + [regex]::Escape($base) + '|' + [regex]::Escape($base) + ' \((' + $anyStem + ')\))\.wav(\.asd)?$'
    Get-ChildItem -LiteralPath $out -File | Where-Object { $_.Name -match $oldStem } | Remove-Item -Force

    # 32-bit float keeps the in-between files from clipping.
    # A model that fails is tried once more; if it fails again, what it said is shown.
    function Invoke-Model($model, $inputPath, $outDir) {
        $log = Join-Path $work 'model.log'
        foreach ($try in 1, 2) {
            & $uvr separate --method mdx --model $model --output $outDir --format WAV --defaults --set 'wav_type_set=32-bit Float' $inputPath *> $log
            if ($LASTEXITCODE -eq 0) { return }
            Start-Sleep -Seconds 3
        }
        $said = @(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() -and "$_" -notmatch '^\s*\+ |^At .+ char:\d+' } | ForEach-Object { "$_" -replace '^UVR_CLI\.\w+ : ', '' } | Select-Object -Last 8) -join "`n"
        Stop-WithError "Model '$model' failed.`n$said"
    }
    function Get-StemFile($dir, $stem) {
        $f = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name.EndsWith("_($stem).wav") })
        if ($f.Count -ne 1) { Stop-WithError "Expected one '$stem' file in $dir, found $($f.Count)." }
        $f[0]
    }
    function Save-Stem($fileItem, $stem) {
        Move-Item -LiteralPath $fileItem.FullName -Destination (Join-Path $out "$base ($stem).wav") -Force
    }

    # amix ignores the sign of a weight, so to subtract, the second file is inverted first.
    function Merge-Audio($first, $second, [bool]$subtract, $outPath) {
        $graph = 'amix=inputs=2:normalize=0'
        if ($subtract) { $graph = "[1:a]aeval='-val(ch)':c=same[inverted];[0:a][inverted]$graph" }
        & ffmpeg -v error -y -i $first -i $second -filter_complex $graph -c:a pcm_f32le $outPath
        if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not combine two files.' }
        Get-Item -LiteralPath $outPath
    }
    # How long a file is above a level, in seconds and as a share of its length.
    function Get-Loud($path, $level) {
        $text = (& ffmpeg -hide_banner -nostats -i $path -af "silencedetect=noise=$([Math]::Round($level, 1))dB:d=0.1" -f null - 2>&1 | Out-String)
        $m = [regex]::Match($text, 'Duration: (\d+):(\d+):([\d.]+)')
        if (-not $m.Success) { return @{ Seconds = [double]::MaxValue; Share = 1.0 } }   # could not measure: keep the stem
        [double]$total = [double]$m.Groups[1].Value * 3600 + [double]$m.Groups[2].Value * 60 + [double]$m.Groups[3].Value
        [double]$quiet = 0
        foreach ($x in [regex]::Matches($text, 'silence_duration: ([\d.]+)')) { $quiet += [double]$x.Groups[1].Value }
        @{ Seconds = $total - $quiet; Share = ($total - $quiet) / [Math]::Max($total, 0.001) }
    }
    # The level of a file's loudest 5 seconds, in dB.
    function Get-TopLevel($path) {
        $text = & ffmpeg -hide_banner -nostats -i $path -af 'asetnsamples=4410,astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level:file=-' -f null - 2>$null
        $levels = @(foreach ($line in $text) { if ("$line" -match 'RMS_level=(-?[\d.]+)') { [double]$Matches[1] } }) | Sort-Object -Descending | Select-Object -First 50
        if (-not $levels) { return 0.0 }   # could not measure: keep the stem
        ($levels | Measure-Object -Average).Average
    }
    # Shows a line with the time since the split started ticking at its end, until Stop-Clock.
    function Start-Clock($line) {
        if ([Console]::IsOutputRedirected) { Write-Host $line; return $null }
        $clock = [PowerShell]::Create()
        [void]$clock.AddScript({
            param($line, $from)
            while ($true) {
                $t = (Get-Date) - $from
                [Console]::Write("`r$line  $([int][Math]::Floor($t.TotalMinutes)):$($t.Seconds.ToString('00')) ")
                Start-Sleep -Milliseconds 500
            }
        }).AddArgument($line).AddArgument($splitStarted)
        [void]$clock.BeginInvoke()
        $clock
    }
    function Stop-Clock($clock) {
        if ($clock) { $clock.Stop(); $clock.Dispose(); [Console]::WriteLine() }
    }
    function Invoke-Step($number, $label, $model, $inputPath) {
        $number += $firstStep
        $dir = Join-Path $work "step$number"
        $clock = Start-Clock "  $number/$stepCount  $label"
        try { Invoke-Model $model $inputPath $dir }
        finally { Stop-Clock $clock }
        $dir
    }

    $stepCount = 4
    if ($noSynth) { $stepCount = 3 }

    # --orch: for music with an orchestra. A strings model takes the Strings first, then
    # one large model takes Brass, Woodwinds, the percussion and any strings still there; the
    # usual chain then runs on what is left. Orchestral sound that is still left at the end is
    # saved as Unsorted Orchestra. --orchonly stops after the orchestra. The two models
    # are downloaded the first time they are asked for.
    $sectionModel = 'mvsep_mega_model_bs_roformer_53_stems_v1.ckpt'
    $stringsModel = 'gilliaan_bsroformer_bowedstrings_v2.ckpt'
    if ($orchSplit) {
        $stepCount = 9
        if ($noSynth) { $stepCount = 7 }
        if ($orchOnly) { $stepCount = 3 }
        if ($withStrings) { $stepCount++ }
        $mdxDir  = Join-Path (Split-Path -Parent $uvr) 'models\MDX_Net_Models'
        $dataDir = Join-Path $mdxDir 'model_data'
        New-Item -ItemType Directory -Force -Path (Join-Path $dataDir 'mdx_c_configs') | Out-Null

        function Install-Model($ckptName, $yamlName, $from, $what, $size) {
            $ckpt = Join-Path $mdxDir $ckptName
            $yaml = Join-Path $dataDir "mdx_c_configs\$yamlName"
            if (-not (Test-Path -LiteralPath $yaml)) {
                & curl.exe -fsSL -o $yaml "$from/$yamlName"
                if ($LASTEXITCODE -ne 0) { Stop-WithError "The $what model settings could not be downloaded." }
                # UVR needs this setting spelled out for the strings model.
                $text = [IO.File]::ReadAllText($yaml)
                if ($ckptName -eq $stringsModel -and $text -notmatch 'zero_dc') {
                    [IO.File]::WriteAllText($yaml, ($text -replace '(?m)^model:[ \t]*\r?$', "model:`n  zero_dc: true"))
                }
            }
            if (-not (Test-Path -LiteralPath $ckpt)) {
                Write-Host "Downloading the $what model ($size, first time only)..."
                & curl.exe -fL --retry 3 -# -o "$ckpt.part" "$from/$ckptName"
                if ($LASTEXITCODE -ne 0) { Stop-WithError "The $what model could not be downloaded." }
                Move-Item -LiteralPath "$ckpt.part" -Destination $ckpt -Force
                $had = Get-Installed
                $had.models = @(@($had.models) + $ckptName | Select-Object -Unique)
                try { $had | ConvertTo-Json | Set-Content -LiteralPath $installedFile -Encoding UTF8 } catch {}
            }
            # UVR knows a model by the MD5 of its last 10,000 KiB; this file tells it which settings to use.
            $stream = [IO.File]::OpenRead($ckpt)
            try {
                $tail = 10000 * 1024
                if ($stream.Length -gt $tail) { [void]$stream.Seek(-$tail, 'End') }
                $hash = -join ([Security.Cryptography.MD5]::Create().ComputeHash($stream) | ForEach-Object { $_.ToString('x2') })
            }
            finally { $stream.Dispose() }
            $card = Join-Path $dataDir "$hash.json"
            if (-not (Test-Path -LiteralPath $card)) {
                [IO.File]::WriteAllText($card, '{"config_yaml": "' + $yamlName + '", "is_roformer": true, "model_type": "BS-Roformer", "is_karaoke": false}')
            }
        }
        if ($withStrings) { Install-Model $stringsModel 'gilliaan_bsroformer_bowedstrings_v2.yaml' 'https://huggingface.co/gilliaan/Stem-Separation-Models/resolve/main/BowedStrings/BandSplitRoformer' 'strings' '300 MB' }
        Install-Model $sectionModel 'mvsep_mega_model_bs_roformer_53_stems.yaml' 'https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.21' 'orchestra sections' '1.4 GB'
    }
    # The voice is taken out by a model of its own, which is one more step.
    if (-not $noVocal -and -not $orchOnly) { $stepCount++ }
    try {
        Write-Host "Splitting: $($file.Name)"
        # The time estimate comes from how long the last split with the same number of steps took on
        # this computer, with half as much again added. Until there has been one, it is a cautious guess.
        $timingFile = Join-Path $PSScriptRoot 'link2stems.timing.json'
        $pace = @{}
        $paceKey = "$stepCount"
        if ($orchOnly) { $paceKey = 'orchonly' }
        try { (Get-Content -LiteralPath $timingFile -Raw -ErrorAction Stop | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $pace["$($_.Name)"] = [double]$_.Value } } catch {}
        $songSeconds = 0.0
        $m = [regex]::Match((& ffmpeg -hide_banner -i $file.FullName 2>&1 | Out-String), 'Duration: (\d+):(\d+):([\d.]+)')
        if ($m.Success) { $songSeconds = [double]$m.Groups[1].Value * 3600 + [double]$m.Groups[2].Value * 60 + [double]$m.Groups[3].Value }
        if ($songSeconds -gt 0) {
            $perStep = 0.3
            if ($pace[$paceKey] -gt 0) { $perStep = $pace[$paceKey] * 1.5 }
            $minutes = [Math]::Max(1, [Math]::Ceiling($stepCount * $songSeconds * $perStep / 60))
            Write-Host "  Should take about $minutes min (longer if something else is using the graphics card)."
        }
        $splitStarted = Get-Date
        # --skipempty: silence at the start is cut from the song before it is split,
        # so the stems and the full song all start together where the music starts.
        $source = $file
        if ($skipEmpty) {
            $text = (& ffmpeg -hide_banner -nostats -t 120 -i $file.FullName -af 'silencedetect=noise=-35dB:d=0.02' -f null - 2>&1 | Out-String)
            $m = [regex]::Match($text, 'silence_start: (-?[\d.]+)[\s\S]*?silence_end: ([\d.]+)')
            if ($m.Success -and [double]$m.Groups[1].Value -le 0.01 -and [double]$m.Groups[2].Value -gt 0.03) {
                $skip = ([double]$m.Groups[2].Value).ToString('0.###', [Globalization.CultureInfo]::InvariantCulture)
                $codec = 'pcm_f32le'
                $c = [regex]::Match($text, 'Audio: (pcm_\w+)')
                if ($c.Success) { $codec = $c.Groups[1].Value }
                $trimDir = Join-Path $work 'trimmed'
                New-Item -ItemType Directory -Force -Path $trimDir | Out-Null
                $trimmed = Join-Path $trimDir "$base.wav"
                & ffmpeg -v error -y -i $file.FullName -ss $skip -c:a $codec $trimmed
                if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not cut the silence from the start.' }
                $source = Get-Item -LiteralPath $trimmed
                Write-Host "  Skipped $skip s of silence at the start"
            }
        }
        # "#" sorts to the top of the folder.
        Copy-Item -LiteralPath $source.FullName -Destination (Join-Path $out "# Full Song - $base$($source.Extension)") -Force

        $chainFrom = $source.FullName
        $firstStep = 0
        $percussion = $null
        if ($orchSplit) {
            # The model works at 44.1 kHz; the song is brought to that first so its stems can be taken away from it.
            $mix = Join-Path $work 'mix.wav'
            & ffmpeg -v error -y -i $source.FullName -ar 44100 -ac 2 -c:a pcm_f32le $mix
            if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not read the song.' }

            $level = -20.0
            $m = [regex]::Match((& ffmpeg -hide_banner -nostats -i $mix -af volumedetect -f null - 2>&1 | Out-String), 'mean_volume: (-?[\d.]+) dB')
            if ($m.Success) { $level = [double]$m.Groups[1].Value }

            function Remove-Stems($from, $stems, $outPath) {
                $inputs = @('-i', $from); $labels = ''
                for ($i = 0; $i -lt $stems.Count; $i++) { $inputs += '-i'; $inputs += $stems[$i]; $labels += "[$($i + 1):a]" }
                $taken = "$($labels)amix=inputs=$($stems.Count):normalize=0,aeval='-val(ch)':c=same[taken]"
                if ($stems.Count -eq 1) { $taken = "[1:a]aeval='-val(ch)':c=same[taken]" }
                & ffmpeg -v error -y @inputs -filter_complex "$taken;[0:a][taken]amix=inputs=2:normalize=0" -c:a pcm_f32le $outPath
                if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not take the stems out of the song.' }
            }

            # With the sections out, the orchestra model still finds sound, mostly the sections' own
            # distant or bright part. Each moment of it goes to the sections playing at that moment,
            # by how loud each one is, and never more than half as loud as the section itself.
            # A section heard for under 3% of the song is taken for stray sound and joins the
            # leftover first, and so does one the tags say is not in the song.
            # Returns the file with what no section claimed.
            function Join-Sections($leftover) {
                $playing = @(); $stray = @()
                foreach ($name in $sections.Keys) {
                    $path = Join-Path $out "$base ($name).wav"
                    $wanted = $only.Count -eq 0 -or $only -contains $name
                    if (-not $wanted -or (Get-Loud $path ($level - 15)).Share -lt 0.03) {
                        $leftover = (Merge-Audio $leftover $path $false (Join-Path $work "with-$name.wav")).FullName
                        Remove-Item -LiteralPath $path -Force
                        if ($wanted) { $stray += $name }
                    }
                    else { $playing += $path }
                }
                if ($stray.Count -gt 0) { Write-Host "  Hardly any: $($stray -join ', ') (moved to Unsorted Orchestra)" }
                $count = $playing.Count
                if ($count -eq 0) { return $leftover }
                # No model runs here, but on a long song this takes a while.
                $clock = Start-Clock '  Sharing out the rest of the orchestra'

                # Loudness is averaged over 0.6 s so the gain moves too slowly to be heard as static.
                # The average runs 0.3 s (13230 samples) late, so the leftover is held back to match.
                $floor = [Math]::Pow(10, ($level - 25) / 20).ToString('0.######', [Globalization.CultureInfo]::InvariantCulture)
                $power = "apad=pad_len=13230,aeval='(val(0)*val(0)+val(1)*val(1))/2':c=mono,aformat=sample_fmts=dblp"
                $inputs = @('-i', $leftover)
                $graph = "aevalsrc='(1-abs(t-0.3)/0.3)/13230':d=0.6:s=44100,aformat=sample_fmts=dblp,asplit=$($count + 1)$((0..$count | ForEach-Object { "[k$_]" }) -join '');"
                $graph += "[0:a]asplit[a][b];[a]adelay=13230S:all=1[r];[b]$power[p0];[p0][k0]afir=gtype=none[e0];"
                $labels = '[r]'; $total = "$floor+2*sqrt(max(val($($count + 2)),0))"
                for ($i = 1; $i -le $count; $i++) {
                    $inputs += '-i'; $inputs += $playing[$i - 1]
                    $graph += "[$($i):a]$power[p$i];[p$i][k$i]afir=gtype=none[e$i];"
                    $labels += "[e$i]"; $total += "+sqrt(max(val($($i + 1)),0))"
                }
                $shares = @(); $exprs = @(); $maps = @(); $split = ''
                for ($i = 1; $i -le $count; $i++) {
                    foreach ($ch in 0, 1) { $exprs += "val($ch)*sqrt(max(val($($i + 1)),0))/($total)" }
                    $shares += (Join-Path $work "share$i.wav")
                    $split += "[all$i]pan=stereo|c0=c$(2 * $i - 2)|c1=c$(2 * $i - 1)[s$i];"
                    $maps += '-map', "[s$i]", '-c:a', 'pcm_f32le', $shares[-1]
                }
                $graph += "$($labels)[e0]amerge=inputs=$($count + 2),aeval='$($exprs -join '|')',atrim=start_sample=13230,asetpts=N/SR/TB,"
                $graph += "asplit=$count$((1..$count | ForEach-Object { "[all$_]" }) -join '');$($split.TrimEnd(';'))"
                & ffmpeg -v error -y @inputs -filter_complex $graph @maps | Out-Null
                if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not share the leftover orchestra between the sections.' }
                for ($i = 1; $i -le $count; $i++) {
                    Move-Item -LiteralPath (Merge-Audio $playing[$i - 1] $shares[$i - 1] $false (Join-Path $work "joined$i.wav")).FullName -Destination $playing[$i - 1] -Force
                }
                $unclaimed = Join-Path $work 'unclaimed.wav'
                Remove-Stems $leftover $shares $unclaimed | Out-Null
                Stop-Clock $clock
                $unclaimed
            }

            # What is left of the orchestra, with the harp, is saved as Unsorted Orchestra.
            # When the tags name one section, it is that section's too.
            function Save-Unsorted($leftover) {
                $unsorted = Merge-Audio (Join-Sections $leftover) $harp.FullName $false (Join-Path $work 'unsorted.wav')
                if ($only.Count -ne 1) { Save-Stem $unsorted 'Unsorted Orchestra'; return }
                $path = Join-Path $out "$base ($($only[0])).wav"
                if (Test-Path -LiteralPath $path) { $unsorted = Merge-Audio $path $unsorted.FullName $false (Join-Path $work 'one-section.wav') }
                Save-Stem $unsorted $only[0]
            }

            $sections = [ordered]@{ 'Strings' = 'Bowed Strings'; 'Brass' = 'Brass'; 'Woodwinds' = 'Woodwind' }
            # The large model misses a lot of the strings on some recordings, so a strings model goes first.
            $o = 0; $strings = $null; $noStrings = $mix
            if ($withStrings) {
                $o = 1
                $d0 = Invoke-Step 1 'Strings' $stringsModel $mix
                $strings = Get-StemFile $d0 'Strings'
                $noStrings = Join-Path $work 'no-strings.wav'
                Remove-Stems $mix @($strings.FullName) $noStrings
            }

            $d1 = Invoke-Step ($o + 1) 'Brass, Woodwinds' $sectionModel $noStrings
            $found = @($sections.Values | ForEach-Object { (Get-StemFile $d1 $_).FullName })
            $percussion = Get-StemFile $d1 'Percussion'
            # The harp comes out here too, so no later step takes its plucks for a guitar or a synth.
            # It is saved with Unsorted Orchestra.
            $harp = Get-StemFile $d1 'Harp'
            $left = Join-Path $work 'left.wav'
            Remove-Stems $noStrings ($found + $percussion.FullName + $harp.FullName) $left

            # A second pass on what is left finds the sections the louder ones were hiding.
            $d2 = Invoke-Step ($o + 2) 'Hidden parts' $sectionModel $left
            $more = @($sections.Values | ForEach-Object { (Get-StemFile $d2 $_).FullName })
            $moreHarp = Get-StemFile $d2 'Harp'
            $harp = Merge-Audio $harp.FullName $moreHarp.FullName $false (Join-Path $work 'harp.wav')
            $more += $moreHarp.FullName
            $i = 0
            foreach ($name in $sections.Keys) {
                $sum = Merge-Audio $found[$i] $more[$i] $false (Join-Path $work "$name.wav")
                if ($name -eq 'Strings' -and $strings) { $sum = Merge-Audio $sum.FullName $strings.FullName $false (Join-Path $work 'all-strings.wav') }
                Save-Stem $sum $name
                $i++
            }
            $rest = Join-Path $work 'no-sections.wav'
            if ($orchOnly) {
                # The model's kit and percussion outputs overlap, so the kit is only taken once the percussion is out.
                $kit = Get-StemFile $d2 'Drums'
                Remove-Stems $left ($more + $kit.FullName) $rest
                Save-Stem (Merge-Audio $percussion.FullName $kit.FullName $false (Join-Path $work 'drums.wav')) 'Drums'
                $d = Invoke-Step ($o + 3) 'Rest of the orchestra' $models.Orchestra $rest
                Save-Unsorted (Get-StemFile $d 'Orchestra').FullName
                Save-Stem (Get-StemFile $d 'No Orchestra') 'Other'
            }
            else {
                Remove-Stems $left $more $rest
                $chainFrom = $rest
                $firstStep = $o + 2
            }
        }
        if (-not $orchOnly) {
            # The voice comes out first, with a model made only for voices: it finds more of it
            # (spoken and shouted lines too) than the four-stem model does. What the four-stem
            # model still takes for a voice in what is left joins the Vocals stem.
            $voice = $null
            if (-not $noVocal) {
                $d = Invoke-Step 1 'Vocals' $models.Vocals $chainFrom
                $voice = Get-StemFile $d 'Vocals'
                $chainFrom = (Get-StemFile $d 'Instrumental').FullName
                $firstStep++
            }
            $d = Invoke-Step 1 'Drums, Bass' $models.FourStem $chainFrom
            Save-Stem (Get-StemFile $d 'Bass') 'Bass'
            $drums = Get-StemFile $d 'Drums'
            $rest  = Get-StemFile $d 'Other'
            # --novocal: what the model took for a voice goes back in with the instruments.
            if ($noVocal) {
                $rest = Merge-Audio $rest.FullName (Get-StemFile $d 'Vocals').FullName $false (Join-Path $work 'with-vocals.wav')
            }
            else { Save-Stem (Merge-Audio $voice.FullName (Get-StemFile $d 'Vocals').FullName $false (Join-Path $work 'vocals.wav')) 'Vocals' }

            $n = 1
            if ($orchSplit) {
                $n = 2
                $d = Invoke-Step 2 'Drums clean-up' $models.Orchestra $drums.FullName
                if ($percussion) { Save-Stem (Merge-Audio (Get-StemFile $d 'No Orchestra').FullName $percussion.FullName $false (Join-Path $work 'drums.wav')) 'Drums' }
                else { Save-Stem (Get-StemFile $d 'No Orchestra') 'Drums' }
                $rest = Merge-Audio $rest.FullName (Get-StemFile $d 'Orchestra').FullName $false (Join-Path $work 'rest.wav')
            }
            else { Save-Stem $drums 'Drums' }

            $d = Invoke-Step ($n + 1) 'Keys' $models.Keys $rest.FullName
            Save-Stem (Get-StemFile $d 'Keys') 'Keys'
            $d = Invoke-Step ($n + 2) 'Guitar' $models.Guitar (Get-StemFile $d 'No Keys').FullName
            Save-Stem (Get-StemFile $d 'Guitar') 'Guitar'
            $rest = Get-StemFile $d 'No Guitar'

            # --nosynth: the synth is not looked for, so nothing can be taken for one.
            if (-not $orchSplit -and $noSynth) { Save-Stem $rest 'Other' }
            elseif (-not $orchSplit) {
                $d = Invoke-Step 4 'Synth' $models.SynthFind $rest.FullName
                Save-Stem (Get-StemFile $d 'Synthesizer') 'Synth'
                Save-Stem (Get-StemFile $d 'No Synthesizer') 'Other'
            }
            elseif ($noSynth) {
                $d = Invoke-Step 5 'Rest of the orchestra' $models.Orchestra $rest.FullName
                Save-Unsorted (Get-StemFile $d 'Orchestra').FullName
                Save-Stem (Get-StemFile $d 'No Orchestra') 'Other'
            }
            else {
                # The synth finder and the orchestra finder get the same sound, so neither wins by
                # going first. In each band of pitch at each moment, the Synth stem keeps what the
                # synth finder claimed harder than the orchestra finder did; the rest stays behind
                # for the orchestra. Channels 0-3 are the two claims, 4-5 the synth claim to cut down.
                # The filter's output comes 3072 samples late, which is trimmed off again.
                $d5 = Invoke-Step 5 'Synth' $models.SynthFind $rest.FullName
                $d6 = Invoke-Step 6 'Orchestra' $models.OrchestraFind $rest.FullName
                $clock = Start-Clock '  Deciding between synth and orchestra'
                $claim = { param($first) @(foreach ($k in '-2', '-1', '+0', '+1', '+2') { foreach ($ch in $first, ($first + 1)) { "real(b$k,$ch)^2+imag(b$k,$ch)^2" } }) -join '+' }
                $share = "(st(0,$(& $claim 0));st(1,$(& $claim 2));ld(0)*ld(0)/(ld(0)*ld(0)+ld(1)*ld(1)+1e-30))"
                $graph = "[0:a]asplit[s1][s2];[s1][1:a][s2]amerge=inputs=3,apad=pad_len=3072,"
                $graph += "afftfilt=real='re|re|re|re|re*$share|re*$share':imag='im|im|im|im|im*$share|im*$share':win_size=4096:overlap=0.75,"
                $graph += "atrim=start_sample=3072,asetpts=N/SR/TB,pan=stereo|c0=c4|c1=c5,aeval='-val(ch)':c=same[synth];"
                $graph += "[2:a][synth]amix=inputs=2:normalize=0:duration=first"
                $noSynth = Join-Path $work 'no-synth.wav'
                & ffmpeg -v error -y -i (Get-StemFile $d5 'Synthesizer').FullName -i (Get-StemFile $d6 'Orchestra').FullName -i $rest.FullName -filter_complex $graph -c:a pcm_f32le $noSynth
                if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not decide between the synth and the orchestra.' }
                Stop-Clock $clock
                Save-Stem (Merge-Audio $rest.FullName $noSynth $true (Join-Path $work 'synth.wav')) 'Synth'
                $d = Invoke-Step 7 'Rest of the orchestra' $models.Orchestra $noSynth
                Save-Unsorted (Get-StemFile $d 'Orchestra').FullName
                Save-Stem (Get-StemFile $d 'No Orchestra') 'Other'
            }
        }
    }
    finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    if ($songSeconds -gt 0 -and $toAt -lt 0) {
        $pace[$paceKey] = [Math]::Round(((Get-Date) - $splitStarted).TotalSeconds / ($stepCount * $songSeconds), 3)
        try { $pace | ConvertTo-Json | Set-Content -LiteralPath $timingFile -Encoding UTF8 } catch {}
    }

    # A stem above -30 dB for less than a second in total is folded into Other. So is one that
    # never gets going: even its loudest 5 seconds are more than 18 dB quieter than the song.
    $clock = Start-Clock '  Checking the stems'
    $songLevel = -20.0
    $m = [regex]::Match((& ffmpeg -hide_banner -nostats -i (Get-ChildItem -LiteralPath $out -Filter '# Full Song - *' | Select-Object -First 1).FullName -af volumedetect -f null - 2>&1 | Out-String), 'mean_volume: (-?[\d.]+) dB')
    if ($m.Success) { $songLevel = [double]$m.Groups[1].Value }
    $empty = @(); $faint = @()
    foreach ($stem in $stemNames) {
        $path = Join-Path $out "$base ($stem).wav"
        if ($stem -eq 'Other' -or -not (Test-Path -LiteralPath $path)) { continue }
        if ((Get-Loud $path -30).Seconds -lt 1.0) { $empty += $stem }
        elseif ((Get-TopLevel $path) -lt $songLevel - 18) { $faint += $stem }
    }
    $fold = $empty + $faint
    if ($fold.Count -eq 0) { Stop-Clock $clock }
    else {
        $other  = Join-Path $out "$base (Other).wav"
        $merged = Join-Path $out "$base (Other).merging.wav"
        $inputs = @('-i', $other)
        foreach ($stem in $fold) { $inputs += '-i'; $inputs += (Join-Path $out "$base ($stem).wav") }
        & ffmpeg -v error -y @inputs -filter_complex "amix=inputs=$($fold.Count + 1):normalize=0" -c:a pcm_f32le $merged
        if ($LASTEXITCODE -ne 0) { Stop-WithError 'ffmpeg could not fold the empty stems into Other.' }
        Move-Item -LiteralPath $merged -Destination $other -Force
        foreach ($stem in $fold) { Remove-Item -LiteralPath (Join-Path $out "$base ($stem).wav") -Force }
        Stop-Clock $clock
        if ($empty.Count -gt 0) { Write-Host "  Nothing in: $($empty -join ', ') (folded into Other)" }
        if ($faint.Count -gt 0) { Write-Host "  Hardly any: $($faint -join ', ') (folded into Other)" }
    }

    $present = @($stemNames | Where-Object { Test-Path -LiteralPath (Join-Path $out "$base ($_).wav") })
    if ($toAt -ge 0) {
        foreach ($stem in $present) {
            try { Move-Item -LiteralPath (Join-Path $out "$base ($stem).wav") -Destination (Join-Path $to "$stem.wav") -ErrorAction Stop }
            catch { Stop-WithError "$stem.wav could not be saved in '$to': $_" }
        }
        Write-Host ''
        Write-Host "Done in $([int]((Get-Date) - $started).TotalSeconds) s. Stems saved to: $to"
        return
    }

    # Numbered so the folder sorts in a set order, with Other last.
    $number = 0
    foreach ($stem in $present) {
        $number++
        $label = "$number".PadLeft("$($present.Count)".Length, '0')
        Move-Item -LiteralPath (Join-Path $out "$base ($stem).wav") -Destination (Join-Path $out "$label $stem - $base.wav") -Force
    }

    $secs = [int]((Get-Date) - $started).TotalSeconds
    Write-Host ''
    Write-Host "Done in $secs s. Stems saved to: $out"
    if (-not $env:STEMSPLIT_NOOPEN) { Start-Process explorer.exe -ArgumentList "`"$out`"" }
}

# Takes off what the setup and these commands installed. Files are removed one by one by name and
# folders only when they are empty, so downloads and stems are never touched.
function Uninstall-Link2Stems {
    $bin = $PSScriptRoot
    $had = Get-Installed
    $uvrDir = $null
    if ($cfg.uvrCli) { $uvrDir = Split-Path -Parent $cfg.uvrCli }

    $files = @()
    if ($uvrDir) {
        $mdx  = Join-Path $uvrDir 'models\MDX_Net_Models'
        $data = Join-Path $mdx 'model_data'
        $settings = @{
            'gilliaan_bsroformer_bowedstrings_v2.ckpt'      = 'gilliaan_bsroformer_bowedstrings_v2.yaml'
            'mvsep_mega_model_bs_roformer_53_stems_v1.ckpt' = 'mvsep_mega_model_bs_roformer_53_stems.yaml'
        }
        foreach ($m in $had.models) {
            if ($m -notmatch '^[\w.\-]+\.ckpt$') { continue }
            $files += (Join-Path $mdx $m), (Join-Path $mdx "$m.part")
            $yaml = $settings[$m]
            if (-not $yaml) { continue }
            $files += Join-Path $data "mdx_c_configs\$yaml"
            $files += @(Get-ChildItem -LiteralPath $data -File -Filter '*.json' -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^[0-9a-f]{32}\.json$' -and $_.Length -lt 1000 -and ([IO.File]::ReadAllText($_.FullName)).Contains("`"$yaml`"") } |
                ForEach-Object { $_.FullName })
        }
    }
    $models = @($files | Where-Object { $_ -like '*.ckpt' -and (Test-Path -LiteralPath $_ -PathType Leaf) })
    foreach ($name in 'audiodownload.cmd', 'videodownload.cmd', 'stemsplit.cmd', 'stemdownload.cmd', 'link2stems.cmd',
                      'link2stems.ps1', 'link2stems.config.json', 'link2stems.timing.json', 'link2stems.installed.json',
                      'stemtools.ps1', 'stemtools.config.json', 'stemtools.timing.json', 'stemtools.installed.json') {
        $files += Join-Path $bin $name
    }
    $uninstaller = $null
    if ($had.uvr -and $uvrDir) {
        $uninstaller = Join-Path $uvrDir 'unins000.exe'
        if (-not (Test-Path -LiteralPath $uninstaller -PathType Leaf)) { $uninstaller = $null }
    }
    $programs = @{ 'yt-dlp.yt-dlp' = 'yt-dlp'; 'Gyan.FFmpeg' = 'ffmpeg'; 'DenoLand.Deno' = 'deno' }
    $tools = @($had.tools | Where-Object { $programs.ContainsKey($_) })
    $kept = @()
    if (-not $uninstaller -and $uvrDir -and (Test-Path -LiteralPath $uvrDir)) { $kept += 'Ultimate Vocal Remover' }
    foreach ($id in $programs.Keys) {
        if ($tools -notcontains $id -and (Get-Command $programs[$id] -ErrorAction SilentlyContinue)) { $kept += $programs[$id] }
    }

    Write-Host 'This removes link2stems from this PC:'
    Write-Host "  the commands in $bin"
    if ($models.Count) {
        $size = [math]::Round((($models | ForEach-Object { (Get-Item -LiteralPath $_).Length }) | Measure-Object -Sum).Sum / 1GB, 1)
        Write-Host "  $($models.Count) separation models ($size GB)"
    }
    if ($uninstaller) { Write-Host '  Ultimate Vocal Remover 6' }
    foreach ($id in $tools) { Write-Host "  $($programs[$id])" }
    Write-Host 'Your downloads and stems stay where they are:'
    foreach ($d in $cfg.audioDir, $cfg.videoDir, $cfg.stemsDir | Select-Object -Unique) { Write-Host "  $d" }
    if ($kept.Count) { Write-Host "Also staying, because the setup did not install them: $($kept -join ', ')" }
    Write-Host ''
    if ($Rest -notcontains '--yes' -and (Read-Host 'Type y and press Enter to go ahead').Trim() -ne 'y') {
        Write-Host 'Nothing was removed.'
        return
    }

    foreach ($f in $files) {
        if (Test-Path -LiteralPath $f -PathType Leaf) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    if ($uninstaller) {
        Write-Host 'Removing Ultimate Vocal Remover...'
        Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait
    }
    foreach ($id in $tools) {
        Write-Host "Removing $($programs[$id])..."
        & winget uninstall --id $id -e --silent *> $null
        if ($LASTEXITCODE -ne 0) { Write-Host "  $($programs[$id]) could not be removed; take it off in Windows Settings > Apps." }
    }

    # Delete() only removes a folder that is empty.
    $folders = @($bin, $cfg.audioDir, $cfg.videoDir, $cfg.stemsDir)
    if ((Split-Path -Leaf (Split-Path -Parent $bin)) -in 'link2stems', 'StemTools') { $folders += Split-Path -Parent $bin }
    foreach ($d in $folders) {
        if ($d -and (Test-Path -LiteralPath $d -PathType Container)) { try { [IO.Directory]::Delete($d) } catch {} }
    }
    if (-not (Test-Path -LiteralPath $bin)) {
        $entries = @([Environment]::GetEnvironmentVariable('Path', 'User') -split ';' | Where-Object { $_ })
        $rest = @($entries | Where-Object { $_.TrimEnd('\') -ine $bin.TrimEnd('\') })
        if ($rest.Count -ne $entries.Count) { [Environment]::SetEnvironmentVariable('Path', ($rest -join ';'), 'User') }
    }
    Write-Host 'link2stems is uninstalled.'
}

try { switch ($Command) {
    'link2stems' {
        if ($Rest[0] -ne 'uninstall') { Stop-WithError 'Type link2stems --help to see what there is.' }
        Uninstall-Link2Stems
    }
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
    default { Show-Help }
} }
finally { if ($script:stage) { Remove-Item -LiteralPath $script:stage -Recurse -Force -ErrorAction SilentlyContinue } }
'@

$Wrappers = @{
    'audiodownload.cmd' = 'audio'
    'videodownload.cmd' = 'video'
    'stemsplit.cmd'     = 'split'
    'stemdownload.cmd'  = 'stemdownload'
    'link2stems.cmd'    = 'link2stems'
}

function Write-Commands([string]$cli) {
    if ($DryRun) { Write-Log "  commands: would write $($Wrappers.Count) commands to $BinDir"; return }
    New-Item -ItemType Directory -Force -Path $BinDir, $AudioDir, $VideoDir, $StemsDir | Out-Null

    [IO.File]::WriteAllText((Join-Path $BinDir 'link2stems.ps1'), $ToolScript, (New-Object Text.UTF8Encoding($true)))

    $config = [ordered]@{ audioDir = $AudioDir; videoDir = $VideoDir; stemsDir = $StemsDir; uvrCli = $cli } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $BinDir 'link2stems.config.json'), $config, (New-Object Text.UTF8Encoding($false)))

    foreach ($name in $Wrappers.Keys) {
        # The uninstall deletes this file while it runs; "(goto)" ends it without reading the file again.
        $end = if ($name -eq 'link2stems.cmd') { ' & (goto) 2>nul' } else { '' }
        $body = "@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0link2stems.ps1`" $($Wrappers[$name]) %*$end`r`n"
        [IO.File]::WriteAllText((Join-Path $BinDir $name), $body, [Text.Encoding]::ASCII)
    }

    # Files from before the rename are carried over under their new names.
    foreach ($kind in 'installed', 'timing') {
        $from = Join-Path $BinDir "stemtools.$kind.json"
        $to   = Join-Path $BinDir "link2stems.$kind.json"
        if ((Test-Path -LiteralPath $from) -and -not (Test-Path -LiteralPath $to)) { Move-Item -LiteralPath $from -Destination $to }
    }
    foreach ($name in 'stemtools.ps1', 'stemtools.config.json', 'stemtools.installed.json', 'stemtools.timing.json') {
        Remove-Item -LiteralPath (Join-Path $BinDir $name) -Force -ErrorAction SilentlyContinue
    }

    $file = Join-Path $BinDir 'link2stems.installed.json'
    $had = $null
    try { $had = Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
    $record = [ordered]@{
        tools  = @(@($had.tools) + $script:Installed.tools | Where-Object { $_ } | Select-Object -Unique)
        models = @(@($had.models) + $script:Installed.models | Where-Object { $_ } | Select-Object -Unique)
        uvr    = [bool]($had.uvr -or $script:Installed.uvr)
    } | ConvertTo-Json
    [IO.File]::WriteAllText($file, $record, (New-Object Text.UTF8Encoding($false)))
    Write-Log "  commands: written to $BinDir"
}

# ------------------------------------------------------------------- setup ---
function Invoke-Setup {
    if ($DryRun) { Write-Log 'DRY RUN: nothing will be changed.' }
    if ($script:Updating) { Write-Log 'link2stems is already set up here: updating it.' }
    Write-Log "Folders"
    Write-Log "  audio    $AudioDir"
    Write-Log "  video    $VideoDir"
    Write-Log "  stems    $StemsDir"
    Write-Log "  commands $BinDir"

    Write-Log "Download tools"
    Install-WingetTool 'yt-dlp' 'yt-dlp.yt-dlp'
    Install-WingetTool 'ffmpeg' 'Gyan.FFmpeg'
    # yt-dlp needs deno for YouTube.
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
    $form.Text = 'link2stems Setup'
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
                  "(about 3 GB of downloads on a fresh PC). Choose your DAW and where things go:"
    $form.Controls.Add($intro)

    # The DAW decides the suggested stems folder. On a first install Ableton is picked when it is found.
    $script:AbletonStems = Get-AbletonStems
    if ($script:AbletonStems -and -not $script:Updating -and -not $StemsGiven) { $StemsDir = $script:AbletonStems }
    $dawLabel = New-Object System.Windows.Forms.Label
    $dawLabel.Location = New-Object System.Drawing.Point(16, 77)
    $dawLabel.Size = New-Object System.Drawing.Size(120, 20)
    $dawLabel.Text = 'DAW'
    $form.Controls.Add($dawLabel)
    $daw = New-Object System.Windows.Forms.ComboBox
    $daw.Location = New-Object System.Drawing.Point(140, 74)
    $daw.Size = New-Object System.Drawing.Size(394, 23)
    $daw.DropDownStyle = 'DropDownList'
    [void]$daw.Items.AddRange(@('Ableton Live', 'Other'))
    $daw.SelectedIndex = if ($script:AbletonStems -and $StemsDir -eq $script:AbletonStems) { 0 } else { 1 }
    $daw.Add_SelectedIndexChanged({
        if ($this.SelectedIndex -ne 0) { $script:Boxes[2].Text = $script:DefaultStems }
        elseif ($script:AbletonStems) { $script:Boxes[2].Text = $script:AbletonStems }
        else { [System.Windows.Forms.MessageBox]::Show("Ableton's User Library was not found. Choose the stems folder yourself.", 'link2stems Setup') | Out-Null }
    })
    $form.Controls.Add($daw)

    $rows = @(
        @{ Label = 'Downloaded audio'; Value = $AudioDir },
        @{ Label = 'Downloaded video'; Value = $VideoDir },
        @{ Label = 'Stems';            Value = $StemsDir },
        @{ Label = 'Commands';         Value = $BinDir }
    )
    $script:Boxes = @()
    $y = 106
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
    $log.Size = New-Object System.Drawing.Size(608, 218)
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
            [System.Windows.Forms.MessageBox]::Show('Please fill in all four folders.', 'link2stems Setup') | Out-Null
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
