[CmdletBinding()]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Usage {
  Write-Output 'Usage: herdr-labels [--] [SPACE]'
}

$remaining = [System.Collections.Generic.List[string]]::new()
foreach ($arg in $CliArgs) {
  $remaining.Add($arg)
}

if ($remaining.Count -gt 0 -and ($remaining[0] -eq '-h' -or $remaining[0] -eq '--help')) {
  Write-Usage
  exit 0
}

if ($remaining.Count -gt 0) {
  if ($remaining[0] -eq '--') {
    $remaining.RemoveAt(0)
  } elseif ($remaining[0].StartsWith('-')) {
    Write-Usage | ForEach-Object { [Console]::Error.WriteLine($_) }
    exit 2
  }
}

if ($remaining.Count -gt 1) {
  Write-Usage | ForEach-Object { [Console]::Error.WriteLine($_) }
  exit 2
}

$spaceFilter = if ($remaining.Count -eq 1) { $remaining[0] } else { $null }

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

function Invoke-ProcessUtf8([string]$Command, [string[]]$CmdArgs, [string]$StdinText = $null) {
  $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
  $exe = (Get-Command $Command -ErrorAction Stop).Source
  $psi = [System.Diagnostics.ProcessStartInfo]::new($exe)
  $psi.Arguments = ($CmdArgs | ForEach-Object { Format-Win32Arg $_ }) -join ' '
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = ($null -ne $StdinText)
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = $utf8NoBom
  $psi.StandardErrorEncoding = $utf8NoBom
  $psi.CreateNoWindow = $true

  $proc = [System.Diagnostics.Process]::Start($psi)
  if ($null -ne $StdinText) {
    $writer = [System.IO.StreamWriter]::new($proc.StandardInput.BaseStream, $utf8NoBom)
    $writer.Write($StdinText)
    $writer.Flush()
    $writer.Close()
  }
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

$lsRes = Invoke-ProcessUtf8 'herdr-app' @('ls')
if ($lsRes.ExitCode -ne 0) {
  if ($lsRes.Stderr) { [Console]::Error.Write($lsRes.Stderr) }
  exit $lsRes.ExitCode
}
$layout = $lsRes.Stdout | ConvertFrom-Json

$spaces = @($layout.spaces)
if ($null -ne $spaceFilter) {
  $spaces = @($spaces | Where-Object { $_.name -eq $spaceFilter })
  if ($spaces.Count -eq 0) {
    [Console]::Error.WriteLine("No Space named `"$spaceFilter`".")
    exit 1
  }
}

$machines = @($spaces | ForEach-Object { $_.machine } | Select-Object -Unique)
$responses = @()

if ($machines.Count -gt 0) {
  $requests = [System.Collections.Generic.List[string]]::new()
  $requests.Add((@{
    jsonrpc = '2.0'
    id      = 0
    method  = 'terminal.list'
    params  = @{}
  } | ConvertTo-Json -Compress))

  foreach ($machine in $machines) {
    $machineId = if ($null -eq $machine) { '' } else { [string]$machine }
    $requests.Add((@{
      jsonrpc = '2.0'
      id      = $machineId
      method  = 'doc.get'
      params  = @{
        name = 'herdr-app'
        on   = $machine
      }
    } | ConvertTo-Json -Compress))
  }

  $hcRes = Invoke-ProcessUtf8 'hc' @('connect') ($requests -join "`n")

  if ($hcRes.ExitCode -eq 0) {
    $rawResponses = $hcRes.Stdout -split "\r?\n"
    foreach ($line in $rawResponses) {
      $trimmed = ([string]$line).Trim()
      if (-not $trimmed) { continue }
      $resp = $trimmed | ConvertFrom-Json
      $responses += $resp
      if ($resp.PSObject.Properties['error'] -and $resp.error) {
        $prefix = if ($resp.id -eq 0) {
          'Could not read terminal details'
        } else {
          $target = if ([string]::IsNullOrEmpty([string]$resp.id)) { 'this computer' } else { [string]$resp.id }
          "Could not read pane names for $target"
        }
        [Console]::Error.WriteLine("$prefix. $($resp.error.message)")
      }
    }
  } else {
    [Console]::Error.WriteLine('Could not read pane names or terminal details from Herdr Core.')
  }
}

$builtInKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
  'herdr.space', 'herdr.tab', 'herdr.seen', 'herdr.pinned', 'herdr.right-click', 'where'
))
$knownShells = [System.Collections.Generic.HashSet[string]]::new(
  [string[]]@('bash', 'dash', 'fish', 'ksh', 'nu', 'sh', 'tcsh', 'zsh', 'pwsh', 'powershell', 'cmd'),
  [System.StringComparer]::OrdinalIgnoreCase
)

function Get-CustomLabels($LabelsObj) {
  if ($null -eq $LabelsObj) {
    return @('-')
  }
  $items = [System.Collections.Generic.List[string]]::new()
  $props = $LabelsObj.PSObject.Properties | Sort-Object Name
  foreach ($prop in $props) {
    if (-not $builtInKeys.Contains($prop.Name)) {
      $items.Add("$($prop.Name)=$($prop.Value)")
    }
  }
  if ($items.Count -gt 0) {
    return $items.ToArray()
  }
  return @('-')
}

function Get-DisplayName($Terminal, [string]$App, [string]$Address) {
  $rawProgram = ''
  if ($Terminal) {
    if ($Terminal.PSObject.Properties['foreground'] -and $Terminal.foreground -and $Terminal.foreground.PSObject.Properties['name'] -and $Terminal.foreground.name) {
      $rawProgram = [string]$Terminal.foreground.name
    } elseif ($Terminal.PSObject.Properties['argv'] -and $Terminal.argv -and $Terminal.argv.Count -gt 0) {
      $rawProgram = [string]$Terminal.argv[0]
    }
  }
  $program = if ($rawProgram) { ($rawProgram -split '[/\\]')[-1] } else { '' }
  $programBase = $program -replace '\.exe$', ''
  $title = if ($Terminal -and $Terminal.PSObject.Properties['title'] -and $Terminal.title) { [string]$Terminal.title } else { '' }

  if (-not [string]::IsNullOrEmpty($App)) {
    $words = $App -split '-' | ForEach-Object {
      if ($_.Length -gt 0) { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) } else { '' }
    }
    return ($words -join ' ')
  }
  if ($programBase -and $knownShells.Contains($programBase)) {
    return $program
  }
  if ($title -and $title -ne $Address -and ($title -notmatch '^t[0-9]+$')) {
    return $title
  }
  if ($program) {
    return $program
  }
  return '-'
}

