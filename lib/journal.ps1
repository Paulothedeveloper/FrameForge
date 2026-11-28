# Diario de mudancas do FrameForge: cada alteracao e gravada (antes/depois) em
# JSON ANTES de ser aplicada, e pode ser desfeita item a item em ordem inversa.
# Sem #Requires e sem dependencia do optimizer.ps1: os testes em tests\
# carregam este arquivo sem admin e exercitam so uma chave de teste em HKCU.
#
# Tipos de entrada com desfazer automatico (lista fechada): reg, service,
# servicestop, power, powerscheme, hibernate, task. O tipo "manual" nunca e
# desfeito sozinho: guarda a instrucao para o usuario e e listado a parte.
#
# SEGURANCA. O desfazer roda elevado e aplica o que esta escrito no diario,
# entao o diario e tratado como entrada nao confiavel:
#   1. ele fica em %ProgramData%\FrameForge\journal, pasta em que so
#      Administradores e SYSTEM escrevem, e um arquivo fora dela (ou cujo dono
#      nao e Administradores/SYSTEM) e recusado quando o processo esta elevado;
#   2. cada entrada e conferida contra a LISTA FECHADA abaixo antes de agir.
#      Aplicar e desfazer passam pela mesma lista: o optimizer.ps1 nao consegue
#      alterar um alvo que nao esteja nela.

$script:FFJournalPath = $null
$script:FFJournalEntries = New-Object System.Collections.ArrayList
$script:FFJournalModule = ''
$script:FFUtf8NoBom = New-Object System.Text.UTF8Encoding $false
$script:FFGuidPattern = '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
$script:FFTestJournalDir = $null
$script:FFTestRegRoot = 'HKCU:\Software\FrameForgeTest'
# Simulacao (optimizer.ps1 -DryRun): as funcoes *Tracked leem e decidem como
# sempre, guardam na memoria o que mudariam e saem antes de alterar a maquina.
# Nenhum diario e gravado. tests\dryrun.test.ps1 confere a saida de cada uma.
$script:FFDryRun = $false
# Administradores e SYSTEM
$script:FFTrustedOwners = @('S-1-5-32-544', 'S-1-5-18')

# ======================= LISTA FECHADA =======================
# Tudo o que o otimizador altera e o desfazer pode restaurar. Alvo novo no
# optimizer.ps1 = linha nova aqui, senao o Set-*Tracked lanca erro.

$script:FFAllowedReg = @{
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'                      = @('VisualFXSetting')
    'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'                                      = @('Win32PrioritySeparation')
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'                 = @('SystemResponsiveness', 'NetworkThrottlingIndex')
    'HKCU:\Control Panel\Desktop'                                                                 = @('MenuShowDelay', 'AutoEndTasks')
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Serialize'                                   = @('StartupDelayInMSec')
    'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'                                      = @('HwSchMode')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'                                    = @('AllowTelemetry')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'                             = @('Enabled')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'                                     = @('TailoredExperiencesWithDiagnosticDataEnabled')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'                                      = @('BingSearchEnabled', 'CortanaConsent')
    'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'                                    = @('TcpAckFrequency')
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Pro Audio' = @('GPU Priority', 'Priority')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'                = @('GlobalUserDisabled')
    'HKCU:\Software\NVIDIA Corporation\Global\NVTweak\Devices\D3D'                                = @('PerfLevelSrc')
    'HKLM:\SOFTWARE\AMD\CN'                                                                       = @('PP_GPUPowerPlay')
    'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'                                                       = @('AllowNewsAndInterests')
    'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'                                    = @('TurnOffWindowsCopilot')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'                      = @('SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled', 'SystemPaneSuggestionsEnabled', 'SilentInstalledAppsEnabled', 'SoftLandingEnabled')
    'HKCU:\System\GameConfigStore'                                                                = @('GameDVR_Enabled')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'                                     = @('AppCaptureEnabled')
    'HKCU:\Software\Microsoft\GameBar'                                                            = @('AutoGameModeEnabled')
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'     = @('GPU Priority', 'Priority', 'Scheduling Category', 'SFIO Priority')
    'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'                                           = @('LongPathsEnabled')
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'                              = @('AllowDevelopmentWithoutDevLicense')
    'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'                                         = @('DisableAIDataAnalysis')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'                                         = @('DisableAIDataAnalysis')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'                                     = @('ExcludeWUDriversInQualityUpdate')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'                                            = @('EnableActivityFeed', 'PublishUserActivities', 'UploadUserActivities')
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'                           = @('Start_TrackProgs', 'HideFileExt', 'Hidden', 'LaunchTo', 'TaskbarDa', 'ShowTaskViewButton')
    'HKCU:\Software\Microsoft\InputPersonalization'                                               = @('RestrictImplicitInkCollection', 'RestrictImplicitTextCollection')
    'HKCU:\Software\Microsoft\Siuf\Rules'                                                         = @('NumberOfSIUFInPeriod')
    'HKCU:\Software\Policies\Microsoft\Windows\Explorer'                                          = @('DisableSearchBoxSuggestions')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched'                                            = @('NonBestEffortLimit')
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'                              = @('DODownloadMode')
    'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'                                 = @('MaxCacheTtl')
    'HKCU:\Control Panel\Mouse'                                                                   = @('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2')
    'HKCU:\Control Panel\Accessibility\StickyKeys'                                                = @('Flags')
    'HKCU:\Control Panel\Accessibility\ToggleKeys'                                                = @('Flags')
    'HKCU:\Control Panel\Accessibility\Keyboard Response'                                         = @('Flags')
}
$script:FFRegKinds = @('String', 'ExpandString', 'DWord', 'QWord', 'Binary', 'MultiString')

