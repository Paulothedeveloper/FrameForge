# Diario de mudancas do FrameForge: cada alteracao e gravada (antes/depois) em
# JSON ANTES de ser aplicada, e pode ser desfeita item a item em ordem inversa.
# Sem #Requires e sem dependencia do optimizer.ps1: tests/journal.test.ps1
# carrega este arquivo sem admin e exercita so uma chave de teste em HKCU.
#
# Tipos de entrada com desfazer automatico (lista fechada): reg, service,
# power, powerscheme, hibernate, task. O tipo "manual" nunca e desfeito
# sozinho: guarda a instrucao para o usuario e e listado a parte.

$script:FFJournalPath = $null
$script:FFJournalEntries = New-Object System.Collections.ArrayList
$script:FFJournalModule = ''
$script:FFUtf8NoBom = New-Object System.Text.UTF8Encoding $false
$script:FFGuidPattern = '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'

function Get-JournalDir {
    return (Join-Path $env:LOCALAPPDATA 'FrameForge\journal')
}

function Get-LatestJournal {
    $dir = Get-JournalDir
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $f = Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Sort-Object Name | Select-Object -Last 1
    if ($f) { return $f.FullName }
    return $null
}

function Start-Journal {
    param([string]$Path)
    if (-not $Path) { $Path = Join-Path (Get-JournalDir) ((Get-Date -Format 'yyyyMMdd-HHmmss') + '.json') }
    $script:FFJournalPath = $Path
    $script:FFJournalEntries = New-Object System.Collections.ArrayList
}

function Set-JournalModule {
    param([string]$Name)
    $script:FFJournalModule = $Name
}

function Save-Journal {
    param([string]$Path = $script:FFJournalPath, $Entries = $script:FFJournalEntries)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $doc = [ordered]@{ version = 1; entries = @($Entries) }
    [System.IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $doc -Depth 6), $script:FFUtf8NoBom)
}

# O arquivo so nasce na primeira entrada: uma execucao que nao muda nada nao
# cria diario vazio (senao "desfazer a ultima" apontaria para um arquivo sem
# nada e esconderia o diario que realmente tem o estado original).
function Add-JournalEntry {
    param([string]$Type, [string]$Target, $Before, $After, [bool]$Reversible = $true, [string]$Manual = '', [hashtable]$Data = @{})
    if (-not $script:FFJournalPath) { Start-Journal }
    $e = [ordered]@{
        module     = $script:FFJournalModule
        type       = $Type
        target     = $Target
        before     = $Before
        after      = $After
        time       = (Get-Date).ToString('o')
        reversible = $Reversible
        manual     = $Manual
        failed     = $false
        undone     = $false
    }
    foreach ($k in $Data.Keys) { $e[$k] = $Data[$k] }
    [void]$script:FFJournalEntries.Add($e)
    Save-Journal
    return $e
}

function Set-JournalFailed {
    param($Entry, [string]$Message)
    $Entry.failed = $true
    $Entry['error'] = $Message
    Save-Journal
}

# Registrador generico para o que nao tem leitura facil do estado anterior
# (netsh, bcdedit, limpeza de arquivos): fica no diario como nao reversivel,
# com a instrucao manual.
function Add-JournalNote {
    param([string]$Target, [string]$Manual)
    [void](Add-JournalEntry -Type 'manual' -Target $Target -Before $null -After $null -Reversible $false -Manual $Manual)
}

function Test-SameValue {
    param($A, $B)
    return ((ConvertTo-Json -InputObject @($A) -Compress) -eq (ConvertTo-Json -InputObject @($B) -Compress))
}

# --- Registro ---

function Get-RegState {
    param([string]$Path, [string]$Name)
    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($key.GetValueNames() -notcontains $Name) { return @{ exists = $false } }
        return @{
            exists = $true
            kind   = $key.GetValueKind($Name).ToString()
            value  = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    } catch {
        return @{ exists = $false }
    }
}

function Set-RegState {
    param([string]$Path, [string]$Name, $State)
    if ($State.exists) {
        # New-Item -Force numa chave que ja existe APAGA os valores dela
        # (confirmado em teste): so cria quando realmente nao existe.
        if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        $v = $State.value
        if ($State.kind -eq 'Binary') { $v = [byte[]]@($v) }
        elseif ($State.kind -eq 'MultiString') { $v = [string[]]@($v) }
        Set-ItemProperty -LiteralPath $Path -Name $Name -Value $v -Type $State.kind -Force -ErrorAction Stop
    } elseif ((Get-RegState $Path $Name).exists) {
        Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop
    }
}

