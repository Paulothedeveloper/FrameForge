# Testes de seguranca do diario/desfazer. Roda SEM admin. So toca a chave de
# teste HKCU:\Software\FrameForgeTest (apagada no fim) e pastas temporarias.
# Nenhuma entrada adulterada aponta para algo real: registro so dentro da chave
# de teste, servico/tarefa/GUID de energia com nomes que nao existem.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
# Sai com codigo 1 se qualquer afirmacao falhar.

. (Join-Path $PSScriptRoot '..\lib\journal.ps1')

$key = 'HKCU:\Software\FrameForgeTest'
$tmp = Join-Path $env:TEMP ('frameforge-sec-test-' + [guid]::NewGuid().ToString('N'))
$jdir = Join-Path $tmp 'journal'
$script:fails = 0
$script:locked = $false
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User

function Assert {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { Write-Output "PASS  $Message" }
    else { Write-Output "FAIL  $Message"; $script:fails++ }
}

function Write-TestJournal {
    param([string]$Path, $Entries)
    $doc = [ordered]@{ version = 1; entries = @($Entries) }
    [System.IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $doc -Depth 6), (New-Object System.Text.UTF8Encoding $false))
}

function New-TestEntry {
    param([string]$Type, [string]$Target, $Before, [hashtable]$Data = @{})
    $e = [ordered]@{ module = 'tamper'; type = $Type; target = $Target; before = $Before; after = $null; time = ''; reversible = $true; manual = ''; failed = $false; undone = $false }
    foreach ($k in $Data.Keys) { $e[$k] = $Data[$k] }
    return $e
}

# Nega a leitura de valores da subchave para o proprio usuario: abrir a chave
# passa a dar "acesso negado", que e um erro diferente de "nao existe".
function Set-TestKeyLock {
    param([bool]$Locked)
    $rights = [System.Security.AccessControl.RegistryRights]'ChangePermissions, ReadPermissions'
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\FrameForgeTest\Locked', [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, $rights)
    if (-not $k) { return }
    try {
        $sec = $k.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
        $rule = New-Object System.Security.AccessControl.RegistryAccessRule($me, [System.Security.AccessControl.RegistryRights]::QueryValues, [System.Security.AccessControl.AccessControlType]::Deny)
        if ($Locked) { $sec.AddAccessRule($rule) } else { [void]$sec.RemoveAccessRule($rule) }
        $k.SetAccessControl($sec)
        $script:locked = $Locked
    } finally { $k.Close() }
}