# Itens de inicializacao: so em chaves Run (da maquina ou de um usuario) e so
# com nome que contenha um destes. O VALOR restaurado (a linha de comando) vem
# do diario; por isso o diario precisa ser confiavel (item 1 do cabecalho).
$script:FFStartupNames = @('Teams', 'Spotify', 'Discord', 'Skype', 'OneDrive', 'CCleaner Updater', 'Adobe Updater Startup Utility', 'Steam Client Bootstrapper')
$script:FFStartupRunKey = '^Registry::(HKU\\S-1-5-21-[0-9-]+|HKEY_USERS\\S-1-5-21-[0-9-]+|HKLM|HKEY_LOCAL_MACHINE)\\SOFTWARE\\(WOW6432Node\\)?Microsoft\\Windows\\CurrentVersion\\Run$'

$script:FFAllowedServices = @('DiagTrack', 'dmwappushservice', 'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'MapsBroker', 'Fax', 'RetailDemo', 'RemoteRegistry', 'WalletService', 'WSearch', 'SysMain', 'wuauserv')
$script:FFServiceStartTypes = @('Automatic', 'Manual', 'Disabled')

# Plano Alto desempenho do Windows: o unico plano que o otimizador ativa e o
# unico em que ele altera ajustes.
$script:FFHighPerfScheme = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
# GUIDs fixos do Windows (powercfg /aliases), independentes de idioma.
$script:FFPowerTargets = [ordered]@{
    VIDEOIDLE       = @{ subgroup = '7516b95f-f776-4464-8c53-06167f40cc99'; setting = '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e' }
    DISKIDLE        = @{ subgroup = '0012ee47-9041-4b5d-9b77-535fba8b1442'; setting = '6738e2c4-e8a5-4a42-b16a-e040e769756e' }
    STANDBYIDLE     = @{ subgroup = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; setting = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' }
    PROCTHROTTLEMAX = @{ subgroup = '54533251-82be-4824-96c1-47b60b740d00'; setting = 'bc5038f7-23e0-4960-96da-33abaf5935ec' }
}

# Tarefas do Windows que o otimizador so desativa/reativa (nunca remove).
$script:FFTelemetryTasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
    '\Microsoft\Windows\Feedback\Siuf\DmClient',
    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload'
)
# A unica tarefa que o otimizador cria (e que o desfazer pode remover).
$script:FFOwnTask = 'VideoAppsOptimizer'
$script:FFTaskStates = @('Ready', 'Running', 'Queued', 'Disabled')

$script:FFHiberbootPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$script:FFHiberbootName = 'HiberbootEnabled'

# ======================= MODO DE TESTE =======================
# Liga duas coisas, e so elas: o diario vai para uma pasta indicada e a chave
# HKCU:\Software\FrameForgeTest entra na lista fechada. Nao existe em producao:
# o optimizer.ps1 nunca chama isto, e a funcao se recusa a ligar num processo
# elevado (que e o unico em que a lista fechada protege alguma coisa).

function Test-IsElevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $true }
}

function Enable-JournalTestMode {
    param([Parameter(Mandatory = $true)][string]$JournalDir)
    if (Test-IsElevated) { throw 'Modo de teste do diario recusado: processo elevado.' }
    $script:FFTestJournalDir = $JournalDir
}

function Disable-JournalTestMode {
    $script:FFTestJournalDir = $null
}

function Enable-JournalDryRun {
    $script:FFDryRun = $true
    $script:FFJournalPath = $null
    $script:FFJournalEntries = New-Object System.Collections.ArrayList
}

function Disable-JournalDryRun {
    $script:FFDryRun = $false
}

# ======================= ONDE O DIARIO FICA =======================

function Get-ProductionJournalDir {
    return (Join-Path $env:ProgramData 'FrameForge\journal')
}

function Get-JournalDir {
    if ($script:FFTestJournalDir) { return $script:FFTestJournalDir }
    return (Get-ProductionJournalDir)
}

function Get-PathOwner {
    param([string]$Path, [switch]$File)
    if ($File) { $acl = [System.IO.File]::GetAccessControl($Path) } else { $acl = [System.IO.Directory]::GetAccessControl($Path) }
    return $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
}

# Num processo elevado o Windows poe o USUARIO (nao o grupo Administradores)
# como dono do que e criado (visto nesta maquina: pasta e arquivo nasceram com
# o SID do usuario). O dono sempre pode reescrever a ACL do proprio objeto,
# entao sem isto a protecao seria so aparente, e a conferencia de dono
# recusaria o diario do proprio otimizador. Fora de um processo elevado nao
# faz nada (os testes rodam sem admin).
function Set-AdminOwner {
    param([string]$Path, [switch]$File)
    if (-not (Test-IsElevated)) { return }
    $adm = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    if ($File) {
        # Tambem zera as regras proprias do arquivo: ficam so as herdadas da pasta.
        $sec = New-Object System.Security.AccessControl.FileSecurity
        $sec.SetOwner($adm)
        $sec.SetAccessRuleProtection($false, $false)
        [System.IO.File]::SetAccessControl($Path, $sec)
    } else {
        $sec = New-Object System.Security.AccessControl.DirectorySecurity
        $sec.SetOwner($adm)
        [System.IO.Directory]::SetAccessControl($Path, $sec)
    }
}

function Test-ReparsePoint {
    param([string]$Path)
    return [bool]([System.IO.File]::GetAttributes($Path) -band [System.IO.FileAttributes]::ReparsePoint)
}