# Sem -Type: mantem o tipo do valor existente; se nao existe, inteiro vira
# DWord e texto vira String. Sem -CreateKey: chave ausente = nao faz nada
# (mesmo comportamento do Set-ItemProperty silencioso que havia antes).
function Set-RegTracked {
    param([string]$Path, [string]$Name, $Value, [string]$Type, [switch]$CreateKey)
    if (-not (Test-Path -LiteralPath $Path) -and -not $CreateKey) { return }
    $before = Get-RegState $Path $Name
    if (-not $Type) {
        if ($before.exists) { $Type = $before.kind }
        elseif ($Value -is [string]) { $Type = 'String' }
        else { $Type = 'DWord' }
    }
    if ($before.exists -and $before.kind -eq $Type -and (Test-SameValue $before.value $Value)) { return }
    $after = @{ exists = $true; kind = $Type; value = $Value }
    $e = Add-JournalEntry -Type 'reg' -Target "$Path\$Name" -Before $before -After $after -Data @{ path = $Path; name = $Name }
    try { Set-RegState $Path $Name $after } catch { Set-JournalFailed $e $_.Exception.Message }
}

function Remove-RegTracked {
    param([string]$Path, [string]$Name)
    $before = Get-RegState $Path $Name
    if (-not $before.exists) { return }
    $after = @{ exists = $false }
    $e = Add-JournalEntry -Type 'reg' -Target "$Path\$Name" -Before $before -After $after -Data @{ path = $Path; name = $Name }
    try { Set-RegState $Path $Name $after } catch { Set-JournalFailed $e $_.Exception.Message }
}

# --- Servicos ---

# ponytail: registra StartType (Automatic/Manual/Disabled) e Status. O flag
# "inicio atrasado" fica em outro valor do registro que o Set-Service nao
# toca, entao sobrevive ao vai-e-volta; se isso mudar, registrar tambem.
function Set-ServiceTracked {
    param([string]$Name, [string]$StartupType, [switch]$Stop)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) { return }
    $before = @{ startType = "$($svc.StartType)"; status = "$($svc.Status)" }
    $willStop = ($Stop -and $before.status -ne 'Stopped')
    if ($before.startType -eq $StartupType -and -not $willStop) { return }
    $afterStatus = $before.status
    if ($Stop) { $afterStatus = 'Stopped' }
    $e = Add-JournalEntry -Type 'service' -Target $Name -Before $before -After @{ startType = $StartupType; status = $afterStatus }
    try {
        if ($willStop) { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
        Set-Service -Name $Name -StartupType $StartupType -ErrorAction Stop
    } catch { Set-JournalFailed $e $_.Exception.Message }
}

# --- Energia ---

# A saida do "powercfg /qh" e traduzida conforme o idioma do Windows, entao
# nada aqui depende de rotulos: os tres primeiros GUIDs sao esquema, subgrupo
# e ajuste; os dois ultimos 0x........ sao os indices AC e DC atuais.
function ConvertFrom-PowerQuery {
    param([string]$Text)
    $guids = [regex]::Matches($Text, $script:FFGuidPattern)
    $idx = [regex]::Matches($Text, '0x[0-9a-fA-F]{8}')
    if ($guids.Count -lt 3 -or $idx.Count -lt 2) { return $null }
    return @{
        scheme   = $guids[0].Value
        subgroup = $guids[1].Value
        setting  = $guids[2].Value
        ac       = [Convert]::ToUInt32($idx[$idx.Count - 2].Value, 16)
        dc       = [Convert]::ToUInt32($idx[$idx.Count - 1].Value, 16)
    }
}

function Get-ActivePowerScheme {
    $m = [regex]::Match((powercfg /getactivescheme 2>$null | Out-String), $script:FFGuidPattern)
    if ($m.Success) { return $m.Value }
    return $null
}

# Devolve $false quando nao conseguiu ler o estado anterior ou aplicar: o que
# nao da para desfazer nao e alterado.
function Set-PowerSchemeTracked {
    param([string]$Scheme)
    $before = Get-ActivePowerScheme
    if (-not $before) { return $false }
    if ($before -eq $Scheme) { return $true }
    $e = Add-JournalEntry -Type 'powerscheme' -Target $Scheme -Before $before -After $Scheme
    powercfg /setactive $Scheme 2>&1 | Out-Null
    if ((Get-ActivePowerScheme) -ne $Scheme) {
        Set-JournalFailed $e 'powercfg /setactive nao ativou o plano'
        return $false
    }
    return $true
}

# So altera o indice AC (na tomada). O indice DC (bateria) e lido e gravado no
# diario como referencia, mas nunca alterado.
function Set-PowerTracked {
    param([string]$Scheme, [string]$SubGroup, [string]$Setting, [uint32]$Ac)
    if (-not $Scheme) { return $false }
    $q = ConvertFrom-PowerQuery (powercfg /qh $Scheme $SubGroup $Setting 2>$null | Out-String)
    if (-not $q) { return $false }
    if ($q.ac -eq $Ac) { return $true }
    $e = Add-JournalEntry -Type 'power' -Target "$SubGroup/$Setting" -Before @{ ac = $q.ac; dc = $q.dc } -After @{ ac = $Ac; dc = $q.dc } -Data @{ scheme = $q.scheme; subgroup = $q.subgroup; setting = $q.setting }
    powercfg /setacvalueindex $q.scheme $q.subgroup $q.setting $Ac 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Set-JournalFailed $e "powercfg /setacvalueindex saiu com codigo $LASTEXITCODE"
        return $false
    }
    return $true
}

