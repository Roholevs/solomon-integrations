<#
.SYNOPSIS
  Solomon (local AI) for Claude Code, Codex, OpenCode, Cursor and Claude Desktop on Windows.

.DESCRIPTION
  Downloads the latest solomon-cli release from github.com/Roholevs/solomon-cli, verifies it
  against SHA256SUMS from the same release (refuses on mismatch), installs it to
  %USERPROFILE%\.local\bin\solomon.exe, lets you choose the code and chat models, and
  registers Solomon with the tools it finds. Every config file is backed up before it is
  changed (%USERPROFILE%\.solomon\backups). No telemetry.

.EXAMPLE
  .\install.ps1                         # interactive
  .\install.ps1 -Yes -Code C:\Models\a.gguf -Chat C:\Models\b.gguf
  .\install.ps1 -Update                 # update the CLI if a newer release exists
  .\install.ps1 -Uninstall [-Purge]     # remove registrations, restore unchanged configs
  .\install.ps1 -EnableAutoUpdate       # daily Task Scheduler job (off by default)
#>
[CmdletBinding()]
param(
  [switch]$Yes,
  [switch]$Update,
  [switch]$Uninstall,
  [switch]$Purge,
  [switch]$EnableAutoUpdate,
  [switch]$DisableAutoUpdate,
  [switch]$ListModels,
  [string]$Code,
  [string]$Chat,
  [int]$Port = 8080,
  [int]$ChatPort = 8081,
  [string]$Hosts = "detected",
  [switch]$Replace
)
$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

$Repo        = if ($env:SOLOMON_REPO) { $env:SOLOMON_REPO } else { "Roholevs/solomon-cli" }
$SolomonHome = Join-Path $HOME ".solomon"
$BinDir      = Join-Path $HOME ".local\bin"
$Exe         = Join-Path $BinDir "solomon.exe"
$ConfigFile  = Join-Path $SolomonHome "config"
$Manifest    = Join-Path $SolomonHome "integrations.manifest"
$MarkerBegin = "# >>> solomon-integrations (managed block; remove with: install.ps1 -Uninstall) >>>"
$MarkerEnd   = "# <<< solomon-integrations <<<"
$MdBegin     = "<!-- >>> solomon-integrations (managed block) >>> -->"
$MdEnd       = "<!-- <<< solomon-integrations <<< -->"
$Stamp       = Get-Date -Format "yyyyMMdd-HHmmss"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Say($m) { Write-Host $m }
function Confirm-Step($q) {
  if ($Yes) { return $true }
  $a = Read-Host "$q [y/N]"
  return ($a -match '^(y|yes)$')
}
function Get-Cfg($k) {
  if (-not (Test-Path $ConfigFile)) { return "" }
  $l = Get-Content $ConfigFile | Where-Object { $_ -like "$k=*" } | Select-Object -Last 1
  if ($l) { return $l.Substring($k.Length + 1) } else { return "" }
}
function Set-Cfg($k, $v) {
  New-Item -ItemType Directory -Force -Path $SolomonHome | Out-Null
  $lines = @(); if (Test-Path $ConfigFile) { $lines = @(Get-Content $ConfigFile | Where-Object { $_ -notlike "$k=*" }) }
  $lines += "$k=$v"; Set-Content -Path $ConfigFile -Value $lines -Encoding UTF8
}
function Compare-Ver($a, $b) {
  $pa = ($a -replace '^v','' -replace '[-+].*$','').Split('.'); $pb = ($b -replace '^v','' -replace '[-+].*$','').Split('.')
  for ($i = 0; $i -lt 3; $i++) {
    $x = 0; $y = 0
    if ($i -lt $pa.Length) { [void][int]::TryParse($pa[$i], [ref]$x) }
    if ($i -lt $pb.Length) { [void][int]::TryParse($pb[$i], [ref]$y) }
    if ($x -gt $y) { return 1 }; if ($x -lt $y) { return -1 }
  }
  return 0
}
function Get-InstalledVersion {
  if (Test-Path $Exe) {
    try { $o = & $Exe --version 2>$null; if ($o -match 'solomon (\d+\.\d+\.\d+)') { return $Matches[1] } } catch {}
  }
  $vf = Join-Path $SolomonHome "version"
  if (Test-Path $vf) { return (Get-Content $vf -TotalCount 1) }
  return ""
}
function Get-LatestTag {
  $r = Invoke-RestMethod -UseBasicParsing -Headers @{ Accept = "application/vnd.github+json" } -Uri "https://api.github.com/repos/$Repo/releases/latest"
  if ($r.tag_name -notmatch '^v?\d+\.\d+\.\d+([.-][A-Za-z0-9.]+)?$') { throw "unexpected tag: $($r.tag_name)" }
  return $r.tag_name
}