# Cria (ou confere) a pasta do diario e a pasta-mae: dono confiavel, heranca
# desligada, escrita so para SYSTEM e Administradores, leitura para Usuarios.
# Uma pasta que ja exista com outro dono foi criada por alguem sem privilegio
# (em %ProgramData% qualquer usuario cria subpasta) e e recusada: lanca erro,
# e sem diario nada e alterado.
function Initialize-ProtectedJournalDir {
    param([string]$Dir = (Get-ProductionJournalDir), [string[]]$TrustedOwner = $script:FFTrustedOwners)
    $inherit = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $none = [System.Security.AccessControl.PropagationFlags]::None
    $allow = [System.Security.AccessControl.AccessControlType]::Allow
    $grants = @(
        @('S-1-5-18', 'FullControl'),
        @('S-1-5-32-544', 'FullControl'),
        @('S-1-5-32-545', 'ReadAndExecute')
    )
    $dirs = @((Split-Path -Parent $Dir), $Dir)
    foreach ($d in $dirs) {
        # So a pasta que ESTA execucao criou ganha dono Administradores; uma que
        # ja existia com outro dono continua recusada logo abaixo.
        if (-not (Test-Path -LiteralPath $d)) {
            New-Item -ItemType Directory -Path $d -ErrorAction Stop | Out-Null
            Set-AdminOwner $d
        }
        # Uma juncao aqui faria a conferencia de dono (e a troca de ACL) cair
        # em outra pasta.
        if (Test-ReparsePoint $d) { throw "Pasta do diario e um link/juncao: $d. Apague-a como Administrador e rode de novo." }
        $owner = Get-PathOwner $d
        if ($TrustedOwner -notcontains $owner) {
            throw "Pasta do diario com dono nao confiavel ($owner): $d. Apague-a como Administrador e rode de novo."
        }
    }
    foreach ($d in $dirs) {
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($g in $grants) {
            $sid = New-Object Security.Principal.SecurityIdentifier $g[0]
            $rights = [System.Security.AccessControl.FileSystemRights]$g[1]
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sid, $rights, $inherit, $none, $allow)))
        }
        [System.IO.Directory]::SetAccessControl($d, $acl)
    }
}

# Um diario so e confiavel para um desfazer elevado se esta na pasta protegida
# de producao e ele, a pasta e a pasta-mae pertencem a Administradores/SYSTEM.
function Test-JournalFileTrusted {
    param([string]$Path)
    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        $dir = Split-Path -Parent $full
        if ($dir -ne (Get-ProductionJournalDir)) { return $false }
        foreach ($d in @((Split-Path -Parent $dir), $dir)) {
            if (Test-ReparsePoint $d) { return $false }
            if ($script:FFTrustedOwners -notcontains (Get-PathOwner $d)) { return $false }
        }
        if (Test-ReparsePoint $full) { return $false }
        return ($script:FFTrustedOwners -contains (Get-PathOwner $full -File))
    } catch { return $false }
}

# ======================= CONFERENCIA DA LISTA FECHADA =======================
# Devolvem $null quando esta tudo certo, ou o motivo da recusa. Funcoes puras:
# nao leem nem alteram nada da maquina.

function Test-FFInteger {
    param($Value)
    return ($Value -is [int] -or $Value -is [long] -or $Value -is [uint32])
}

function Test-FFGuid {
    param($Value)
    return (($Value -is [string]) -and ($Value -match "^$($script:FFGuidPattern)`$"))
}