function Set-HibernateTracked {
    param([bool]$Enabled)
    $cur = (Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled')
    if (-not $cur.exists) { return }
    $before = ($cur.value -eq 1)
    if ($before -eq $Enabled) { return }
    $e = Add-JournalEntry -Type 'hibernate' -Target 'hibernate' -Before $before -After $Enabled
    $arg = 'off'
    if ($Enabled) { $arg = 'on' }
    powercfg /hibernate $arg 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Set-JournalFailed $e "powercfg /hibernate saiu com codigo $LASTEXITCODE" }
}

# --- Tarefas agendadas ---

function Get-TaskState {
    param([string]$TaskPath, [string]$TaskName)
    $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) { return 'Absent' }
    return "$($t.State)"
}

function Disable-TaskTracked {
    param([string]$TaskPath, [string]$TaskName)
    $before = Get-TaskState $TaskPath $TaskName
    if ($before -eq 'Absent' -or $before -eq 'Disabled') { return }
    $e = Add-JournalEntry -Type 'task' -Target "$TaskPath$TaskName" -Before $before -After 'Disabled' -Data @{ taskPath = $TaskPath; taskName = $TaskName }
    try { Disable-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop | Out-Null } catch { Set-JournalFailed $e $_.Exception.Message }
}

# Tarefa criada pelo FrameForge: se nao existia antes, o desfazer a remove.
function Register-TaskTracked {
    param([string]$TaskName, $Action, $Trigger, $Principal)
    $before = Get-TaskState '\' $TaskName
    $e = $null
    if ($before -eq 'Absent') {
        $e = Add-JournalEntry -Type 'task' -Target "\$TaskName" -Before 'Absent' -After 'Ready' -Data @{ taskPath = '\'; taskName = $TaskName }
    }
    try {
        Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Force -ErrorAction Stop | Out-Null
    } catch {
        if ($e) { Set-JournalFailed $e $_.Exception.Message }
    }
}

# --- Desfazer ---

# Restaura em ordem inversa. Entradas ja desfeitas, que falharam ao aplicar ou
# de outro modulo (quando -Module e informado) sao ignoradas, entao rodar duas
# vezes da o mesmo resultado.
function Undo-Journal {
    param([string]$Path, [string]$Module)
    $doc = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $entries = @($doc.entries)
    $messages = New-Object System.Collections.ArrayList
    $restored = 0; $failed = 0; $manual = 0

    for ($i = $entries.Count - 1; $i -ge 0; $i--) {
        $e = $entries[$i]
        if ($Module -and $e.module -ne $Module) { continue }
        if ($e.failed -or $e.undone) { continue }
        if (-not $e.reversible) {
            $manual++
            [void]$messages.Add("Sem desfazer automatico: $($e.target) - $($e.manual)")
            continue
        }
        try {
            switch ($e.type) {
                'reg' { Set-RegState $e.path $e.name $e.before }
                'service' {
                    Set-Service -Name $e.target -StartupType $e.before.startType -ErrorAction Stop
                    if ($e.before.status -eq 'Running') { Start-Service -Name $e.target -ErrorAction SilentlyContinue }
                }
                'power' {
                    powercfg /setacvalueindex $e.scheme $e.subgroup $e.setting $e.before.ac 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "powercfg saiu com codigo $LASTEXITCODE" }
                    if ((Get-ActivePowerScheme) -eq $e.scheme) { powercfg /setactive $e.scheme 2>&1 | Out-Null }
                }
                'powerscheme' {
                    powercfg /setactive $e.before 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "powercfg saiu com codigo $LASTEXITCODE" }
                }
                'hibernate' {
                    $arg = 'off'
                    if ($e.before) { $arg = 'on' }
                    powercfg /hibernate $arg 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "powercfg saiu com codigo $LASTEXITCODE" }
                }
                'task' {
                    if ($e.before -eq 'Absent') {
                        Unregister-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -Confirm:$false -ErrorAction Stop
                    } else {
                        Enable-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -ErrorAction Stop | Out-Null
                    }
                }
                default { throw "tipo de entrada desconhecido: $($e.type)" }
            }
            $e.undone = $true
            $restored++
            # Grava a cada item: se o processo for morto no meio, o que ja
            # voltou continua marcado como desfeito.
            Save-Journal -Path $Path -Entries $entries
        } catch {
            $failed++
            [void]$messages.Add("Falha ao desfazer $($e.target): $($_.Exception.Message)")
        }
    }

    Save-Journal -Path $Path -Entries $entries
    return @{ restored = $restored; failed = $failed; manual = $manual; messages = $messages }
}