function Install-Release($tag) {
  $arch = $env:PROCESSOR_ARCHITECTURE
  if ($arch -ne "AMD64") { throw "No Solomon CLI build for Windows $arch (x86_64 only)" }
  $ver = $tag.TrimStart('v'); $asset = "solomon-cli-$ver-windows-x86_64.zip"
  $base = "https://github.com/$Repo/releases/download/$tag"
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("solomon-" + [Guid]::NewGuid())
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    Say "Downloading $asset ..."
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset" -OutFile (Join-Path $tmp $asset)
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS" -OutFile (Join-Path $tmp "SHA256SUMS")
    $line = Get-Content (Join-Path $tmp "SHA256SUMS") | Where-Object { ($_ -split '\s+')[1] -in @($asset, "*$asset") } | Select-Object -First 1
    if (-not $line) { throw "SHA256SUMS of $tag has no entry for $asset; refusing to install" }
    $expected = ($line -split '\s+')[0].ToLower()
    $actual = (Get-FileHash -Algorithm SHA256 (Join-Path $tmp $asset)).Hash.ToLower()
    if ($expected -ne $actual) { throw "checksum mismatch for $asset (expected $expected, got $actual); refusing to install" }
    Say "Checksum OK ($actual)"
    Expand-Archive -Path (Join-Path $tmp $asset) -DestinationPath (Join-Path $tmp "x")
    $found = Get-ChildItem -Recurse -File -Path (Join-Path $tmp "x") -Filter "solomon.exe" | Select-Object -First 1
    if (-not $found) { throw "archive has no solomon.exe" }
    New-Item -ItemType Directory -Force -Path $BinDir, $SolomonHome | Out-Null
    $new = Join-Path $BinDir ".solomon.new.exe"
    Copy-Item $found.FullName $new -Force
    & $new --version | Out-Null
    Move-Item -Force $new $Exe     # replace in one step
    Set-Content -Path (Join-Path $SolomonHome "version") -Value $ver
    Say "Installed Solomon CLI $ver to $Exe"
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (($userPath -split ';') -notcontains $BinDir) {
      if (Confirm-Step "Add $BinDir to your user PATH?") {
        [Environment]::SetEnvironmentVariable("Path", ($userPath.TrimEnd(';') + ";$BinDir"), "User")
        Say "PATH updated (open a new terminal)."
      }
    }
  } finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

function Invoke-UpdateCheck([switch]$InstallIfMissing) {
  $tag = Get-LatestTag; $latest = $tag.TrimStart('v'); $cur = Get-InstalledVersion
  if ($cur -and (Compare-Ver $cur $latest) -ge 0) { Say "Solomon CLI $cur is up to date (latest release $latest)."; return $false }
  if (-not $cur -and -not $InstallIfMissing) { Say "Solomon CLI is not installed."; return $false }
  Install-Release $tag
  if ($cur) { Say "Updated $cur -> $latest. Restart your AI tools to reconnect." }
  return $true
}

