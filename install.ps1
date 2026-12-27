[CmdletBinding()]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Write-Usage {
  Write-Output 'Usage: install.ps1 [--enable-menu | --no-menu]'
  Write-Output 'The terminal context menu is enabled by default.'
}

function Fail([string]$Message) {
  [Console]::Error.WriteLine("install.ps1: $Message")
  exit 1
}

function Confirm-CliOverwrite([string]$Path) {
  if ([Console]::IsInputRedirected) {
    return $false
  }
  $answer = Read-Host "Overwrite existing ${Path}? [y/N]"
  return $answer -match '^(?i)y(?:es)?$'
}

function Get-ModFileMap([string]$Directory) {
  $map = @{}
  if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
    return $map
  }
  $root = (Resolve-Path -LiteralPath $Directory).Path
  $prefixLen = $root.TrimEnd('\', '/').Length + 1
  $items = Get-ChildItem -LiteralPath $root -Recurse -Force -File
  foreach ($item in $items) {
    $rel = $item.FullName.Substring($prefixLen).Replace('\', '/')
    if ($rel -eq 'gpui-kit.d.ts' -or $rel -eq 'jsconfig.json') {
      continue
    }
    $map[$rel] = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
  }
  return $map
}

function Test-SameModFiles([string]$DirA, [string]$DirB) {
  $mapA = Get-ModFileMap $DirA
  $mapB = Get-ModFileMap $DirB
  if ($mapA.Count -ne $mapB.Count) {
    return $false
  }
  foreach ($key in $mapA.Keys) {
    if (-not $mapB.ContainsKey($key) -or $mapA[$key] -ne $mapB[$key]) {
      return $false
    }
  }
  return $true
}

function Test-SameFile([string]$PathA, [string]$PathB) {
  if (-not (Test-Path -LiteralPath $PathA -PathType Leaf) -or -not (Test-Path -LiteralPath $PathB -PathType Leaf)) {
    return $false
  }
  $hashA = (Get-FileHash -LiteralPath $PathA -Algorithm SHA256).Hash
  $hashB = (Get-FileHash -LiteralPath $PathB -Algorithm SHA256).Hash
  return $hashA -eq $hashB
}

function Copy-DirectoryClean([string]$Source, [string]$Destination) {
  if (Test-Path -LiteralPath $Destination) {
    Remove-Item -LiteralPath $Destination -Recurse -Force
  }
  Copy-Item -LiteralPath $Source -Destination $Destination -Recurse -Force
}

function Invoke-DownloadPackage([string]$Option) {
  $dataDir = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $env:USERPROFILE 'AppData\Local' }
  $packageDir = Join-Path $dataDir 'herdr-pane-labels'
  $staging = Join-Path $dataDir '.herdr-pane-labels-install'
  $origin = 'https://github.com/houseandann/herdr-pane-labels'

  New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
  if (Test-Path -LiteralPath $staging) {
    Fail "Another installation is using $staging."
  }
  New-Item -ItemType Directory -Path $staging -Force | Out-Null

  $installed = $false
  try {
    if (Test-Path -LiteralPath $packageDir) {
      $item = Get-Item -LiteralPath $packageDir -Force
      if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Fail "$packageDir must be a directory and not a symlink."
      }
      Write-Output 'Updating Herdr Pane Labels...'
    } else {
      Write-Output 'Downloading Herdr Pane Labels...'
    }

    $zipPath = Join-Path $staging 'package.zip'
    $extractDir = Join-Path $staging 'extract'
    $packageStage = Join-Path $staging 'package'

    Invoke-WebRequest -Uri "$origin/archive/refs/heads/main.zip" -OutFile $zipPath -UseBasicParsing
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

    $inner = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
    if (-not $inner) {
      Fail 'The downloaded package is incomplete.'
    }
    Move-Item -LiteralPath $inner.FullName -Destination $packageStage

    $required = @(
      'install.ps1',
      'bin\herdr-labels.ps1',
      'bin\herdr-labels.cmd',
      'mods\pane-labels\mod.json',
      'mods\pane-labels-menu\mod.json'
    )
    foreach ($rel in $required) {
      if (-not (Test-Path -LiteralPath (Join-Path $packageStage $rel) -PathType Leaf)) {
        Fail 'The downloaded package is incomplete.'
      }
    }

    $samePackage = (Test-Path -LiteralPath $packageDir -PathType Container) -and
      (Test-SameFile (Join-Path $packageDir 'install.ps1') (Join-Path $packageStage 'install.ps1')) -and
      (Test-SameFile (Join-Path $packageDir 'bin\herdr-labels.ps1') (Join-Path $packageStage 'bin\herdr-labels.ps1')) -and
      (Test-SameFile (Join-Path $packageDir 'bin\herdr-labels.cmd') (Join-Path $packageStage 'bin\herdr-labels.cmd')) -and
      (Test-SameModFiles (Join-Path $packageDir 'mods\pane-labels') (Join-Path $packageStage 'mods\pane-labels')) -and
      (Test-SameModFiles (Join-Path $packageDir 'mods\pane-labels-menu') (Join-Path $packageStage 'mods\pane-labels-menu'))

    if ($samePackage) {
      & (Join-Path $packageDir 'install.ps1') $Option
      if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
      }
      $installed = $true
      return
    }

    if (Test-Path -LiteralPath $packageDir) {
      Move-Item -LiteralPath $packageDir -Destination (Join-Path $staging 'previous')
    }
    try {
      Move-Item -LiteralPath $packageStage -Destination $packageDir
    } catch {
      Fail 'Could not place the downloaded package in the installation directory.'
    }

    & (Join-Path $packageDir 'install.ps1') $Option
    if ($LASTEXITCODE -ne 0) {
      exit $LASTEXITCODE
    }
    $installed = $true
  } finally {
    $previousDir = Join-Path $staging 'previous'
    if ((Test-Path -LiteralPath $previousDir -PathType Container) -and -not $installed) {
      try {
        if (Test-Path -LiteralPath $packageDir) {
          Move-Item -LiteralPath $packageDir -Destination (Join-Path $staging 'failed-package')
        }
        Move-Item -LiteralPath $previousDir -Destination $packageDir
        [Console]::Error.WriteLine('Restored the previous package after installation failed.')
      } catch {
        [Console]::Error.WriteLine("Could not restore the previous package. It is still at $previousDir.")
      }
    }
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Format-Win32Arg([string]$Arg) {
  if ($Arg -eq '') { return '""' }
  if ($Arg -notmatch '[\s"]') { return $Arg }
  $sb = [System.Text.StringBuilder]::new('"')
  $backslashes = 0
  foreach ($ch in $Arg.ToCharArray()) {
    if ($ch -eq '\') {
      $backslashes++
    } elseif ($ch -eq '"') {
      $null = $sb.Append('\', $backslashes * 2 + 1)
      $null = $sb.Append('"')
      $backslashes = 0
    } else {
      if ($backslashes -gt 0) {
        $null = $sb.Append('\', $backslashes)
        $backslashes = 0
      }
      $null = $sb.Append($ch)
    }
  }
  if ($backslashes -gt 0) {
    $null = $sb.Append('\', $backslashes * 2)
  }
  $null = $sb.Append('"')
  return $sb.ToString()
}

function Invoke-HerdrApp([string[]]$CmdArgs) {
  $exe = (Get-Command herdr-app -ErrorAction Stop).Source
  $psi = [System.Diagnostics.ProcessStartInfo]::new($exe)
  $psi.Arguments = ($CmdArgs | ForEach-Object { Format-Win32Arg $_ }) -join ' '
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = $Utf8NoBom
  $psi.StandardErrorEncoding = $Utf8NoBom
  $psi.CreateNoWindow = $true

  $proc = [System.Diagnostics.Process]::Start($psi)
  $outTask = $proc.StandardOutput.ReadToEndAsync()
  $errTask = $proc.StandardError.ReadToEndAsync()
  $proc.WaitForExit()
  [System.Threading.Tasks.Task]::WaitAll(@($outTask, $errTask))

  return [PSCustomObject]@{
    ExitCode = $proc.ExitCode
    Stdout   = $outTask.Result
    Stderr   = $errTask.Result
  }
}

function Invoke-HerdrJson([string[]]$CmdArgs) {
  $res = Invoke-HerdrApp $CmdArgs
  if ($res.ExitCode -ne 0) {
    $detail = if ($res.Stderr) { $res.Stderr.Trim() } else { $res.Stdout.Trim() }
    throw $detail
  }
  return $res.Stdout
}

function Test-LayoutModsAvailable([object]$Node, [string]$ModsDir) {
  if ($null -eq $Node) {
    return $true
  }
  if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [string])) {
    foreach ($item in $Node) {
      if (-not (Test-LayoutModsAvailable $item $ModsDir)) {
        return $false
      }
    }
    return $true
  }
  $props = $Node.PSObject.Properties
  if ($props['content'] -and $props['content'].Value) {
    $content = $props['content'].Value
    if ($content.PSObject.Properties['mod'] -and ($content.mod -is [string]) -and $content.mod) {
      $modJson = Join-Path (Join-Path $ModsDir $content.mod) 'mod.json'
      if (-not (Test-Path -LiteralPath $modJson -PathType Leaf)) {
        return $false
      }
    }
  }
  foreach ($prop in $props) {
    if ($prop.Value -and -not ($prop.Value -is [string]) -and -not ($prop.Value -is [ValueType])) {
      if (-not (Test-LayoutModsAvailable $prop.Value $ModsDir)) {
        return $false
      }
    }
  }
  return $true
}

$option = '--enable-menu'
$enableMenu = $true
$remaining = [System.Collections.Generic.List[string]]::new()
foreach ($arg in $CliArgs) {
  $remaining.Add($arg)
}

if ($remaining.Count -gt 0) {
  switch ($remaining[0]) {
    { $_ -in @('--enable-menu', '-EnableMenu') } {
      $remaining.RemoveAt(0)
    }
    { $_ -in @('--no-menu', '-NoMenu') } {
      $option = '--no-menu'
      $enableMenu = $false
      $remaining.RemoveAt(0)
    }
    { $_ -in @('-h', '--help', '-Help', '/?') } {
      Write-Usage
      exit 0
    }
  }
}

if ($remaining.Count -gt 0) {
  Write-Usage | ForEach-Object { [Console]::Error.WriteLine($_) }
  exit 2
}

$scriptPath = $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($scriptPath)) {
  Invoke-DownloadPackage $option
  exit 0
}

$appHome = if ($env:HERDR_APP_HOME) { $env:HERDR_APP_HOME } else { Join-Path $env:USERPROFILE '.config\herdr-app' }
$binDir = if ($env:HERDR_PANE_LABELS_BIN_DIR) { $env:HERDR_PANE_LABELS_BIN_DIR } else { Join-Path $env:USERPROFILE '.local\bin' }
$env:HERDR_APP_HOME = $appHome

$repo = Split-Path -Parent $scriptPath
if (-not (Get-Command herdr-app -ErrorAction SilentlyContinue)) {
  Fail 'herdr-app is required.'
}

$layout = $null
if ($enableMenu) {
  try {
    $statusRaw = Invoke-HerdrJson @('status')
    $statusObj = $statusRaw | ConvertFrom-Json
    $layout = $statusObj.layout
  } catch {
    Fail 'Open Herdr App to enable the terminal menu, or run with --no-menu to install only.'
  }
  if (-not ($layout -is [string]) -or [string]::IsNullOrEmpty($layout)) {
    Fail 'Could not determine the active layout.'
  }
}

$modsDestDir = Join-Path $appHome 'mods'
$sources = @(
  (Join-Path $repo 'mods\pane-labels'),
  (Join-Path $repo 'mods\pane-labels-menu')
)
$destinations = @(
  (Join-Path $modsDestDir 'pane-labels'),
  (Join-Path $modsDestDir 'pane-labels-menu')
)

$cliPsSource = Join-Path $repo 'bin\herdr-labels.ps1'
$cliCmdSource = Join-Path $repo 'bin\herdr-labels.cmd'
$cliPsDest = Join-Path $binDir 'herdr-labels.ps1'
$cliCmdDest = Join-Path $binDir 'herdr-labels.cmd'

if (-not (Test-Path -LiteralPath $cliPsSource -PathType Leaf) -or -not (Test-Path -LiteralPath $cliCmdSource -PathType Leaf)) {
  Fail "Missing CLI files in $repo\bin"
}
if ((Test-Path -LiteralPath $cliPsDest -PathType Container) -or (Test-Path -LiteralPath $cliCmdDest -PathType Container)) {
  Fail "$binDir\herdr-labels points to a directory."
}

for ($i = 0; $i -lt $sources.Count; $i++) {
  $src = $sources[$i]
  $dst = $destinations[$i]
  if (-not (Test-Path -LiteralPath $src)) {
    Fail "Missing release file $src"
  }
  if (-not (Test-Path -LiteralPath $dst)) {
    continue
  }
  if ((Test-Path -LiteralPath $dst -PathType Container) -and (Test-SameModFiles $src $dst)) {
    continue
  }
  Fail "$dst already exists with different contents. Keep a backup before moving it and retrying."
}

foreach ($modPath in @((Join-Path $repo 'mods\pane-labels'), (Join-Path $repo 'mods\pane-labels-menu'))) {
  $checkRes = Invoke-HerdrApp @('check', $modPath)
  if ($checkRes.Stdout) { [Console]::Out.Write($checkRes.Stdout) }
  if ($checkRes.Stderr) { [Console]::Error.Write($checkRes.Stderr) }
  if ($checkRes.ExitCode -ne 0) {
    exit $checkRes.ExitCode
  }
}

New-Item -ItemType Directory -Path $modsDestDir -Force | Out-Null
New-Item -ItemType Directory -Path $binDir -Force | Out-Null

for ($i = 0; $i -lt $sources.Count; $i++) {
  $src = $sources[$i]
  $dst = $destinations[$i]
  if (Test-Path -LiteralPath $dst) {
    Write-Output "Using $dst"
  } else {
    Copy-DirectoryClean $src $dst
    Write-Output "Installed $dst"
  }
}

$cliMatches = (Test-SameFile $cliPsSource $cliPsDest) -and (Test-SameFile $cliCmdSource $cliCmdDest)
if ($cliMatches) {
  Write-Output "Using $cliCmdDest"
} elseif ((Test-Path -LiteralPath $cliPsDest) -or (Test-Path -LiteralPath $cliCmdDest)) {
  if (Confirm-CliOverwrite $cliCmdDest) {
    Copy-Item -LiteralPath $cliPsSource -Destination $cliPsDest -Force
    Copy-Item -LiteralPath $cliCmdSource -Destination $cliCmdDest -Force
    Write-Output "Replaced $cliCmdDest"
  } else {
    Write-Output "Keeping existing $cliCmdDest"
  }
} else {
  Copy-Item -LiteralPath $cliPsSource -Destination $cliPsDest -Force
  Copy-Item -LiteralPath $cliCmdSource -Destination $cliCmdDest -Force
  Write-Output "Installed $cliCmdDest"
}

$pathEntries = ($env:PATH -split ';') | ForEach-Object { $_.Trim().TrimEnd('\') }
if ($pathEntries -notcontains $binDir.TrimEnd('\')) {
  Write-Output "Add $binDir to your PATH to run herdr-labels from any terminal."
}

if (-not $enableMenu) {
  exit 0
}

$layoutsDir = Join-Path $appHome 'layouts'
$layoutFile = Join-Path $layoutsDir "$layout.json"
$layoutObj = Get-Content -LiteralPath $layoutFile -Raw -Encoding UTF8 | ConvertFrom-Json
if ($layoutObj.PSObject.Properties['terminal_menu'] -and $layoutObj.terminal_menu -eq 'pane-labels-menu') {
  Write-Output "Edit labels is already enabled on layout $layout."
  exit 0
}

$cloneBase = "$layout-pane-labels"
$clone = $cloneBase
$cloneFile = Join-Path $layoutsDir "$clone.json"
$suffix = 2

while (Test-Path -LiteralPath $cloneFile) {
  $cloneObj = Get-Content -LiteralPath $cloneFile -Raw -Encoding UTF8 | ConvertFrom-Json
  $clonedFromName = if ($cloneObj.PSObject.Properties['cloned_from'] -and $cloneObj.cloned_from) { $cloneObj.cloned_from.name } else { $null }
  $terminalMenu = if ($cloneObj.PSObject.Properties['terminal_menu']) { $cloneObj.terminal_menu } else { $null }
  if ($clonedFromName -ne $layout -or $terminalMenu -ne 'pane-labels-menu') {
    Fail "$cloneFile already exists with different settings."
  }
  if (Test-LayoutModsAvailable $cloneObj $modsDestDir) {
    $switchArgs = @{ name = $clone } | ConvertTo-Json -Compress
    Invoke-HerdrJson @('do', 'layout.switch', $switchArgs) | Out-Null
    Write-Output "Enabled Edit labels on layout $clone."
    exit 0
  }
  $clone = "$cloneBase-$suffix"
  $cloneFile = Join-Path $layoutsDir "$clone.json"
  $suffix++
}

$cloneArgs = @{ name = $layout; as = $clone } | ConvertTo-Json -Compress
Invoke-HerdrJson @('do', 'layout.clone', $cloneArgs) | Out-Null

$newCloneObj = Get-Content -LiteralPath $cloneFile -Raw -Encoding UTF8 | ConvertFrom-Json
$newCloneObj | Add-Member -NotePropertyName 'terminal_menu' -NotePropertyValue 'pane-labels-menu' -Force
$updatedJson = $newCloneObj | ConvertTo-Json -Depth 100
[System.IO.File]::WriteAllText($cloneFile, $updatedJson, $Utf8NoBom)

Write-Output "Enabled Edit labels on layout $clone."