try {
    if (Test-Path $key) { Remove-Item $key -Recurse -Force }
    New-Item -Path $key -Force | Out-Null
    New-Item -ItemType Directory -Path $jdir -Force | Out-Null

    # ================= 1. lista fechada: entrada adulterada =================
    # Modo de teste DESLIGADO: valem as regras de producao, em que a propria
    # chave de teste esta fora da lista.
    Disable-JournalTestMode
    New-ItemProperty -Path $key -Name 'Victim' -Value 'intacto' -PropertyType String | Out-Null
    $fakeA = '11111111-1111-1111-1111-111111111111'
    $fakeB = '22222222-2222-2222-2222-222222222222'
    $fakeC = '33333333-3333-3333-3333-333333333333'
    $tampered = Join-Path $tmp 'tampered.json'
    Write-TestJournal $tampered @(
        (New-TestEntry 'reg' "$key\Victim" @{ exists = $true; kind = 'String'; value = 'INVADIDO' } @{ path = $key; name = 'Victim' }),
        (New-TestEntry 'reg' "$key\Planted" @{ exists = $true; kind = 'String'; value = 'calc.exe' } @{ path = $key; name = 'Planted' }),
        (New-TestEntry 'service' 'FrameForgeNoSuchSvc' @{ startType = 'Automatic'; status = 'Running' }),
        (New-TestEntry 'task' '\FrameForgeNoSuchTask' 'Absent' @{ taskPath = '\'; taskName = 'FrameForgeNoSuchTask' }),
        (New-TestEntry 'power' 'x/y' @{ ac = 0; dc = 0 } @{ scheme = $fakeA; subgroup = $fakeB; setting = $fakeC }),
        (New-TestEntry 'powerscheme' $fakeA $fakeB),
        (New-TestEntry 'exec' 'calc.exe' $null)
    )
    $r = Undo-Journal -Path $tampered
    Assert ($r.restored -eq 0) "adulterado: nenhuma entrada foi aplicada (restauradas: $($r.restored))"
    Assert ($r.refused -eq 7) "adulterado: as 7 entradas foram recusadas (recusadas: $($r.refused))"
    Assert ((Get-ItemProperty -Path $key -Name 'Victim').Victim -eq 'intacto') 'adulterado: valor existente nao foi sobrescrito'
    Assert ($null -eq (Get-ItemProperty -Path $key -Name 'Planted' -ErrorAction SilentlyContinue)) 'adulterado: nenhum valor novo foi plantado'
    Assert (@($r.messages | Where-Object { $_ -match '^Recusado' }).Count -eq 7) 'adulterado: cada recusa e reportada'
    $after = @((Get-Content -LiteralPath $tampered -Raw -Encoding UTF8 | ConvertFrom-Json).entries)
    Assert (@($after | Where-Object { $_.undone }).Count -eq 0) 'adulterado: entradas recusadas nao sao marcadas como desfeitas'

    # Aplicar passa pela mesma lista: alvo fora dela nao e gravado nem aplicado.
    $threw = $false
    Start-Journal -Path (Join-Path $tmp 'blocked.json')
    try { Set-RegTracked -Path $key -Name 'Blocked' -Value 1 } catch { $threw = $true }
    Assert $threw 'aplicar: alvo fora da lista fechada e recusado'
    Assert ($null -eq (Get-ItemProperty -Path $key -Name 'Blocked' -ErrorAction SilentlyContinue)) 'aplicar: alvo recusado nao foi escrito'
    Assert (-not (Test-Path (Join-Path $tmp 'blocked.json'))) 'aplicar: alvo recusado nao entra no diario'

    # A regra em si (funcao pura, sem tocar em nada).
    $ok = { param($e) $null -eq (Get-JournalEntryRefusal $e) }
    $state = @{ exists = $true; kind = 'DWord'; value = 2 }
    Assert (& $ok (New-TestEntry 'reg' 'x' $state @{ path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; name = 'Win32PrioritySeparation' })) 'lista: valor de registro do otimizador e aceito'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $state @{ path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; name = 'Outro' }))) 'lista: mesmo caminho com outro nome e recusado'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $state @{ path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; name = 'evil' }))) 'lista: chave Run com nome qualquer e recusada'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' @{ exists = $true; kind = 'Unknown'; value = 2 } @{ path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; name = 'Win32PrioritySeparation' }))) 'lista: tipo de valor desconhecido e recusado'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $state @{ path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; name = 'Win32PrioritySeparation'; createdKeys = @('HKLM:\SOFTWARE\Outra') }))) 'lista: chave criada que nao e ancestral do alvo e recusada'
    $run = 'Registry::HKU\S-1-5-21-1-2-3-1001\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    $cmd = @{ exists = $true; kind = 'String'; value = 'app.exe' }
    Assert (& $ok (New-TestEntry 'reg' 'x' $cmd @{ path = $run; name = 'Discord' })) 'lista: item de inicializacao conhecido na chave Run e aceito'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $cmd @{ path = $run; name = 'Updater' }))) 'lista: item de inicializacao desconhecido e recusado'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $cmd @{ path = 'Registry::HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies'; name = 'Discord' }))) 'lista: nome conhecido fora da chave Run e recusado'
    $svc = @{ startType = 'Automatic'; status = 'Running' }
    Assert (& $ok (New-TestEntry 'service' 'DiagTrack' $svc)) 'lista: servico do otimizador e aceito'
    Assert (-not (& $ok (New-TestEntry 'service' 'WinDefend' $svc))) 'lista: outro servico e recusado'
    Assert (-not (& $ok (New-TestEntry 'service' 'DiagTrack' @{ startType = 'Boot'; status = 'Running' }))) 'lista: tipo de inicio fora de Automatic/Manual/Disabled e recusado'
    $hp = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $pw = @{ scheme = $hp; subgroup = '54533251-82be-4824-96c1-47b60b740d00'; setting = 'bc5038f7-23e0-4960-96da-33abaf5935ec' }
    Assert (& $ok (New-TestEntry 'power' 'x' @{ ac = 100; dc = 50 } $pw)) 'lista: ajuste de energia do otimizador e aceito'
    $pw2 = $pw.Clone(); $pw2.scheme = $fakeA
    Assert (-not (& $ok (New-TestEntry 'power' 'x' @{ ac = 100; dc = 50 } $pw2))) 'lista: ajuste de energia em outro plano e recusado'
    Assert (-not (& $ok (New-TestEntry 'power' 'x' @{ ac = '0 & calc'; dc = 0 } $pw))) 'lista: indice de energia nao numerico e recusado'
    Assert (& $ok (New-TestEntry 'powerscheme' $hp '381b4222-f694-41f0-9685-ff5bb260df2e')) 'lista: troca de plano de/para GUID valido e aceita'
    Assert (-not (& $ok (New-TestEntry 'powerscheme' $hp 'abc & calc'))) 'lista: plano anterior que nao e GUID e recusado'
    $siuf = '\Microsoft\Windows\Feedback\Siuf\'
    $tel = New-TestEntry 'task' 'x' 'Ready' @{ taskPath = $siuf; taskName = 'DmClient' }; $tel.after = 'Disabled'
    Assert (& $ok $tel) 'lista: tarefa de telemetria desativada pelo otimizador pode ser reativada'
    Assert (-not (& $ok (New-TestEntry 'task' 'x' 'Ready' @{ taskPath = $siuf; taskName = 'DmClient' }))) 'lista: tarefa do Windows sem "depois = Disabled" e recusada'
    $telXml = New-TestEntry 'task' 'x' 'Ready' @{ taskPath = $siuf; taskName = 'DmClient'; xml = '<Task/>' }; $telXml.after = 'Disabled'
    Assert (-not (& $ok $telXml)) 'lista: tarefa do Windows com XML para registrar por cima e recusada'
    $ownOk = New-TestEntry 'task' 'x' 'Ready' @{ taskPath = '\'; taskName = 'VideoAppsOptimizer'; xml = '<Task/>' }; $ownOk.after = 'Ready'
    Assert (& $ok $ownOk) 'lista: a tarefa propria sobrescrita pode carregar o XML anterior'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $cmd @{ path = $run; name = '*Teams*' }))) 'lista: nome de valor com curinga e recusado'
    $deep = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
    Assert (& $ok (New-TestEntry 'reg' 'x' $state @{ path = $deep; name = 'AllowTelemetry'; createdKeys = @($deep) })) 'lista: chave criada funda (o proprio alvo) e aceita'
    Assert (-not (& $ok (New-TestEntry 'reg' 'x' $state @{ path = $deep; name = 'AllowTelemetry'; createdKeys = @('HKLM:\SOFTWARE') }))) 'lista: chave criada rasa (HKLM:\SOFTWARE) e recusada'
    $hb = New-TestEntry 'hibernate' 'hibernate' $true @{ hiberboot = @{ exists = $true; kind = 'DWord'; value = 1 } }
    Assert (& $ok $hb) 'lista: hibernacao com Inicializacao Rapida 0/1 e aceita'
    $hb.hiberboot = @{ exists = $true; kind = 'DWord'; value = 7 }
    Assert (-not (& $ok $hb)) 'lista: Inicializacao Rapida com valor fora de 0/1 e recusada'
    Assert (-not (& $ok (New-TestEntry 'task' 'x' 'Ready' @{ taskPath = '\Microsoft\Windows\Defrag\'; taskName = 'ScheduledDefrag' }))) 'lista: outra tarefa e recusada'
    Assert (-not (& $ok (New-TestEntry 'task' 'x' 'Absent' @{ taskPath = '\Microsoft\Windows\Feedback\Siuf\'; taskName = 'DmClient' }))) 'lista: remover tarefa do Windows e recusado (so a tarefa propria pode ser removida)'
    $ownNew = New-TestEntry 'task' 'x' 'Absent' @{ taskPath = '\'; taskName = 'VideoAppsOptimizer' }; $ownNew.after = 'Ready'
    Assert (& $ok $ownNew) 'lista: a tarefa criada pelo otimizador pode ser removida'

    # XML de tarefa anterior: so volta sozinho se for a tarefa do proprio
    # otimizador (usuario atual, sem elevacao, comando conhecido).
    $xmlHead = '<?xml version="1.0" encoding="UTF-16"?><Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task"><Principals><Principal id="Author">'
    $ownExec = '<Exec><Command>powershell.exe</Command><Arguments>-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Pasta\VideoAppsPriority.ps1"</Arguments></Exec>'
    $mkXml = { param($principal, $exec) $xmlHead + $principal + '</Principal></Principals><Actions Context="Author">' + $exec + '</Actions></Task>' }
    $userOk = "<UserId>$($me.Value)</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel>"
    Assert ($null -eq (Get-TaskXmlRefusal (& $mkXml $userOk $ownExec))) 'tarefa: XML da tarefa do otimizador (usuario atual, sem elevacao) pode ser restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal (& $mkXml '<UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel>' $ownExec))) 'tarefa: XML que roda como SYSTEM nao e restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal (& $mkXml "<UserId>$($me.Value)</UserId><RunLevel>HighestAvailable</RunLevel>" $ownExec))) 'tarefa: XML com privilegio mais alto nao e restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal (& $mkXml '<UserId>S-1-5-21-1-2-3-1001</UserId><RunLevel>LeastPrivilege</RunLevel>' $ownExec))) 'tarefa: XML que roda como outro usuario nao e restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal (& $mkXml $userOk '<Exec><Command>cmd.exe</Command><Arguments>/c calc</Arguments></Exec>'))) 'tarefa: XML com outro comando nao e restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal (& $mkXml $userOk ($ownExec + $ownExec)))) 'tarefa: XML com mais de uma acao nao e restaurado'
    Assert ($null -ne (Get-TaskXmlRefusal 'isto nao e xml')) 'tarefa: XML ilegivel nao e restaurado'
    Assert ((Get-TaskState '\' 'FrameForgeNoSuchTask') -eq 'Absent') 'tarefa: inexistente e lida como ausente'

    # ================= modo de teste ligado daqui em diante =================
    Enable-JournalTestMode -JournalDir $jdir
    Assert ((Get-JournalDir) -eq $jdir) 'modo de teste: diario vai para a pasta de teste'

    # ================= 2. erro de leitura nao vira "nao existia" =================
    New-Item -Path "$key\Locked" -Force | Out-Null
    New-ItemProperty -Path "$key\Locked" -Name 'Keep' -Value 'sim' -PropertyType String | Out-Null
    Assert ((Get-RegState "$key\NoSuchKey" 'X').exists -eq $false) 'leitura: chave ausente = nao existe'
    Assert ((Get-RegState "$key\Locked" 'NoSuchValue').exists -eq $false) 'leitura: valor ausente = nao existe'
    Set-TestKeyLock $true
    $s = Get-RegState "$key\Locked" 'Keep'
    Assert ($null -eq $s.exists -and $s.error) "leitura: acesso negado nao vira 'nao existe' (exists=$($s.exists))"
    $lockedJournal = Join-Path $jdir 'locked.json'
    Start-Journal -Path $lockedJournal
    Set-JournalModule 'test'
    Set-RegTracked -Path "$key\Locked" -Name 'Keep' -Value 'mudou'
    Remove-RegTracked -Path "$key\Locked" -Name 'Keep'
    $threw = $false
    try { Set-RegState "$key\Locked" 'Keep' @{ exists = $false } } catch { $threw = $true }
    Assert $threw 'leitura: desfazer com leitura falhando nao apaga, lanca erro'
    Set-TestKeyLock $false
    Assert ((Get-RegState "$key\Locked" 'Keep').value -eq 'sim') 'leitura: valor com leitura falhando nao foi alterado nem apagado'
    $le = @()
    if (Test-Path $lockedJournal) { $le = @((Get-Content -LiteralPath $lockedJournal -Raw -Encoding UTF8 | ConvertFrom-Json).entries) }
    Assert ($le.Count -eq 2 -and @($le | Where-Object { $_.failed }).Count -eq 2) "leitura: a falha fica registrada no diario (entradas: $($le.Count))"
    if (Test-Path $lockedJournal) {
        $r = Undo-Journal -Path $lockedJournal
        Assert ($r.restored -eq 0 -and (Get-RegState "$key\Locked" 'Keep').value -eq 'sim') 'leitura: desfazer ignora a entrada que falhou'
        Remove-Item $lockedJournal -Force
    }

    # ================= 3. chave criada some no desfazer =================
    New-Item -Path "$key\Pre" -Force | Out-Null
    $kj = Join-Path $jdir 'keys.json'
    Start-Journal -Path $kj
    Set-RegTracked -Path "$key\A\B" -Name 'V' -Value 1 -CreateKey
    Set-RegTracked -Path "$key\A\B" -Name 'W' -Value 2 -CreateKey
    Set-RegTracked -Path "$key\Pre" -Name 'V' -Value 1 -CreateKey
    Set-RegTracked -Path "$key\Shared" -Name 'V' -Value 1 -CreateKey
    New-ItemProperty -Path "$key\Shared" -Name 'DeOutroPrograma' -Value 1 -PropertyType DWord | Out-Null
    $ke = @((Get-Content -LiteralPath $kj -Raw -Encoding UTF8 | ConvertFrom-Json).entries)
    Assert ($ke[0].keyCreated -eq $true -and @($ke[0].createdKeys).Count -eq 2) 'chave criada: diario guarda keyCreated e as 2 chaves novas (A e A\B)'
    Assert ($ke[1].keyCreated -eq $false -and $ke[2].keyCreated -eq $false) 'chave que ja existia nao e marcada como criada'
    $r = Undo-Journal -Path $kj
    Assert (-not (Test-Path "$key\A")) 'chave criada: removida no desfazer (inclusive a chave-pai criada junto)'
    Assert (Test-Path "$key\Pre") 'chave que ja existia continua la'
    Assert ((Test-Path "$key\Shared") -and (Get-RegState "$key\Shared" 'DeOutroPrograma').exists) 'chave criada que ganhou valor de terceiro nao e removida'
    Remove-Item $kj -Force

    # ================= 4. desfazer de varias execucoes, da mais nova a mais antiga =================
    New-ItemProperty -Path $key -Name 'Stack' -Value 'v0' -PropertyType String | Out-Null
    Start-Journal
    Set-JournalModule 'run1'
    Set-RegTracked -Path $key -Name 'Stack' -Value 'v1'
    Set-RegTracked -Path $key -Name 'OnlyRun1' -Value 1
    $j1 = $script:FFJournalPath
    Start-Journal
    Set-JournalModule 'run2'
    Set-RegTracked -Path $key -Name 'Stack' -Value 'v2'
    Add-JournalNote -Target 'limpeza' -Manual 'nao volta'
    $j2 = $script:FFJournalPath
    Assert ($j1 -ne $j2 -and (Split-Path -Parent $j2) -eq $jdir) 'duas execucoes geram dois diarios na pasta de teste'
    $r = Undo-AllJournals
    Assert ($r.runs -eq 2) "varias execucoes: 2 execucoes revertidas (veio $($r.runs))"
    Assert ((Get-RegState $key 'Stack').value -eq 'v0') "varias execucoes: valor voltou ao original v0, prova da ordem nova->antiga (veio $((Get-RegState $key 'Stack').value))"
    Assert (-not (Get-RegState $key 'OnlyRun1').exists) 'varias execucoes: mudanca da execucao antiga tambem voltou'
    Assert ((Split-Path $j1 -Leaf) -match '^000001-' -and (Split-Path $j2 -Leaf) -match '^000002-') "nome do diario comeca pelo numero de sequencia, nao pelo relogio ($(Split-Path $j1 -Leaf), $(Split-Path $j2 -Leaf))"
    Assert ($r.restored -eq 3 -and $r.manual -eq 1 -and $r.failed -eq 0) "varias execucoes: 3 restaurados, 1 sem desfazer automatico (veio $($r.restored)/$($r.manual)/$($r.failed))"
    $r = Undo-AllJournals
    Assert ($r.runs -eq 0 -and $r.restored -eq 0 -and $r.manual -eq 0) 'varias execucoes: segundo desfazer nao encontra nada pendente'

    # ================= 5. servicos (so leitura / nomes inexistentes) =================
    $d = Get-ServiceDetail 'wuauserv'
    Assert (($d.start -ge 2 -and $d.start -le 4) -and ($d.hasTrigger -is [bool]) -and ($null -ne $d.delayedAutostart)) "servico: le Start, DelayedAutostart e TriggerInfo do registro (Start=$($d.start))"
    Assert ($null -eq (Stop-ServiceTracked -Name 'FrameForgeNoSuchSvc')) 'servico inexistente: nada e registrado nem parado'

    # ================= 6. pasta protegida do diario (em pasta temporaria) =================
    # Sem admin nao da para tornar Administradores donos, entao o teste usa o
    # proprio usuario como dono confiavel; a ACL aplicada e a de producao.
    $prot = Join-Path $tmp 'pd\FrameForge\journal'
    New-Item -ItemType Directory -Path (Join-Path $tmp 'pd') -Force | Out-Null
    Initialize-ProtectedJournalDir -Dir $prot -TrustedOwner @($me.Value)
    $acl = [System.IO.Directory]::GetAccessControl($prot)
    $rules = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    Assert ($acl.AreAccessRulesProtected -and @($rules | Where-Object { $_.IsInherited }).Count -eq 0) 'pasta protegida: heranca desligada'
    $writers = @($rules | Where-Object { $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]'Write, Delete, ChangePermissions, TakeOwnership') } | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique)
    Assert (($writers -join ',') -eq 'S-1-5-18,S-1-5-32-544') "pasta protegida: so SYSTEM e Administradores escrevem (escrevem: $($writers -join ','))"
    Assert (@($rules | Where-Object { $_.IdentityReference.Value -eq 'S-1-5-32-545' -and $_.FileSystemRights -eq 'ReadAndExecute, Synchronize' }).Count -eq 1) 'pasta protegida: usuarios so leem'
    $denied = $false
    try { [System.IO.File]::WriteAllText((Join-Path $prot 'x.json'), '{}') } catch { $denied = $true }
    Assert $denied 'pasta protegida: processo sem admin nao consegue gravar diario nela'
    $refusedOwner = $false
    try { Initialize-ProtectedJournalDir -Dir $prot } catch { $refusedOwner = $true }
    Assert $refusedOwner 'pasta protegida: pasta ja existente com dono que nao e Administradores/SYSTEM e recusada'
    $mine = Join-Path $tmp 'mine.json'
    [System.IO.File]::WriteAllText($mine, '{}')
    Assert (-not (Test-JournalFileTrusted $mine)) 'arquivo de diario criado por usuario comum nao e confiavel para desfazer elevado'

    Disable-JournalTestMode
    Assert ((Get-JournalDir) -ne $jdir) 'modo de teste desligado: pasta de teste deixa de valer'
}
finally {
    if ($script:locked) { Set-TestKeyLock $false }
    if (Test-Path $key) { Remove-Item $key -Recurse -Force }
    # Devolve a ACL herdada as pastas protegidas para poder apagar.
    foreach ($d in @((Join-Path $tmp 'pd\FrameForge\journal'), (Join-Path $tmp 'pd\FrameForge'))) {
        if (Test-Path -LiteralPath $d) {
            $open = New-Object System.Security.AccessControl.DirectorySecurity
            $open.SetAccessRuleProtection($false, $false)
            [System.IO.Directory]::SetAccessControl($d, $open)
        }
    }
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
}

Assert (-not (Test-Path $key)) 'chave de teste removida'
Assert (-not (Test-Path -LiteralPath $tmp)) 'pasta temporaria removida'
if ($script:fails -gt 0) { Write-Output "$($script:fails) FALHA(S)"; exit 1 }
Write-Output 'TODOS OS TESTES PASSARAM'
exit 0