# ---- manifest / backups (same format as solomon-setup.sh; "-" = empty) ----
function Get-Entry($kind, $target) {
  if (-not (Test-Path $Manifest)) { return $null }
  Get-Content $Manifest | ForEach-Object { $p = $_ -split "`t"; if ($p[0] -eq $kind -and $p[1] -eq $target) { $p } } | Select-Object -Last 1
}
function Set-Entry($kind, $target, $backup, $sha) {
  New-Item -ItemType Directory -Force -Path $SolomonHome | Out-Null
  $lines = @(); if (Test-Path $Manifest) { $lines = @(Get-Content $Manifest | Where-Object { $p = $_ -split "`t"; -not ($p[0] -eq $kind -and $p[1] -eq $target) }) }
  if (-not $backup) { $backup = "-" }; if (-not $sha) { $sha = "-" }
  $lines += "$kind`t$target`t$backup`t$sha"; Set-Content -Path $Manifest -Value $lines -Encoding UTF8
}
function Remove-Entry($kind, $target) {
  if (-not (Test-Path $Manifest)) { return }
  $lines = @(Get-Content $Manifest | Where-Object { $p = $_ -split "`t"; -not ($p[0] -eq $kind -and $p[1] -eq $target) })
  Set-Content -Path $Manifest -Value $lines -Encoding UTF8
}
function Get-Sha($f) { if (Test-Path $f) { (Get-FileHash -Algorithm SHA256 $f).Hash.ToLower() } else { "" } }
function Start-Edit($kind, $f) {
  $e = Get-Entry $kind $f
  if ($e -and $e[3] -eq (Get-Sha $f)) { return $(if ($e[2] -eq "-") { "" } else { $e[2] }) }
  if (-not (Test-Path $f)) { return "" }
  $dest = Join-Path $SolomonHome ("backups\$Stamp\" + ($f -replace '[:\\/]', '_'))
  New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
  Copy-Item $f $dest -Force; Say "  backup: $dest"; return $dest
}
function Read-Json($f) { if ((Test-Path $f) -and (Get-Item $f).Length -gt 0) { Get-Content $f -Raw | ConvertFrom-Json } else { [pscustomobject]@{} } }
function Write-Json($f, $obj) {
  New-Item -ItemType Directory -Force -Path (Split-Path $f) | Out-Null
  $json = $obj | ConvertTo-Json -Depth 32
  [IO.File]::WriteAllText($f, $json + "`n", (New-Object Text.UTF8Encoding($false)))
}
function Set-Prop($obj, $name, $value) {
  if ($obj.PSObject.Properties[$name]) { $obj.$name = $value } else { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value }
}
function Get-Child($obj, $name) {
  if (-not $obj.PSObject.Properties[$name] -or $null -eq $obj.$name) { Set-Prop $obj $name ([pscustomobject]@{}) }
  return $obj.$name
}

# ---- models ----
function Find-Models {
  $dirs = @("$HOME\Models", "$HOME\.solomon\models", "$HOME\.lmstudio\models", "$HOME\.cache\lm-studio\models",
            "$HOME\.cache\huggingface\hub", "$HOME\Downloads")
  $seen = @{}
  foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { continue }
    Get-ChildItem -Path $d -Recurse -Depth 4 -File -Include *.gguf, *.solomon -ErrorAction SilentlyContinue |
      Where-Object { $_.Length -gt 50MB -and $_.Name -notmatch '-000(0[2-9]|[1-9]\d)-of-' } |
      ForEach-Object { if (-not $seen[$_.FullName]) { $seen[$_.FullName] = 1; $_ } }
  }
}
function Show-Models {
  $mem = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
  Say ("This computer has {0:N0} GB of memory: model files up to ~{1:N0} GB fit comfortably." -f ($mem / 1GB), [math]::Max(0, (0.75 * $mem - 2GB) / 1GB))
  $i = 0
  $list = @(Find-Models | Sort-Object Length)
  foreach ($m in $list) {
    $i++; $need = $m.Length + 2GB
    $fit = if ($need -le 0.75 * $mem) { "fits" } elseif ($need -le $mem) { "tight" } else { "too big (solomon optimize may help)" }
    Say ("{0,2}) {1,8:N1} GB  {2,-36} {3}" -f $i, ($m.Length / 1GB), $fit, $m.FullName)
  }
  if ($i -eq 0) { Say "No GGUF or .solomon models found in ~\Models, LM Studio or the Hugging Face cache." }
  return $list
}
function Resolve-Model($arg, $list) {
  if (-not $arg) { return "" }
  if ($arg -match '^\d+$') { return $list[[int]$arg - 1].FullName }
  if (-not (Test-Path $arg)) { throw "no such model file: $arg" }
  return (Resolve-Path $arg).Path
}

# ---- registrations ----
function Get-McpArgs($m) { if ($m) { @("mcp", "--engine", "auto", "--file", $m) } else { @("mcp", "--engine", "auto") } }
function Get-Id($m) { if ($m) { [IO.Path]::GetFileNameWithoutExtension($m) } else { "solomon" } }

