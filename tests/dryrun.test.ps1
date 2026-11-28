# Teste da simulacao (optimizer.ps1 -DryRun). Tres partes:
#   1. estatica: todo comando do optimizer.ps1 fora da trava "if (-not $DryRun)"
#      precisa estar numa lista de comandos que so leem ou que passam pelo diario;
#   2. estatica: toda funcao *Tracked do lib\journal.ps1 sai antes do primeiro
#      comando que altera a maquina quando a simulacao esta ligada;
#   3. ao vivo: roda a simulacao com TODOS os modulos sobre um perfil de arquivo
#      e confere que nada mudou (sentinelas) e que nenhum diario foi criado.
# Roda sem admin. Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1

param([switch]$StaticOnly)
$root = Split-Path -Parent $PSScriptRoot
$script:fails = 0
function Assert {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { Write-Output "PASS  $Message" }
    else { Write-Output "FAIL  $Message"; $script:fails++ }
}

function Get-Ast {
    param([string]$File)
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw "erro de sintaxe em ${File}: $($errors[0].Message)" }
    return $ast
}

# Sobe pelos pais: $true se o no esta dentro do corpo de um "if" cuja condicao
# e exatamente a pedida (o "else" nao conta).
function Test-InsideIf {
    param($Node, [string]$Condition)
    $child = $Node
    $p = $Node.Parent
    while ($p) {
        if ($p -is [System.Management.Automation.Language.IfStatementAst]) {
            foreach ($clause in $p.Clauses) {
                $cond = ($clause.Item1.Extent.Text -replace '\s+', ' ').Trim()
                $body = $clause.Item2
                if ($cond -eq $Condition -and $child.Extent.StartOffset -ge $body.Extent.StartOffset -and $child.Extent.EndOffset -le $body.Extent.EndOffset) { return $true }
            }
        }
        $child = $p
        $p = $p.Parent
    }
    return $false
}

# ---------- 1. optimizer.ps1: lista fechada do que roda fora da trava ----------
$optFile = Join-Path $root 'optimizer.ps1'
$opt = Get-Ast $optFile
$optText = [System.IO.File]::ReadAllText($optFile)

$safeExact = @(
    'Send-Status', 'Send-Progress', 'Send-Module', 'Send-Item', 'Test-Skip', 'Set-JournalModule', 'Enable-JournalDryRun',
    'Set-RegTracked', 'Remove-RegTracked', 'Set-ServiceTracked', 'Stop-ServiceTracked', 'Set-PowerSchemeTracked',
    'Set-PowerTracked', 'Set-HibernateTracked', 'Disable-TaskTracked', 'Register-TaskTracked', 'Add-JournalNote',
    'Where-Object', 'Select-Object', 'ForEach-Object', 'Sort-Object', 'Measure-Object', 'Split-Path', 'Join-Path',
    'New-Object', 'Start-Sleep', 'ConvertFrom-Json', 'ConvertTo-Json', 'Out-Null', 'New-TimeSpan',
    'New-ScheduledTaskAction', 'New-ScheduledTaskTrigger', 'New-ScheduledTaskPrincipal'
)
$commands = $opt.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
$outside = @()
foreach ($c in $commands) {
    if (Test-InsideIf $c '-not $DryRun') { continue }
    if (Test-InsideIf $c '$Undo') { continue }
    $name = $c.GetCommandName()
    $text = $c.Extent.Text
    if ($name -and ($safeExact -contains $name -or $name -match '^(Get|Test)-')) { continue }
    # . (Join-Path $PSScriptRoot 'lib\x.ps1') e & (... 'hardware-detect.ps1')
    if (-not $name -and $text -match "^(\.|&) \(Join-Path \`$PSScriptRoot '(lib\\journal\.ps1|lib\\rules\.ps1|hardware-detect\.ps1)'\)") { continue }
    $outside += "linha $($c.Extent.StartLineNumber): $text"
}
Assert ($outside.Count -eq 0) "optimizer.ps1: nenhum comando que altera a maquina fora de 'if (-not `$DryRun)' ($($outside.Count) fora: $(($outside | Select-Object -First 3) -join ' | '))"
Assert (@($commands | Where-Object { Test-InsideIf $_ '-not $DryRun' }).Count -ge 15) 'optimizer.ps1: a trava existe e cobre os comandos diretos (netsh, bcdedit, limpeza, DISM...)'