function Collect-PaneNames($Node, [string]$Prefix, [hashtable]$Names) {
  if ($null -eq $Node) { return }
  $hasTerminal = $Node.PSObject.Properties['content'] -and $Node.content -and $Node.content.PSObject.Properties['terminal'] -and $Node.content.terminal
  $title = if ($Node.PSObject.Properties['title'] -and $Node.title) { [string]$Node.title } else { '' }
  if ($hasTerminal -and $title) {
    $Names["$Prefix$($Node.id)"] = $title
  }
  if ($Node.PSObject.Properties['children'] -and $Node.children) {
    foreach ($child in $Node.children) {
      Collect-PaneNames $child $Prefix $Names
    }
  }
}

$names = @{}
$terminals = @{}

foreach ($resp in $responses) {
  if ($resp.PSObject.Properties['error'] -and $resp.error) { continue }
  if ($resp.id -is [string] -and $resp.PSObject.Properties['result'] -and $resp.result -and $resp.result.value) {
    $prefix = if ($resp.id -eq '') { '' } else { "$($resp.id)/" }
    foreach ($sp in @($resp.result.value.spaces)) {
      foreach ($tb in @($sp.tabs)) {
        if ($tb.root) {
          Collect-PaneNames $tb.root $prefix $names
        }
      }
    }
  } elseif ($resp.id -eq 0 -and $resp.PSObject.Properties['result'] -and $resp.result) {
    foreach ($term in @($resp.result.terminals)) {
      if ($term.address) {
        $terminals[$term.address] = $term
      }
    }
  }
}

$rows = [System.Collections.Generic.List[object]]::new()
$rows.Add([PSCustomObject]@{
  Pane   = @('Space', 'Tab', 'Terminal', 'Pane')
  Labels = @('Labels')
})

foreach ($space in $spaces) {
  foreach ($tab in @($space.tabs)) {
    foreach ($item in @($tab.terminals)) {
      $termAddr = [string]$item.terminal
      $terminal = $terminals[$termAddr]
      $paneId = [string]$item.pane
      $appName = if ($item.PSObject.Properties['app'] -and $item.app) {
        [string]$item.app
      } elseif ($terminal -and $terminal.PSObject.Properties['status'] -and $terminal.status -and $terminal.status.PSObject.Properties['app'] -and $terminal.status.app) {
        [string]$terminal.status.app
      } else {
        ''
      }
      $paneName = if ($names.ContainsKey($paneId)) {
        $names[$paneId]
      } else {
        Get-DisplayName $terminal $appName $termAddr
      }
      $termLabels = if ($terminal -and $terminal.PSObject.Properties['labels']) { $terminal.labels } else { $null }
      $rows.Add([PSCustomObject]@{
        Pane   = @(
          [string]$space.name,
          [string]$tab.name,
          $termAddr,
          [string]$paneName
        )
        Labels = Get-CustomLabels $termLabels
      })
    }
  }
}

$colWidths = @(0, 0, 0, 0)
foreach ($row in $rows) {
  for ($c = 0; $c -lt 4; $c++) {
    $len = ([string]$row.Pane[$c]).Length
    if ($len -gt $colWidths[$c]) {
      $colWidths[$c] = $len
    }
  }
}

$labelsColumn = ($colWidths | ForEach-Object { $_ + 2 } | Measure-Object -Sum).Sum

for ($r = 0; $r -lt $rows.Count; $r++) {
  if ($r -gt 1) {
    Write-Output ''
  }
  $row = $rows[$r]
  $prefix = ''
  for ($c = 0; $c -lt 4; $c++) {
    $cell = [string]$row.Pane[$c]
    $prefix += $cell.PadRight($colWidths[$c] + 2)
  }
  $labels = @($row.Labels)
  Write-Output "$prefix$($labels[0])"
  if ($r -eq 0) {
    Write-Output ('-' * ($labelsColumn + $labels[0].Length))
  }
  for ($i = 1; $i -lt $labels.Count; $i++) {
    Write-Output ((' ' * $labelsColumn) + $labels[$i])
  }
}