function Register-JsonMcp($kind, $label, $f, $model, [switch]$WithType) {
  $o = Read-Json $f; $servers = Get-Child $o "mcpServers"
  if ($servers.PSObject.Properties["solomon"] -and -not (Get-Entry $kind $f) -and -not $Replace) {
    Say "${label}: an MCP server 'solomon' already exists in $f (not ours); kept. Use -Replace to overwrite."; return
  }
  if (-not (Confirm-Step "${label}: add MCP server 'solomon' to $f?")) { return }
  $b = Start-Edit $kind $f
  $val = [ordered]@{}; if ($WithType) { $val.type = "stdio" }; $val.command = $Exe; $val.args = @(Get-McpArgs $model)
  Set-Prop $servers "solomon" ([pscustomobject]$val)
  Write-Json $f $o; Set-Entry $kind $f $b (Get-Sha $f)
  Say "${label}: MCP server 'solomon' added (restart $label)"
}

function Register-ClaudeCode($model) {
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Say "Claude Code: not found, skipped"; return }
  & claude mcp get solomon *> $null; $exists = ($LASTEXITCODE -eq 0)
  if ($exists -and -not (Get-Entry "claude-mcp" "user") -and -not $Replace) { Say "Claude Code: MCP server 'solomon' exists (not ours); kept. Use -Replace."; return }
  if (-not (Confirm-Step "Claude Code: register MCP server 'solomon' (user scope)?")) { return }
  if ($exists) { & claude mcp remove solomon --scope user | Out-Null }
  $mcpArgs = @(Get-McpArgs $model)
  & claude mcp add --scope user solomon -- $Exe @mcpArgs
  Set-Entry "claude-mcp" "user" "" ""
  $src = Join-Path $PSScriptRoot "agents\solomon-coder.md"; $dst = Join-Path $HOME ".claude\agents\solomon-coder.md"
  if ((Test-Path $src) -and ((-not (Test-Path $dst)) -or (Get-Entry "file" $dst) -or $Replace)) {
    $b = Start-Edit "file" $dst
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    Copy-Item $src $dst -Force; Set-Entry "file" $dst $b (Get-Sha $dst); Say "Claude Code: subagent solomon-coder installed"
  }
}

function Remove-Block($f, $begin, $end) {
  if (-not (Test-Path $f)) { return @() }
  $out = New-Object System.Collections.Generic.List[string]; $skip = $false
  foreach ($l in (Get-Content $f)) { if ($l -eq $begin) { $skip = $true; continue }; if ($skip -and $l -eq $end) { $skip = $false; continue }; if (-not $skip) { $out.Add($l) } }
  while ($out.Count -gt 0 -and $out[$out.Count - 1].Trim() -eq "") { $out.RemoveAt($out.Count - 1) }
  return ,$out.ToArray()
}
function TomlStr($s) { '"' + ($s -replace '\\', '\\' -replace '"', '\"') + '"' }

function Register-Codex($model) {
  $dir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME ".codex" }
  if (-not ((Get-Command codex -ErrorAction SilentlyContinue) -or (Test-Path $dir))) { Say "Codex: not found, skipped"; return }
  $f = Join-Path $dir "config.toml"
  $rest = @(Remove-Block $f $MarkerBegin $MarkerEnd)
  if ($rest | Where-Object { $_ -match '^\[(mcp_servers|model_providers)\.solomon\]' }) { Say "Codex: $f already defines 'solomon' outside the managed block; unchanged"; return }
  if (-not (Confirm-Step "Codex: add MCP server 'solomon' to $f?")) { return }
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $b = Start-Edit "codex" $f
  $argList = (@(Get-McpArgs $model) | ForEach-Object { TomlStr $_ }) -join ", "
  $block = @($MarkerBegin, "[mcp_servers.solomon]", "command = $(TomlStr $Exe)", "args = [$argList]", "startup_timeout_sec = 30", "tool_timeout_sec = 600")
  $help = (& $Exe serve --help 2>&1) -join "`n"
  if ($help -match '/v1/responses') {
    $block += @("", "[model_providers.solomon]", 'name = "Solomon code (local)"', "base_url = `"http://127.0.0.1:$Port/v1`"", 'wire_api = "responses"')
  } else {
    Say "Codex: no model provider (Codex needs the Responses API; this Solomon CLI serves /v1/chat/completions). Solomon is available as MCP tools."
  }
  $block += $MarkerEnd
  $content = @($rest); if ($content.Count -gt 0) { $content += "" }; $content += $block
  [IO.File]::WriteAllText($f, ($content -join "`n") + "`n", (New-Object Text.UTF8Encoding($false)))
  Set-Entry "codex" $f $b (Get-Sha $f); Say "Codex: MCP server 'solomon' added to $f"
  $src = Join-Path $PSScriptRoot "skills\solomon-setup\assets\codex-AGENTS-snippet.md"; $af = Join-Path $dir "AGENTS.md"
  if (Test-Path $src) {
    $b = Start-Edit "codex-agents" $af
    $c = @(Remove-Block $af $MdBegin $MdEnd); if ($c.Count -gt 0) { $c += "" }
    $c += $MdBegin; $c += Get-Content $src; $c += $MdEnd
    [IO.File]::WriteAllText($af, ($c -join "`n") + "`n", (New-Object Text.UTF8Encoding($false)))
    Set-Entry "codex-agents" $af $b (Get-Sha $af)
  }
}