# Escrita direta em arquivo so no log de progresso.
$fileWrites = [regex]::Matches($optText, '\[System\.IO\.File\]::(Write|Append)\w+\(([^,]+),')
Assert (@($fileWrites | Where-Object { $_.Groups[2].Value.Trim() -ne '$LogFile' }).Count -eq 0 -and $fileWrites.Count -gt 0) 'optimizer.ps1: escrita direta em arquivo so no log de progresso'

# Sem admin so a simulacao passa: a recusa vem antes de carregar qualquer coisa.
$beforeLibs = $optText.Substring(0, $optText.IndexOf(". (Join-Path"))
Assert ($optText -notmatch '(?m)^#Requires -RunAsAdministrator' -and $beforeLibs -match 'if \(-not \$DryRun -and -not \$isElevated\) \{[^}]*exit 1') 'optimizer.ps1: sem admin e sem -DryRun sai com erro antes de qualquer acao'
Assert ($beforeLibs -match 'if \(\$DryRun -and \$Undo\)[^}]*exit 1' -and $beforeLibs -match 'if \(\$MachineFile -and -not \$DryRun\)[^}]*exit 1') 'optimizer.ps1: -DryRun nao combina com -Undo, e -MachineFile so vale na simulacao'

# ---------- 2. lib\journal.ps1: funcoes *Tracked saem antes de alterar ----------
$jr = Get-Ast (Join-Path $root 'lib\journal.ps1')
$mutating = '^(Set-RegState|Set-ItemProperty|Remove-ItemProperty|New-Item|Remove-Item|Stop-Service|Start-Service|Set-Service|Disable-ScheduledTask|Enable-ScheduledTask|Register-ScheduledTask|Unregister-ScheduledTask|sc\.exe)$'
$tracked = $jr.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -match 'Tracked$' }, $true)
Assert ($tracked.Count -eq 9) "lib\journal.ps1: 9 funcoes *Tracked conferidas (achei $($tracked.Count))"
foreach ($f in $tracked) {
    $cmds = $f.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    $changes = @($cmds | Where-Object {
        $n = $_.GetCommandName()
        ($n -match $mutating) -or ($n -eq 'powercfg' -and $_.Extent.Text -match '/(setactive|setacvalueindex|hibernate)')
    })
    # Funcao que so delega (Set-ServiceTracked chama Stop-ServiceTracked) tambem precisa da saida.
    $guards = @($f.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -eq '$script:FFDryRun' -and $n.Clauses[0].Item2.Extent.Text -match 'return' }, $true))
    $first = ($changes | Sort-Object { $_.Extent.StartOffset } | Select-Object -First 1)
    $ok = $changes.Count -gt 0 -and $guards.Count -gt 0 -and ($guards[0].Extent.StartOffset -lt $first.Extent.StartOffset)
    Assert $ok "lib\journal.ps1: $($f.Name) sai na simulacao antes do primeiro comando que altera"
}

if ($StaticOnly) {
    if ($script:fails -gt 0) { Write-Output "$($script:fails) FALHA(S)"; exit 1 }
    Write-Output 'PARTE ESTATICA PASSOU'
    exit 0
}