function Test-RegTargetAllowed {
    param($Path, $Name)
    if (-not ($Path -is [string]) -or -not ($Name -is [string]) -or -not $Path -or -not $Name) { return $false }
    # Set-ItemProperty/Remove-ItemProperty tratam -Name como padrao: um nome com
    # curinga atingiria varios valores de uma vez.
    if ($Name.IndexOfAny([char[]]'*?[]') -ge 0) { return $false }
    if ($script:FFAllowedReg.ContainsKey($Path) -and ($script:FFAllowedReg[$Path] -contains $Name)) { return $true }
    if ($Path -match $script:FFStartupRunKey) {
        foreach ($n in $script:FFStartupNames) { if ($Name -like "*$n*") { return $true } }
    }
    if ($script:FFTestJournalDir -and ($Path -eq $script:FFTestRegRoot -or $Path.StartsWith($script:FFTestRegRoot + '\', [StringComparison]::OrdinalIgnoreCase))) { return $true }
    return $false
}

function Get-RegStateRefusal {
    param($State)
    if ($null -eq $State -or -not ($State.exists -is [bool])) { return 'estado anterior do registro ilegivel' }
    if ($State.exists -and ($script:FFRegKinds -notcontains $State.kind)) { return "tipo de valor desconhecido: $($State.kind)" }
    return $null
}

# So o alvo (usado ao aplicar, antes de gravar a entrada).
function Get-JournalTargetRefusal {
    param($Entry)
    $e = $Entry
    switch ("$($e.type)") {
        'reg' {
            if (-not (Test-RegTargetAllowed $e.path $e.name)) { return "valor de registro fora da lista: $($e.path)\$($e.name)" }
        }
        'service' {
            if ($script:FFAllowedServices -notcontains $e.target) { return "servico fora da lista: $($e.target)" }
        }
        'servicestop' {
            if ($script:FFAllowedServices -notcontains $e.target) { return "servico fora da lista: $($e.target)" }
        }
        'power' {
            if ($e.scheme -ne $script:FFHighPerfScheme) { return "plano de energia fora da lista: $($e.scheme)" }
            $known = $false
            foreach ($t in $script:FFPowerTargets.Values) {
                if ($t.subgroup -eq $e.subgroup -and $t.setting -eq $e.setting) { $known = $true }
            }
            if (-not $known) { return "ajuste de energia fora da lista: $($e.subgroup)/$($e.setting)" }
        }
        'powerscheme' {
            if ($e.target -ne $script:FFHighPerfScheme) { return "plano de energia fora da lista: $($e.target)" }
        }
        'hibernate' {
            if ($e.target -ne 'hibernate') { return 'alvo de hibernacao invalido' }
        }
        'task' {
            $full = "$($e.taskPath)$($e.taskName)"
            $own = ($e.taskPath -eq '\' -and $e.taskName -eq $script:FFOwnTask)
            if (-not $own -and ($script:FFTelemetryTasks -notcontains $full)) { return "tarefa fora da lista: $full" }
        }
        default { return "tipo de entrada desconhecido: $($e.type)" }
    }
    return $null
}

# Alvo + estado anterior (usado ao desfazer, sobre o que veio do arquivo).
function Get-JournalEntryRefusal {
    param($Entry)
    $e = $Entry
    $why = Get-JournalTargetRefusal $e
    if ($why) { return $why }
    switch ("$($e.type)") {
        'reg' {
            $why = Get-RegStateRefusal $e.before
            if ($why) { return $why }
            foreach ($k in @($e.createdKeys)) {
                if ($null -eq $k) { continue }
                if (-not ($k -is [string]) -or -not ($e.path -eq $k -or $e.path.StartsWith($k + '\', [StringComparison]::OrdinalIgnoreCase))) {
                    return "chave criada que nao e ancestral do alvo: $k"
                }
                # Nunca a raiz nem o primeiro nivel (HKLM:\SOFTWARE, HKCU:\Software...).
                if (@($k.TrimEnd('\') -split '\\').Count -lt 3) { return "chave criada rasa demais para ser removida: $k" }
            }
        }
        'service' {
            if ($script:FFServiceStartTypes -notcontains $e.before.startType) { return "tipo de inicio invalido: $($e.before.startType)" }
        }
        'power' {
            if (-not (Test-FFInteger $e.before.ac)) { return 'indice de energia anterior nao numerico' }
        }
        'powerscheme' {
            if (-not (Test-FFGuid $e.before)) { return 'plano anterior nao e um GUID' }
        }
        'hibernate' {
            if (-not ($e.before -is [bool])) { return 'estado anterior da hibernacao invalido' }
            if ($null -ne $e.hiberboot) {
                $why = Get-RegStateRefusal $e.hiberboot
                if ($why) { return $why }
                if ($e.hiberboot.exists -and ($e.hiberboot.kind -ne 'DWord' -or @(0, 1) -notcontains $e.hiberboot.value)) { return 'HiberbootEnabled anterior invalido (so DWord 0 ou 1)' }
            }
        }
        'task' {
            $own = ($e.taskPath -eq '\' -and $e.taskName -eq $script:FFOwnTask)
            if ($e.before -eq 'Absent') {
                if (-not $own) { return 'remover tarefa do Windows nao e permitido' }
            } elseif ($script:FFTaskStates -notcontains $e.before) {
                return "estado anterior de tarefa invalido: $($e.before)"
            }
            # Tarefa do Windows: a unica mudanca que existe e desativar, e o
            # unico desfazer e reativar. Nunca registrar XML por cima dela.
            if (-not $own -and ($e.after -ne 'Disabled' -or $null -ne $e.xml)) { return 'tarefa do Windows so pode ser reativada' }
            if ($own -and $e.after -ne 'Ready') { return 'estado posterior invalido para a tarefa propria' }
        }
    }
    return $null
}

# XML de uma tarefa propria que existia antes de o otimizador sobrescreve-la.
# So e restaurado sozinho se for a tarefa que este otimizador cria: roda como
# o usuario atual, sem elevacao, e a unica acao e o powershell.exe com o
# script VideoAppsPriority.ps1. Qualquer outra coisa (SYSTEM, administrador,
# outro usuario, outro comando) seria executar codigo a mando do arquivo: a
# tarefa nova e removida e a anterior NAO volta sozinha.
$script:FFOwnTaskArgs = '^-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "[^"]+\\VideoAppsPriority\.ps1"$'

function Get-TaskXmlRefusal {
    param($Xml)
    if (-not ($Xml -is [string]) -or -not $Xml) { return 'XML da tarefa ausente' }
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    try { $doc.LoadXml($Xml) } catch { return 'XML da tarefa ilegivel' }
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $principals = @($doc.GetElementsByTagName('Principal'))
    if ($principals.Count -ne 1) { return 'XML da tarefa sem um Principal unico' }
    foreach ($p in $principals) {
        $run = "$($p['RunLevel'].InnerText)"
        if ($run -and $run -ne 'LeastPrivilege') { return "tarefa anterior rodava com privilegio elevado ($run)" }
        if ($p['GroupId']) { return 'tarefa anterior rodava como um grupo' }
        $user = "$($p['UserId'].InnerText)"
        if ($user -ne $me) { return "tarefa anterior rodava como outra conta ($user)" }
    }
    $actions = @($doc.GetElementsByTagName('Actions'))
    if ($actions.Count -ne 1) { return 'XML da tarefa sem um bloco de acoes unico' }
    $steps = @($actions[0].ChildNodes | Where-Object { $_.NodeType -eq 'Element' })
    if ($steps.Count -ne 1 -or $steps[0].LocalName -ne 'Exec') { return 'tarefa anterior tinha acoes que nao sao do otimizador' }
    $cmd = "$($steps[0]['Command'].InnerText)"
    $arg = "$($steps[0]['Arguments'].InnerText)"
    if ($cmd -ne 'powershell.exe' -or $arg -notmatch $script:FFOwnTaskArgs -or $steps[0]['WorkingDirectory']) {
        return 'tarefa anterior executava um comando que nao e o do otimizador'
    }
    return $null
}

# ======================= DIARIO =======================

# O nome comeca por um numero de sequencia (maior ja existente na pasta + 1):
# a ordem por nome e a ordem das execucoes mesmo que o relogio ande para tras.
# A data vem depois, so para leitura humana.
function Get-NextJournalSeq {
    $max = 0
    $dir = Get-JournalDir
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.json' -File) {
            if ($f.Name -match '^(\d{6})-') { $n = [int]$Matches[1]; if ($n -gt $max) { $max = $n } }
        }
    }
    return ($max + 1)
}

function Start-Journal {
    param([string]$Path)
    if (-not $Path) {
        if (-not $script:FFTestJournalDir) { Initialize-ProtectedJournalDir }
        $name = '{0:d6}-{1}.json' -f (Get-NextJournalSeq), (Get-Date -Format 'yyyyMMdd-HHmmss')
        $Path = Join-Path (Get-JournalDir) $name
    }
    $script:FFJournalPath = $Path
    $script:FFJournalEntries = New-Object System.Collections.ArrayList
}

function Set-JournalModule {
    param([string]$Name)
    $script:FFJournalModule = $Name
}

function Save-Journal {
    param([string]$Path = $script:FFJournalPath, $Entries = $script:FFJournalEntries)
    if ($script:FFDryRun) { return }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $doc = [ordered]@{ version = 2; entries = @($Entries) }
    $isNew = -not (Test-Path -LiteralPath $Path)
    [System.IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $doc -Depth 6), $script:FFUtf8NoBom)
    # Diario novo na pasta de producao: dono Administradores (ver Set-AdminOwner).
    # Um arquivo que ja estava la com outro dono nao e "adotado": o desfazer o recusa.
    if ($isNew -and $dir -eq (Get-ProductionJournalDir)) { Set-AdminOwner $Path -File }
}

# O arquivo so nasce na primeira entrada: uma execucao que nao muda nada nao
# cria diario vazio. Alvo fora da lista fechada lanca erro ANTES de gravar.
function Add-JournalEntry {
    param([string]$Type, [string]$Target, $Before, $After, [bool]$Reversible = $true, [string]$Manual = '', [hashtable]$Data = @{})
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
    if ($Type -ne 'manual') {
        $why = Get-JournalTargetRefusal $e
        if ($why) { throw "Recusado pela lista fechada: $why" }
    }
    if ($script:FFDryRun) {
        [void]$script:FFJournalEntries.Add($e)
        return $e
    }
    if (-not $script:FFJournalPath) { Start-Journal }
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

# ======================= REGISTRO =======================

# $true = existe, $false = nao existe, $null = nao deu para saber (acesso
# negado etc.). "Nao deu para saber" nunca e tratado como "nao existe".
function Test-RegKey {
    param([string]$Path)
    try { [void](Get-Item -LiteralPath $Path -ErrorAction Stop); return $true }
    catch [System.Management.Automation.ItemNotFoundException] { return $false }
    catch { return $null }
}

# exists = $true / $false, ou $null + error quando a leitura falhou por outro
# motivo que nao "chave/valor ausente". Quem chama nao pode alterar nem apagar
# um valor cujo estado nao conseguiu ler.
function Get-RegState {
    param([string]$Path, [string]$Name)
    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
    } catch [System.Management.Automation.ItemNotFoundException] {
        return @{ exists = $false }
    } catch {
        return @{ exists = $null; error = $_.Exception.Message }
    }
    try {
        if ($key.GetValueNames() -notcontains $Name) { return @{ exists = $false } }
        return @{
            exists = $true
            kind   = $key.GetValueKind($Name).ToString()
            value  = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    } catch {
        return @{ exists = $null; error = $_.Exception.Message }
    }
}

function Set-RegState {
    param([string]$Path, [string]$Name, $State)
    if ($State.exists) {
        # New-Item -Force numa chave que ja existe APAGA os valores dela
        # (confirmado em teste): so cria quando realmente nao existe.
        if ((Test-RegKey $Path) -eq $false) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        $v = $State.value
        if ($State.kind -eq 'Binary') { $v = [byte[]]@($v) }
        elseif ($State.kind -eq 'MultiString') { $v = [string[]]@($v) }
        Set-ItemProperty -LiteralPath $Path -Name $Name -Value $v -Type $State.kind -Force -ErrorAction Stop
    } else {
        $cur = Get-RegState $Path $Name
        if ($null -eq $cur.exists) { throw "nao foi possivel ler $Path\$Name ($($cur.error)); valor nao apagado" }
        if ($cur.exists) { Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop }
    }
}

# Chaves que ainda nao existem no caminho, da mais funda para a mais rasa.
function Get-MissingRegKeys {
    param([string]$Path)
    $missing = @()
    $p = $Path
    while ($p -and (Test-RegKey $p) -eq $false) {
        $missing += $p
        $p = Split-Path -Parent $p
    }
    return $missing
}

# Sem -Type: mantem o tipo do valor existente; se nao existe, inteiro vira
# DWord e texto vira String. Sem -CreateKey: chave ausente = nao faz nada.
# Com -CreateKey o diario guarda quais chaves foram criadas, para o desfazer
# remove-las se ficarem vazias.
function Set-RegTracked {
    param([string]$Path, [string]$Name, $Value, [string]$Type, [switch]$CreateKey)
    if (-not (Test-RegTargetAllowed $Path $Name)) { throw "Recusado pela lista fechada: valor de registro fora da lista: $Path\$Name" }
    if ((Test-RegKey $Path) -eq $false -and -not $CreateKey) { return }
    $before = Get-RegState $Path $Name
    $data = @{ path = $Path; name = $Name; keyCreated = $false; createdKeys = @() }
    if ($null -eq $before.exists) {
        $e = Add-JournalEntry -Type 'reg' -Target "$Path\$Name" -Before $before -After $null -Data $data
        Set-JournalFailed $e "leitura do valor anterior falhou: $($before.error); nao alterado"
        return
    }
    if (-not $Type) {
        if ($before.exists) { $Type = $before.kind }
        elseif ($Value -is [string]) { $Type = 'String' }
        else { $Type = 'DWord' }
    }
    if ($before.exists -and $before.kind -eq $Type -and (Test-SameValue $before.value $Value)) { return }
    $created = @(Get-MissingRegKeys $Path)
    $data.keyCreated = ($created.Count -gt 0)
    $data.createdKeys = $created
    $after = @{ exists = $true; kind = $Type; value = $Value }
    $e = Add-JournalEntry -Type 'reg' -Target "$Path\$Name" -Before $before -After $after -Data $data
    if ($script:FFDryRun) { return }
    try { Set-RegState $Path $Name $after } catch { Set-JournalFailed $e $_.Exception.Message }
}

function Remove-RegTracked {
    param([string]$Path, [string]$Name)
    if (-not (Test-RegTargetAllowed $Path $Name)) { throw "Recusado pela lista fechada: valor de registro fora da lista: $Path\$Name" }
    $before = Get-RegState $Path $Name
    if ($before.exists -eq $false) { return }
    $data = @{ path = $Path; name = $Name; keyCreated = $false; createdKeys = @() }
    $after = @{ exists = $false }
    $e = Add-JournalEntry -Type 'reg' -Target "$Path\$Name" -Before $before -After $after -Data $data
    if ($null -eq $before.exists) {
        Set-JournalFailed $e "leitura do valor anterior falhou: $($before.error); nao alterado"
        return
    }
    if ($script:FFDryRun) { return }
    try { Set-RegState $Path $Name $after } catch { Set-JournalFailed $e $_.Exception.Message }
}

# Remove as chaves que o aplicar criou, se ficaram vazias (sem valores e sem
# subchaves). Chave que ganhou algo de outro programa fica.
function Remove-CreatedRegKeys {
    param($Keys)
    foreach ($k in @($Keys)) {
        if (-not $k) { continue }
        try {
            $item = Get-Item -LiteralPath $k -ErrorAction Stop
            if ($item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0) { Remove-Item -LiteralPath $k -Force -ErrorAction Stop }
        } catch {}
    }
}

# ======================= SERVICOS =======================

# O StartType do Get-Service achata "Automatico (inicio atrasado)" e "Manual
# (gatilho)". O detalhe fica no registro do servico.
function Get-ServiceDetail {
    param([string]$Name)
    $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    $d = @{ start = $null; delayedAutostart = 0; hasTrigger = $false }
    try {
        $p = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
        $d.start = [int]$p.Start
        if ($null -ne $p.DelayedAutostart) { $d.delayedAutostart = [int]$p.DelayedAutostart }
        $d.hasTrigger = [bool](Test-Path -LiteralPath "$key\TriggerInfo")
    } catch {}
    return $d
}

# Para um servico e registra que ele estava rodando. Entrada propria: se a
# troca do tipo de inicio falhar depois, o desfazer ainda religa o servico.
# Devolve o status anterior ('Running', 'Stopped'...), ou $null se o servico
# nao existe.
function Stop-ServiceTracked {
    param([string]$Name)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) { return $null }
    $status = "$($svc.Status)"
    if ($status -eq 'Stopped') { return $status }
    $e = Add-JournalEntry -Type 'servicestop' -Target $Name -Before @{ status = $status } -After @{ status = 'Stopped' }
    if ($script:FFDryRun) { return $status }
    try { Stop-Service -Name $Name -Force -ErrorAction Stop } catch { Set-JournalFailed $e $_.Exception.Message }
    return $status
}

function Set-ServiceTracked {
    param([string]$Name, [string]$StartupType, [switch]$Stop)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) { return }
    if ($Stop) { [void](Stop-ServiceTracked -Name $Name) }
    if ("$($svc.StartType)" -eq $StartupType) { return }
    $detail = Get-ServiceDetail $Name
    $before = @{ startType = "$($svc.StartType)"; start = $detail.start; delayedAutostart = $detail.delayedAutostart; hasTrigger = $detail.hasTrigger }
    $e = Add-JournalEntry -Type 'service' -Target $Name -Before $before -After @{ startType = $StartupType }
    if ($script:FFDryRun) { return }
    try { Set-Service -Name $Name -StartupType $StartupType -ErrorAction Stop } catch { Set-JournalFailed $e $_.Exception.Message }
}

# ======================= ENERGIA =======================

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

# Ativa o plano Alto desempenho. Devolve $false quando nao conseguiu ler o
# estado anterior ou ativar: o que nao da para desfazer nao e alterado.
function Set-PowerSchemeTracked {
    $scheme = $script:FFHighPerfScheme
    $before = Get-ActivePowerScheme
    if (-not $before) { return $false }
    if ($before -eq $scheme) { return $true }
    $e = Add-JournalEntry -Type 'powerscheme' -Target $scheme -Before $before -After $scheme
    if ($script:FFDryRun) { return $true }
    powercfg /setactive $scheme 2>&1 | Out-Null
    if ((Get-ActivePowerScheme) -ne $scheme) {
        Set-JournalFailed $e 'powercfg /setactive nao ativou o plano'
        return $false
    }
    return $true
}

# So altera o indice AC (na tomada) de um ajuste da lista, e so no plano Alto
# desempenho. O indice DC (bateria) e lido e gravado no diario como
# referencia, mas nunca alterado.
function Set-PowerTracked {
    param([string]$Name, [uint32]$Ac)
    $t = $script:FFPowerTargets[$Name]
    if (-not $t) { throw "Recusado pela lista fechada: ajuste de energia fora da lista: $Name" }
    $scheme = $script:FFHighPerfScheme
    $q = ConvertFrom-PowerQuery (powercfg /qh $scheme $t.subgroup $t.setting 2>$null | Out-String)
    if (-not $q) { return $false }
    if ($q.ac -eq $Ac) { return $true }
    $e = Add-JournalEntry -Type 'power' -Target $Name -Before @{ ac = $q.ac; dc = $q.dc } -After @{ ac = $Ac; dc = $q.dc } -Data @{ scheme = $scheme; subgroup = $t.subgroup; setting = $t.setting }
    if ($script:FFDryRun) { return $true }
    powercfg /setacvalueindex $scheme $t.subgroup $t.setting $Ac 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Set-JournalFailed $e "powercfg /setacvalueindex saiu com codigo $LASTEXITCODE"
        return $false
    }
    return $true
}

# "powercfg /hibernate off" tambem desliga a Inicializacao Rapida
# (HiberbootEnabled), e ligar de novo nao a traz de volta: o valor anterior
# vai no diario e o desfazer o regrava.
function Set-HibernateTracked {
    param([bool]$Enabled)
    $cur = (Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled')
    if (-not $cur.exists) { return }
    $before = ($cur.value -eq 1)
    if ($before -eq $Enabled) { return }
    $hiberboot = Get-RegState $script:FFHiberbootPath $script:FFHiberbootName
    $data = @{}
    if ($null -ne $hiberboot.exists) { $data.hiberboot = $hiberboot }
    $e = Add-JournalEntry -Type 'hibernate' -Target 'hibernate' -Before $before -After $Enabled -Data $data
    if ($script:FFDryRun) { return }
    $arg = 'off'
    if ($Enabled) { $arg = 'on' }
    powercfg /hibernate $arg 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Set-JournalFailed $e "powercfg /hibernate saiu com codigo $LASTEXITCODE" }
}

# ======================= TAREFAS AGENDADAS =======================

function Get-TaskState {
    param([string]$TaskPath, [string]$TaskName)
    # 'Unknown' = nao deu para ler (servico do Agendador parado etc.). Nunca e
    # tratado como "nao existe": quem chama nao altera a tarefa.
    try {
        $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop
        return "$($t.State)"
    } catch {
        if ($_.CategoryInfo.Category -eq [System.Management.Automation.ErrorCategory]::ObjectNotFound) { return 'Absent' }
        return 'Unknown'
    }
}

function Disable-TaskTracked {
    param([string]$TaskPath, [string]$TaskName)
    $before = Get-TaskState $TaskPath $TaskName
    if ($before -eq 'Absent' -or $before -eq 'Disabled' -or $before -eq 'Unknown') { return }
    $e = Add-JournalEntry -Type 'task' -Target "$TaskPath$TaskName" -Before $before -After 'Disabled' -Data @{ taskPath = $TaskPath; taskName = $TaskName }
    if ($script:FFDryRun) { return }
    try { Disable-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop | Out-Null } catch { Set-JournalFailed $e $_.Exception.Message }
}

# Tarefa criada pelo FrameForge. Se nao existia, o desfazer a remove. Se ja
# existia, o XML dela vai para o diario antes de ser sobrescrita e o desfazer
# o restaura (ver Get-TaskXmlRefusal para o que nao e restaurado sozinho).
function Register-TaskTracked {
    param([string]$TaskName, $Action, $Trigger, $Principal)
    $before = Get-TaskState '\' $TaskName
    # Sem saber se ja existe uma, ou sem conseguir guardar a que existe, a
    # tarefa nao e sobrescrita (devolve $false; nada foi alterado).
    if ($before -eq 'Unknown') { return $false }
    $data = @{ taskPath = '\'; taskName = $TaskName }
    if ($before -ne 'Absent') {
        try { $data.xml = "$(Export-ScheduledTask -TaskPath '\' -TaskName $TaskName -ErrorAction Stop)" } catch { return $false }
    }
    $e = Add-JournalEntry -Type 'task' -Target "\$TaskName" -Before $before -After 'Ready' -Data $data
    if ($script:FFDryRun) { return $true }
    try {
        Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Force -ErrorAction Stop | Out-Null
    } catch {
        Set-JournalFailed $e $_.Exception.Message
        return $false
    }
    return $true
}

# ======================= DESFAZER =======================

# Desfaz UMA entrada ja conferida. Devolve avisos (texto) sobre o que nao pode
# ser restaurado por completo; lanca erro se a restauracao falhou.
function Undo-JournalEntry {
    param($e)
    $notes = @()
    switch ($e.type) {
        'reg' {
            Set-RegState $e.path $e.name $e.before
            Remove-CreatedRegKeys $e.createdKeys
        }
        'service' {
            Set-Service -Name $e.target -StartupType $e.before.startType -ErrorAction Stop
            if ($e.before.startType -eq 'Automatic' -and $e.before.delayedAutostart -eq 1) {
                sc.exe config $e.target start= delayed-auto 2>&1 | Out-Null
                if ($LASTEXITCODE -ne 0) { $notes += "Servico $($e.target): voltou a Automatico, mas o inicio atrasado nao pode ser restaurado." }
            }
            if ($e.before.hasTrigger -eq $true -and -not (Get-ServiceDetail $e.target).hasTrigger) {
                $notes += "Servico $($e.target): o gatilho de inicio que existia antes nao pode ser restaurado."
            }
            # Diarios antigos (versao 1) guardavam o status junto do tipo de inicio.
            if ($e.before.status -eq 'Running') { Start-Service -Name $e.target -ErrorAction SilentlyContinue }
        }
        'servicestop' {
            if ($e.before.status -eq 'Running') {
                try { Start-Service -Name $e.target -ErrorAction Stop }
                catch { $notes += "Servico $($e.target): nao foi possivel iniciar de novo ($($_.Exception.Message))." }
            }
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
            if ($null -ne $e.hiberboot) {
                try { Set-RegState $script:FFHiberbootPath $script:FFHiberbootName $e.hiberboot }
                catch { $notes += "Inicializacao Rapida: nao foi possivel restaurar o valor anterior ($($_.Exception.Message))." }
            }
        }
        'task' {
            if ($e.before -eq 'Absent') {
                if ((Get-TaskState $e.taskPath $e.taskName) -ne 'Absent') {
                    Unregister-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -Confirm:$false -ErrorAction Stop
                }
            } elseif ($e.after -eq 'Disabled') {
                Enable-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -ErrorAction Stop | Out-Null
            } else {
                # Tarefa propria que ja existia e foi sobrescrita.
                $why = Get-TaskXmlRefusal $e.xml
                if ($why) {
                    if ((Get-TaskState $e.taskPath $e.taskName) -ne 'Absent') {
                        Unregister-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -Confirm:$false -ErrorAction Stop
                    }
                    $notes += "Tarefa $($e.taskName): a versao nova foi removida, mas a anterior NAO foi restaurada ($why)."
                } else {
                    Register-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -Xml $e.xml -Force -ErrorAction Stop | Out-Null
                    if ($e.before -eq 'Disabled') { Disable-ScheduledTask -TaskPath $e.taskPath -TaskName $e.taskName -ErrorAction SilentlyContinue | Out-Null }
                }
            }
        }
        default { throw "tipo de entrada desconhecido: $($e.type)" }
    }
    return $notes
}

# Mudanca reversivel, aplicada e ainda nao desfeita.
function Test-EntryPending {
    param($e)
    return (-not $e.failed -and -not $e.undone -and $e.type -ne 'manual' -and $e.reversible -ne $false)
}

function Get-EntryKey {
    param($e)
    return "$($e.type)|$($e.target)"
}

# Alvos com mudanca pendente em diarios MAIS NOVOS que o indicado (mesma pasta):
# chave "tipo|alvo" -> nome do diario. Desfazer um item antigo por cima de uma
# mudanca mais nova no mesmo alvo gravaria o valor errado, entao e recusado.
function Get-NewerPendingTargets {
    param([string]$Path)
    $map = @{}
    $dir = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $map }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Where-Object { $_.Name -match '^\d{6}-' -and [string]::CompareOrdinal($_.Name, $leaf) -gt 0 } | Sort-Object Name)) {
        try {
            $doc = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch { continue }
        foreach ($x in @($doc.entries)) {
            if ($x -and (Test-EntryPending $x)) { $map[(Get-EntryKey $x)] = $f.BaseName }
        }
    }
    return $map
}

# Restaura em ordem inversa. Entradas ja desfeitas, que falharam ao aplicar ou
# de outro modulo (quando -Module e informado) sao ignoradas, entao rodar duas
# vezes da o mesmo resultado. Entrada fora da lista fechada e recusada e
# reportada, nunca aplicada. Num processo elevado, arquivo que nao esta na
# pasta protegida e recusado inteiro.
# -Index N desfaz so a entrada N (a posicao dela no arquivo). Em qualquer modo,
# uma entrada cujo alvo tem mudanca pendente mais nova (outro diario, ou mais
# adiante neste e fora do que esta sendo desfeito agora) e recusada: primeiro
# desfaz-se a mais nova. -IgnoreNewer e do Undo-AllJournals, que ja percorre
# da mais nova para a mais antiga.
function Undo-Journal {
    param([string]$Path, [string]$Module, [int]$Index = -1, [switch]$IgnoreNewer)
    $messages = New-Object System.Collections.ArrayList
    $result = @{ restored = 0; failed = 0; manual = 0; refused = 0; messages = $messages }

    if ((Test-IsElevated) -and -not (Test-JournalFileTrusted $Path)) {
        $result.refused = 1
        [void]$messages.Add("Recusado: o diario $(Split-Path $Path -Leaf) nao esta na pasta protegida ou nao pertence a Administradores/SYSTEM.")
        return $result
    }
    try {
        $doc = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $entries = @($doc.entries)
    } catch {
        $result.failed = 1
        [void]$messages.Add("Falha ao ler o diario $(Split-Path $Path -Leaf): $($_.Exception.Message)")
        return $result
    }
    $changed = $false
    if ($Index -ge $entries.Count) {
        $result.failed = 1
        [void]$messages.Add("Item $Index nao existe no diario $(Split-Path $Path -Leaf).")
        return $result
    }
    $newer = @{}
    if (-not $IgnoreNewer) { $newer = Get-NewerPendingTargets $Path }

    for ($i = $entries.Count - 1; $i -ge 0; $i--) {
        $e = $entries[$i]
        if ($Index -ge 0 -and $i -ne $Index) { continue }
        if ($Module -and $e.module -ne $Module) { continue }
        if ($e.failed -or $e.undone) { continue }
        if ($e.type -eq 'manual' -or $e.reversible -eq $false) {
            # Sem volta: avisa uma vez e marca como ja avisado.
            $result.manual++
            [void]$messages.Add("Sem desfazer automatico: $($e.target) - $($e.manual)")
            $e.undone = $true
            $changed = $true
            continue
        }
        $why = Get-JournalEntryRefusal $e
        if (-not $why) {
            $k = Get-EntryKey $e
            if ($newer.ContainsKey($k)) {
                $why = "o mesmo alvo foi alterado depois pela execucao $($newer[$k]); desfaca ela primeiro"
            } elseif ($Index -ge 0 -or $Module) {
                # So no desfazer parcial: no completo a ordem inversa ja cuida disso.
                for ($j = $i + 1; $j -lt $entries.Count; $j++) {
                    if ((Test-EntryPending $entries[$j]) -and (Get-EntryKey $entries[$j]) -eq $k) { $why = 'o mesmo alvo tem uma mudanca mais nova nesta execucao; desfaca ela primeiro' }
                }
            }
        }
        if ($why) {
            $result.refused++
            [void]$messages.Add("Recusado: $($e.target) - $why")
            continue
        }
        try {
            foreach ($n in @(Undo-JournalEntry $e)) { if ($n) { [void]$messages.Add($n) } }
            $e.undone = $true
            $result.restored++
            # Grava a cada item: se o processo for morto no meio, o que ja
            # voltou continua marcado como desfeito.
            Save-Journal -Path $Path -Entries $entries
            $changed = $false
        } catch {
            $result.failed++
            [void]$messages.Add("Falha ao desfazer $($e.target): $($_.Exception.Message)")
        }
    }

    if ($changed) { Save-Journal -Path $Path -Entries $entries }
    return $result
}

# Desfaz TODAS as execucoes que ainda tem algo pendente, da mais nova para a
# mais antiga (a ordem dos nomes de arquivo e a ordem das execucoes). Assim o
# valor que volta e o de antes da PRIMEIRA execucao, nao o da penultima.
function Undo-AllJournals {
    param([string]$Module)
    $messages = New-Object System.Collections.ArrayList
    $total = @{ runs = 0; restored = 0; failed = 0; manual = 0; refused = 0; messages = $messages }
    $dir = Get-JournalDir
    if (-not (Test-Path -LiteralPath $dir)) { return $total }
    $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Sort-Object Name -Descending)
    foreach ($f in $files) {
        $r = Undo-Journal -Path $f.FullName -Module $Module -IgnoreNewer
        if (($r.restored + $r.failed + $r.manual + $r.refused) -eq 0) { continue }
        $total.runs++
        [void]$messages.Add("Execucao $($f.BaseName): $($r.restored) restaurado(s), $($r.failed) falha(s), $($r.manual) sem desfazer automatico, $($r.refused) recusado(s).")
        foreach ($m in $r.messages) { [void]$messages.Add($m) }
        foreach ($k in @('restored', 'failed', 'manual', 'refused')) { $total[$k] += $r[$k] }
    }
    return $total
}