function Register-OpenCode($model, $chat) {
  $dir = Join-Path $HOME ".config\opencode"
  if (-not ((Get-Command opencode -ErrorAction SilentlyContinue) -or (Test-Path $dir))) { Say "OpenCode: not found, skipped"; return }
  $f = Join-Path $dir "opencode.json"
  try { $o = Read-Json $f } catch { Say "OpenCode: $f is not plain JSON; not edited"; return }
  if (-not (Confirm-Step "OpenCode: add provider(s) 'solomon' and MCP server 'solomon' to $f?")) { return }
  $b = Start-Edit "opencode" $f
  if (-not $o.PSObject.Properties['$schema']) { Set-Prop $o '$schema' "https://opencode.ai/config.json" }
  $prov = Get-Child $o "providers"
  $mk = { param($name, $port, $ids) $models = [ordered]@{}; foreach ($i in $ids) { $models[$i] = @{ name = "$i (Solomon)" } }
          [pscustomobject]@{ name = $name; package = "@opencode/ai/providers/openai-compatible"; settings = @{ baseURL = "http://127.0.0.1:$port/v1" }; models = [pscustomobject]$models } }
  if ($chat -and $chat -ne $model) {
    Set-Prop $prov "solomon" (& $mk "Solomon code (local)" $Port @(Get-Id $model))
    Set-Prop $prov "solomon-chat" (& $mk "Solomon chat (local)" $ChatPort @(Get-Id $chat))
  } else {
    Set-Prop $prov "solomon" (& $mk "Solomon (local)" $Port @(Get-Id $model))
    if ($prov.PSObject.Properties["solomon-chat"]) { $prov.PSObject.Properties.Remove("solomon-chat") }
  }
  $servers = Get-Child (Get-Child $o "mcp") "servers"
  Set-Prop $servers "solomon" ([pscustomobject]@{ type = "local"; command = @($Exe) + @(Get-McpArgs $model) })
  Write-Json $f $o; Set-Entry "opencode" $f $b (Get-Sha $f); Say "OpenCode: added to $f (run solomon serve, then pick the Solomon model with /models)"
}

function Invoke-Register {
  $model = Get-Cfg "code_model"; $chat = Get-Cfg "chat_model"
  $all = @("claude-code", "codex", "opencode", "cursor", "claude-desktop")
  $list = if ($Hosts -in @("detected", "all")) { $all } else { $Hosts.Split(',') }
  foreach ($h in $list) {
    switch ($h.Trim()) {
      "claude-code" { Register-ClaudeCode $model }
      "codex" { Register-Codex $model }
      "opencode" { Register-OpenCode $model $chat }
      "cursor" { if ((Test-Path "$HOME\.cursor") -or (Get-Command cursor -ErrorAction SilentlyContinue)) { Register-JsonMcp "cursor" "Cursor" "$HOME\.cursor\mcp.json" $model -WithType } else { Say "Cursor: not found, skipped" } }
      "claude-desktop" { $d = Join-Path $env:APPDATA "Claude"; if (Test-Path $d) { Register-JsonMcp "claude-desktop" "Claude Desktop" (Join-Path $d "claude_desktop_config.json") $(if ($chat) { $chat } else { $model }) } else { Say "Claude Desktop: not found, skipped" } }
    }
  }
}