# ---------- 3. ao vivo: todos os modulos, perfil de arquivo, nada muda ----------
function Get-Sentinels {
    $s = [ordered]@{}
    $s.programData = Test-Path -LiteralPath (Join-Path $env:ProgramData 'FrameForge')
    $s.scheme = [regex]::Match((powercfg /getactivescheme 2>$null | Out-String), '[0-9a-fA-F-]{36}').Value
    foreach ($pair in @(
        @('HKCU:\Control Panel\Desktop', 'MenuShowDelay'),
        @('HKCU:\Control Panel\Desktop', 'AutoEndTasks'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects', 'VisualFXSetting'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Search', 'BingSearchEnabled'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications', 'GlobalUserDisabled')
    )) {
        $v = $null
        try { $v = (Get-ItemProperty -LiteralPath $pair[0] -Name $pair[1] -ErrorAction Stop).($pair[1]) } catch { $v = '<ausente>' }
        $s["$($pair[0])\$($pair[1])"] = "$v"
    }
    $run = Get-Item -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue
    $s.runValues = if ($run) { ($run.GetValueNames() | Sort-Object) -join ',' } else { '' }
    $s.task = [bool](Get-ScheduledTask -TaskName 'VideoAppsOptimizer' -ErrorAction SilentlyContinue)
    $s.priorityScript = Test-Path -LiteralPath (Join-Path $env:APPDATA 'VideoAppsPriority.ps1')
    return ($s | ConvertTo-Json -Compress)
}

$all = 'power,hibernation,registry,services,network,networkpro,temp,diskcleanup,ssdopt,telemetry,win11bloat,win11ai,privacydeep,explorer,inputlag,gaming,dev,startup,pagefile,defender,updates,video,background,boot,priority,gpu,hags'
$tmpFile = Join-Path $env:TEMP ("frameforge-dryrun-sentinela-" + [guid]::NewGuid().ToString('N') + '.txt')
$log = Join-Path $root ('.logs\dryrun-test-' + [guid]::NewGuid().ToString('N') + '.log')
New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
'sentinela' | Out-File -LiteralPath $tmpFile
try {
    foreach ($fixture in @('notebook-instavel', 'desktop-estavel')) {
        $before = Get-Sentinels
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $optFile -DryRun -Options $all -LogFile $log -MachineFile (Join-Path $PSScriptRoot "fixtures\$fixture.json") | Out-Null
        $code = $LASTEXITCODE
        $text = [System.IO.File]::ReadAllText($log, [System.Text.Encoding]::UTF8)
        Assert ($code -eq 0 -and $text -notmatch '\[ERROR:') "simulacao ($fixture): terminou sem erro (codigo $code)"
        Assert ((Get-Sentinels) -eq $before) "simulacao ($fixture): registro, plano de energia, tarefa e pasta do diario iguais antes e depois"
        Assert (Test-Path -LiteralPath $tmpFile) "simulacao ($fixture): arquivo em %TEMP% continua la (limpeza nao rodou)"
        Assert ($text -match '\[STATUS:Simulacao concluida' -and $text -notmatch 'Otimiza..o completa') "simulacao ($fixture): termina dizendo que foi simulacao, nunca 'otimizacao completa'"
        Assert (([regex]::Matches($text, '\[MODULE:\w+:start\]')).Count -eq 27 -and $text -match '\[PROGRESS:100\]') "simulacao ($fixture): percorre os 27 modulos e chega a 100%"
        if ($fixture -eq 'notebook-instavel') {
            Assert ($text -match '\[MODULE:power:skipped\]' -and $text -match '\[MODULE:hibernation:skipped\]' -and $text -match '\[MODULE:priority:skipped\]' -and $text -match '\[MODULE:pagefile:skipped\]') 'simulacao (notebook instavel): energia, hibernacao, prioridade e pagefile pulados pelo perfil'
            Assert ($text -match 'Pulado: Servico de busca \(WSearch\)' -and $text -notmatch '"target":"WSearch"') 'simulacao (notebook instavel): WSearch fica de fora e nao aparece entre as mudancas'
        } else {
            Assert ($text -notmatch '\[MODULE:power:skipped\]' -and $text -notmatch '\[MODULE:hibernation:skipped\]') 'simulacao (desktop estavel): energia e hibernacao nao sao pulados'
            Assert ($text -match '\[ITEM:\{[^\n]*"type":"manual"') 'simulacao (desktop estavel): itens sem volta aparecem marcados (manual)'
        }
    }
    # -MachineFile fora da simulacao e -DryRun junto com -Undo: recusados sem agir.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $optFile -DryRun -Undo -LogFile $log | Out-Null
    Assert ($LASTEXITCODE -eq 1 -and ([System.IO.File]::ReadAllText($log) -match '\[ERROR:')) '-DryRun com -Undo e recusado'
}
finally {
    Remove-Item -LiteralPath $tmpFile, $log -Force -ErrorAction SilentlyContinue
}

if ($script:fails -gt 0) { Write-Output "$($script:fails) FALHA(S)"; exit 1 }
Write-Output 'TODOS OS TESTES PASSARAM'
exit 0