function Invoke-Uninstall {
  if (Test-Path $Manifest) {
    foreach ($line in @(Get-Content $Manifest)) {
      $p = $line -split "`t"; if ($p.Count -lt 4) { continue }
      $kind = $p[0]; $f = $p[1]; $backup = if ($p[2] -eq "-") { "" } else { $p[2] }; $sha = if ($p[3] -eq "-") { "" } else { $p[3] }
      if ($kind -eq "claude-mcp") { if (Get-Command claude -ErrorAction SilentlyContinue) { & claude mcp remove solomon --scope user | Out-Null; Say "Claude Code: MCP server removed" }; Remove-Entry $kind $f; continue }
      $restored = $false
      if ((Test-Path $f) -and (Get-Sha $f) -eq $sha) {
        if ($backup -and (Test-Path $backup)) { Copy-Item $backup $f -Force; Say "restored $f" } else { Remove-Item $f -Force; Say "removed $f" }
        $restored = $true
      }
      if ((Test-Path $f) -and -not $restored) {
        switch ($kind) {
          "codex" { $c = Remove-Block $f $MarkerBegin $MarkerEnd; [IO.File]::WriteAllText($f, ($c -join "`n") + "`n"); Say "removed the solomon block from $f" }
          "codex-agents" { $c = Remove-Block $f $MdBegin $MdEnd; [IO.File]::WriteAllText($f, ($c -join "`n") + "`n"); Say "removed the solomon block from $f" }
          { $_ -in @("cursor", "claude-desktop") } { $o = Read-Json $f; if ($o.PSObject.Properties["mcpServers"]) { $o.mcpServers.PSObject.Properties.Remove("solomon") }; Write-Json $f $o; Say "removed solomon from $f" }
          "opencode" { $o = Read-Json $f
                       if ($o.PSObject.Properties["providers"]) { $o.providers.PSObject.Properties.Remove("solomon"); $o.providers.PSObject.Properties.Remove("solomon-chat") }
                       if ($o.PSObject.Properties["mcp"] -and $o.mcp.PSObject.Properties["servers"]) { $o.mcp.servers.PSObject.Properties.Remove("solomon") }
                       Write-Json $f $o; Say "removed solomon from $f" }
          "file" { Say "kept $f (changed since install)" }
        }
      }
      Remove-Entry $kind $f
    }
  } else { Say "Nothing registered by this tool." }
  Disable-AutoUpdate
  if ($Purge) { Remove-Item -Force -ErrorAction SilentlyContinue $Exe, $ConfigFile, (Join-Path $SolomonHome "version"); Say "Removed solomon.exe and settings (backups kept)." }
  Say "Restart your AI tools to unload Solomon."
}

function Enable-AutoUpdate {
  $script = Join-Path $SolomonHome "install.ps1"
  New-Item -ItemType Directory -Force -Path $SolomonHome | Out-Null
  Copy-Item $PSCommandPath $script -Force
  $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$script`" -Update -Yes"
  $trigger = New-ScheduledTaskTrigger -Daily -At 11am
  Register-ScheduledTask -TaskName "SolomonUpdate" -Action $action -Trigger $trigger -Description "Daily checksum-verified Solomon CLI update" -Force | Out-Null
  Say "Daily update check enabled (Task Scheduler: SolomonUpdate)."
}
function Disable-AutoUpdate {
  if (Get-ScheduledTask -TaskName "SolomonUpdate" -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName "SolomonUpdate" -Confirm:$false; Say "Daily update check disabled."
  }
}

# ---- main ----
if ($Uninstall) { Invoke-Uninstall; return }
if ($EnableAutoUpdate) { Enable-AutoUpdate; return }
if ($DisableAutoUpdate) { Disable-AutoUpdate; return }
if ($ListModels) { Show-Models | Out-Null; return }
if ($Update) {
  if (Invoke-UpdateCheck) { if (Test-Path $Manifest) { $script:Yes = $true; $script:Replace = $true; Invoke-Register } }
  return
}

Invoke-UpdateCheck -InstallIfMissing | Out-Null
$list = @(Show-Models)
if (-not $Code -and -not $Chat -and -not $Yes -and $list.Count -gt 0) {
  $Code = Read-Host "Model for CODE (number or path, Enter = skip)"
  $Chat = Read-Host "Model for CHAT (number or path, same number is fine, Enter = skip)"
}
if ($Code) { Set-Cfg "code_model" (Resolve-Model $Code $list) }
if ($Chat) { Set-Cfg "chat_model" (Resolve-Model $Chat $list) }
Set-Cfg "code_port" $Port; Set-Cfg "chat_port" $ChatPort
Invoke-Register
Say ""
Say "Done. Restart Claude Code / Codex / Cursor / Claude Desktop to load Solomon."
Say "Start the OpenAI-compatible server for Codex/OpenCode/Continue/Cline with:"
Say "  solomon serve --file <code model> --port $Port"
