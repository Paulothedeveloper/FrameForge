param(
    [string]$Options,
    [string]$LogFile = "$env:TEMP\frameforge-progress.log",
    [switch]$Undo,
    [string]$Journal,
    [string]$Module,
    # Posicao de UM item dentro do diario indicado em -Journal (desfazer por item).
    [int]$Entry = -1,
    # Simulacao: percorre os modulos, le a maquina, decide pelo perfil e relata
    # o que mudaria, sem alterar nada. E o unico modo que roda sem admin.
    [switch]$DryRun,
    # So na simulacao: perfil da maquina vindo de um arquivo (testes e demonstracao).
    [string]$MachineFile
)

$selectedOptions = $Options -split ','

# Write-Host, quando capturado via pipe redirecionado por um processo externo,
# tem encoding imprevisivel neste PowerShell 5.1 (confirmado: corrompe acentos
# mesmo com BOM no arquivo fonte e $OutputEncoding configurado). A escrita direta
# em arquivo via .NET com UTF8Encoding explicito e 100% confiavel - testado e
# confirmado byte a byte. server.js agora le este arquivo via polling.
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
# Reseta o arquivo de log no inicio desta execucao
[System.IO.File]::WriteAllText($LogFile, "", $utf8NoBom)

# Travas de entrada, antes de carregar ou tocar qualquer coisa. Aplicar e
# desfazer exigem admin (era o "#Requires -RunAsAdministrator"; saiu para a
# simulacao poder rodar sem elevacao). Falha ao conferir = nao elevado.
$isElevated = $false
try {
    $isElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}
if (-not $DryRun -and -not $isElevated) { [System.IO.File]::AppendAllText($LogFile, "[ERROR:Aplicar e desfazer exigem o FrameForge aberto como Administrador. Sem isso so a simulacao funciona.]`n", $utf8NoBom); exit 1 }
if ($DryRun -and $Undo) { [System.IO.File]::AppendAllText($LogFile, "[ERROR:A simulacao nao desfaz nada: -DryRun e -Undo nao combinam.]`n", $utf8NoBom); exit 1 }
if ($MachineFile -and -not $DryRun) { [System.IO.File]::AppendAllText($LogFile, "[ERROR:-MachineFile so vale na simulacao (-DryRun).]`n", $utf8NoBom); exit 1 }

# Diario de mudancas (Set-*Tracked, Undo-Journal) e regras por perfil da maquina.
. (Join-Path $PSScriptRoot 'lib\journal.ps1')
. (Join-Path $PSScriptRoot 'lib\rules.ps1')
if ($DryRun) { Enable-JournalDryRun }

function Send-Progress {
    param($Percent)
    [System.IO.File]::AppendAllText($LogFile, "[PROGRESS:$Percent]`n", $utf8NoBom)
}

function Send-Status {
    param($Message)
    [System.IO.File]::AppendAllText($LogFile, "[STATUS:$Message]`n", $utf8NoBom)
}

# Estado de um modulo: start, done ou skipped (pulado inteiro pelo perfil).
function Send-Module {
    param([string]$Id, [string]$State)
    [System.IO.File]::AppendAllText($LogFile, "[MODULE:${Id}:$State]`n", $utf8NoBom)
}

# Uma mudanca (feita, ou que seria feita na simulacao), em JSON de uma linha.
# O XML de tarefa e a lista de chaves criadas ficam de fora: a tela nao usa.
function Send-Item {
    param($e)
    $o = [ordered]@{ module = $e.module; type = $e.type; target = $e.target; before = $e.before; after = $e.after; reversible = $e.reversible; manual = $e.manual; failed = $e.failed }
    if ($e.failed) { $o.error = "$($e['error'])" }
    $json = (ConvertTo-Json -InputObject $o -Compress -Depth 4) -replace "[`r`n]", ' '
    [System.IO.File]::AppendAllText($LogFile, "[ITEM:$json]`n", $utf8NoBom)
}

# --- Modo desfazer: optimizer.ps1 -Undo [-Journal <arquivo>] [-Module <nome>] ---
# Restaura, em ordem inversa, o que o diario registrou. Sem -Journal desfaz
# TODAS as execucoes ainda nao desfeitas, da mais nova para a mais antiga (o
# que volta e o estado de antes da primeira). Nao cria ponto de restauracao
# nem aplica nada novo. Cada entrada e conferida contra a lista fechada de
# lib\journal.ps1; diario fora da pasta protegida e recusado.
if ($Undo) {
    try {
        if ($Journal) {
            if (-not (Test-Path -LiteralPath $Journal)) {
                Send-Status "Diario nao encontrado: nada a desfazer."
                Send-Progress 100
                exit 0
            }
            if ($Entry -ge 0) { Send-Status "Desfazendo o item $Entry do diario $(Split-Path $Journal -Leaf)..." }
            else { Send-Status "Desfazendo o diario $(Split-Path $Journal -Leaf)..." }
            $undoResult = Undo-Journal -Path $Journal -Module $Module -Index $Entry
            $undoResult.runs = 1
        } else {
            Send-Status "Desfazendo todas as execucoes ainda nao desfeitas..."
            $undoResult = Undo-AllJournals -Module $Module
        }
        foreach ($m in $undoResult.messages) { Send-Status $m }
        # Diarios de versoes antigas ficavam numa pasta que qualquer programa do
        # usuario pode alterar; por isso nao sao aplicados por um processo elevado.
        $legacyDir = Join-Path $env:LOCALAPPDATA 'FrameForge\journal'
        $legacy = @(Get-ChildItem -LiteralPath $legacyDir -Filter '*.json' -File -ErrorAction SilentlyContinue)
        if ($legacy.Count -gt 0) {
            Send-Status "Aviso: $($legacy.Count) diario(s) de versao antiga em $legacyDir nao sao desfeitos automaticamente (pasta sem protecao). Use o ponto de restauracao 'FrameForge - Antes'."
        }
        if ($undoResult.runs -eq 0) {
            Send-Status "Nenhuma mudanca pendente no diario: nada a desfazer."
        } else {
            Send-Status "Desfazer concluido: $($undoResult.runs) execucao(oes) revertida(s), $($undoResult.restored) item(ns) restaurado(s), $($undoResult.failed) falha(s), $($undoResult.refused) recusado(s), $($undoResult.manual) sem desfazer automatico."
        }
        Send-Progress 100
        exit 0
    } catch {
        [System.IO.File]::AppendAllText($LogFile, "[ERROR:$($_.Exception.Message)]`n", $utf8NoBom)
        exit 1
    }
}

# --- Perfil da maquina: ler antes de mexer ---
# O detector e somente leitura. Se falhar, $machine fica nulo e todas as regras
# caem no lado seguro (pulam o item).
$machine = $null
try {
    if ($MachineFile) { $machine = & (Join-Path $PSScriptRoot 'hardware-detect.ps1') -FromFile $MachineFile | ConvertFrom-Json }
    else { $machine = & (Join-Path $PSScriptRoot 'hardware-detect.ps1') | ConvertFrom-Json }
} catch {}
$rules = Get-MachineRules $machine
$script:skipCount = 0
$script:moduleSkipped = $false

# Devolve $true (e avisa o motivo) quando a regra da maquina manda pular.
function Test-Skip {
    param([string]$Mod, [string]$Item = '*')
    $hit = $rules.skips | Where-Object { $_.module -eq $Mod -and $_.item -eq $Item } | Select-Object -First 1
    if ($hit) {
        Send-Status "Pulado: $($hit.label) - $($hit.reason)"
        $script:skipCount++
        if ($Item -eq '*') { $script:moduleSkipped = $true }
        return $true
    }
    return $false
}

try {
    if (-not $DryRun) {
        Send-Status "Criando ponto de restauração..."
        # Rede extra, nao o unico desfazer: o diario abaixo desfaz item a item.
        # Checkpoint-Computer pode travar indefinidamente (VSS lento/ocupado em alguns
        # discos). Roda em Job com timeout: se nao terminar em 20s, segue a otimizacao
        # mesmo assim em vez de travar o processo inteiro por causa do restore point.
        Enable-ComputerRestore -Drive "C:\" -ErrorAction SilentlyContinue
        $restoreJob = Start-Job -ScriptBlock {
            Checkpoint-Computer -Description "FrameForge - Antes" -RestorePointType "MODIFY_SETTINGS" -ErrorAction SilentlyContinue
        }
        $restoreDone = Wait-Job $restoreJob -Timeout 20
        if (-not $restoreDone) {
            Send-Status "Ponto de restauracao esta demorando, continuando sem esperar..."
            Stop-Job $restoreJob -ErrorAction SilentlyContinue
        }
        Remove-Job $restoreJob -Force -ErrorAction SilentlyContinue
    } else {
        Send-Status "Simulacao: nenhum ponto de restauracao e criado e nada e alterado."
    }

    if (-not $machine) {
        Send-Status "Aviso: nao foi possivel ler o perfil da maquina; itens que dependem dele serao pulados."
    }
    foreach ($n in $rules.notices) { Send-Status "Aviso: $n" }

    $total = $selectedOptions.Count
    $current = 0

    foreach ($option in $selectedOptions) {
        $current++
        $percent = [int](($current / $total) * 100)
        Set-JournalModule $option
        $script:moduleSkipped = $false
        $firstEntry = $script:FFJournalEntries.Count
        Send-Module $option 'start'

        switch ($option) {
            'power' {
                Send-Status "[$current/$total] Configurando Plano de Energia..."
                if (-not (Test-Skip 'power')) {
                    # Alto desempenho (plano padrao do Windows). Nada de travar a
                    # CPU fora do estado ocioso nem de manter todos os nucleos
                    # acordados: so gera calor constante, sem ganho em edicao.
                    # Os ajustes so entram se a troca de plano deu certo: assim
                    # eles valem para o Alto desempenho e nunca para o plano que
                    # o usuario (ou o fabricante) estava usando.
                    if (-not (Set-PowerSchemeTracked)) {
                        Send-Status "Pulado: plano Alto desempenho - indisponivel nesta maquina; plano atual mantido e nenhum ajuste de energia alterado."
                    } elseif (-not (Test-Skip 'power' 'settings')) {
                        # So indices AC (na tomada): na bateria o notebook continua
                        # apagando a tela e suspendendo normalmente.
                        $acSettings = @(
                            @('VIDEOIDLE', 0),
                            @('DISKIDLE', 0),
                            @('STANDBYIDLE', 0),
                            @('PROCTHROTTLEMAX', 100)
                        )
                        foreach ($s in $acSettings) {
                            if (-not (Set-PowerTracked -Name $s[0] -Ac $s[1])) {
                                Send-Status "Pulado: ajuste de energia $($s[0]) - valor anterior ilegivel ou recusado, nao alterado."
                            }
                        }
                        if (-not $DryRun) { powercfg /setactive $script:FFHighPerfScheme 2>&1 | Out-Null }
                    }
                }
            }

            'hibernation' {
                Send-Status "[$current/$total] Desabilitando Hibernação..."
                if (-not (Test-Skip 'hibernation')) {
                    Set-HibernateTracked $false
                }
            }

            'registry' {
                Send-Status "[$current/$total] Aplicando Otimizações de Registro..."
                if (-not (Test-Skip 'registry' 'VisualFXSetting')) {
                    Send-Status "Aviso: efeitos visuais ajustados para melhor desempenho (VisualFXSetting=2); o desfazer restaura o valor anterior."
                    Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" -Name "VisualFXSetting" -Value 2
                }
                Set-RegTracked -Path "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -Name "Win32PrioritySeparation" -Value 38
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" -Name "SystemResponsiveness" -Value 0
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" -Name "NetworkThrottlingIndex" -Value 0xffffffff -Type DWord
                Set-RegTracked -Path "HKCU:\Control Panel\Desktop" -Name "MenuShowDelay" -Value "0"
                Set-RegTracked -Path "HKCU:\Control Panel\Desktop" -Name "AutoEndTasks" -Value "1"
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Serialize" -Name "StartupDelayInMSec" -Value 0
            }

            'hags' {
                # Opcao explicita, desmarcada por padrao na interface: nunca entra
                # em preset nem em "Selecionar Tudo".
                Send-Status "[$current/$total] Agendamento de GPU por hardware (HAGS)..."
                Send-Status "Aviso: HAGS ligado a pedido; muda como a VRAM e gerenciada e so vale apos reiniciar. Se o editor piorar, use o desfazer."
                Set-RegTracked -Path "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "HwSchMode" -Value 2 -Type DWord
            }

            'services' {
                Send-Status "[$current/$total] Desabilitando Serviços Desnecessários..."
                $isSSD = $false
                try {
                    $diskNum = (Get-Partition -DriveLetter C -ErrorAction SilentlyContinue).DiskNumber
                    if ($null -ne $diskNum) {
                        $media = (Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq $diskNum }).MediaType
                        if ($media -eq 'SSD') { $isSSD = $true }
                    }
                } catch {}

                # O servico de relatorio de erros do Windows nunca entra nesta
                # lista: sem ele some o diagnostico de travamentos.
                $services = @('DiagTrack','dmwappushservice','XblAuthManager','XblGameSave','XboxNetApiSvc','MapsBroker','Fax','RetailDemo','RemoteRegistry','WalletService')
                if (-not (Test-Skip 'services' 'WSearch')) { $services += 'WSearch' }
                if ($isSSD) { $services += 'SysMain' }
                foreach ($svc in $services) {
                    Set-ServiceTracked -Name $svc -StartupType Disabled -Stop
                }
            }

            'telemetry' {
                Send-Status "[$current/$total] Reduzindo Telemetria e Rastreamento..."
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" -Name "AllowTelemetry" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo" -Name "Enabled" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy" -Name "TailoredExperiencesWithDiagnosticDataEnabled" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "BingSearchEnabled" -Value 0
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "CortanaConsent" -Value 0

                # A lista de tarefas e a mesma que o desfazer aceita (lib\journal.ps1).
                $tasks = $script:FFTelemetryTasks
                foreach ($t in $tasks) {
                    $name = Split-Path $t -Leaf
                    $path = Split-Path $t -Parent
                    Disable-TaskTracked -TaskPath "$path\" -TaskName $name
                }
            }

            'win11bloat' {
                Send-Status "[$current/$total] Desligando Widgets, Copilot, sugestões e Game DVR..."
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" -Name "AllowNewsAndInterests" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot" -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -CreateKey
                $cdm = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
                Set-RegTracked -Path $cdm -Name "SubscribedContent-338388Enabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path $cdm -Name "SubscribedContent-338389Enabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path $cdm -Name "SystemPaneSuggestionsEnabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path $cdm -Name "SilentInstalledAppsEnabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path $cdm -Name "SoftLandingEnabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 0 -Type DWord -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Value 0 -Type DWord -CreateKey
            }

            'gaming' {
                Send-Status "[$current/$total] Aplicando otimizações reversíveis para jogos..."
                Set-RegTracked -Path "HKCU:\Software\Microsoft\GameBar" -Name "AutoGameModeEnabled" -Value 1 -Type DWord -CreateKey
                $gamesKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"
                Set-RegTracked -Path $gamesKey -Name "GPU Priority" -Value 8 -Type DWord -CreateKey
                Set-RegTracked -Path $gamesKey -Name "Priority" -Value 6 -Type DWord -CreateKey
                Set-RegTracked -Path $gamesKey -Name "Scheduling Category" -Value "High" -Type String -CreateKey
                Set-RegTracked -Path $gamesKey -Name "SFIO Priority" -Value "High" -Type String -CreateKey
            }

            'dev' {
                Send-Status "[$current/$total] Configurando ambiente de desenvolvimento (LongPaths + Modo Dev)..."
                Set-RegTracked -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -Name "LongPathsEnabled" -Value 1 -Type DWord -CreateKey
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" -Name "AllowDevelopmentWithoutDevLicense" -Value 1 -Type DWord -CreateKey
            }

            'network' {
                Send-Status "[$current/$total] Otimizando Rede..."
                Add-JournalNote -Target 'netsh int tcp set global' -Manual 'Para voltar ao padrao do Windows: netsh int tcp set global autotuninglevel=normal congestionprovider=default ecncapability=default rss=enabled'
                if (-not $DryRun) {
                    netsh int tcp set global autotuninglevel=normal 2>&1 | Out-Null
                    netsh int tcp set global chimney=enabled 2>&1 | Out-Null
                    netsh int tcp set global congestionprovider=ctcp 2>&1 | Out-Null
                    netsh int tcp set global rss=enabled 2>&1 | Out-Null
                    netsh int tcp set global ecncapability=enabled 2>&1 | Out-Null
                }
                Set-RegTracked -Path "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" -Name "TcpAckFrequency" -Value 1
            }

            'temp' {
                Send-Status "[$current/$total] Limpando Arquivos Temporários..."
                Add-JournalNote -Target 'Arquivos temporarios' -Manual 'Arquivos apagados nao voltam.'
                if (-not $DryRun) {
                    Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
                    Remove-Item -Path "C:\Windows\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            'diskcleanup' {
                Send-Status "[$current/$total] Limpando Disco (WinSxS, Update cache, Lixeira)..."
                Add-JournalNote -Target 'Lixeira, cache do Windows Update, logs CBS e WinSxS (DISM)' -Manual 'Arquivos apagados nao voltam; o Windows Update baixa de novo o que precisar.'
                if (-not $DryRun) { Clear-RecycleBin -Force -ErrorAction SilentlyContinue }
                # O Windows Update so e parado para liberar o cache e volta ao
                # estado em que estava: se estava parado, termina parado. A
                # parada vai no diario para o caso de a execucao morrer no meio.
                $wuBefore = Stop-ServiceTracked -Name wuauserv
                if (-not $DryRun) {
                    Remove-Item -Path "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
                    if ($wuBefore -eq 'Running') { Start-Service -Name wuauserv -ErrorAction SilentlyContinue }
                    Remove-Item -Path "$env:SystemRoot\Logs\CBS\*" -Recurse -Force -ErrorAction SilentlyContinue
                    Start-Process -FilePath "Dism.exe" -ArgumentList "/online","/Cleanup-Image","/StartComponentCleanup","/Quiet" -Wait -NoNewWindow -ErrorAction SilentlyContinue
                }
            }

            'ssdopt' {
                Send-Status "[$current/$total] Otimizando armazenamento (SSD/HDD)..."
                try {
                    $diskNum = (Get-Partition -DriveLetter C -ErrorAction SilentlyContinue).DiskNumber
                    $media = (Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq $diskNum }).MediaType
                    if ($media -eq 'SSD') {
                        Add-JournalNote -Target 'TRIM em C: e fsutil DisableLastAccess=1' -Manual 'TRIM nao tem o que desfazer. Para voltar o ultimo acesso ao padrao: fsutil behavior set DisableLastAccess 2'
                        if (-not $DryRun) {
                            Optimize-Volume -DriveLetter C -ReTrim -ErrorAction SilentlyContinue
                            fsutil behavior set DisableLastAccess 1 2>&1 | Out-Null
                        }
                    } else {
                        Add-JournalNote -Target 'Desfragmentacao de C:' -Manual 'Desfragmentacao nao tem o que desfazer.'
                        if (-not $DryRun) { Optimize-Volume -DriveLetter C -Defrag -ErrorAction SilentlyContinue }
                    }
                } catch {
                    Send-Status "Nao foi possivel detectar o tipo de disco, pulando otimizacao de armazenamento."
                }
            }

            'pagefile' {
                Send-Status "[$current/$total] Verificando Memória Virtual (PageFile)..."
                # Nunca fixa tamanho: tamanho fixo abaixa o limite de commit e e a
                # causa classica de "memoria virtual esgotada". O modulo so garante
                # que o Windows gerencia o arquivo; se ja gerencia, nao faz nada.
                if (-not (Test-Skip 'pagefile')) {
                    # Usa CIM (API moderna), nao WMI legado: Get-WmiObject/Set-WmiInstance
                    # falham silenciosamente neste tipo de sistema (confirmado em teste real).
                    try {
                        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
                        if ($cs.AutomaticManagedPagefile) {
                            Send-Status "PageFile ja e gerenciado pelo sistema: nada a fazer."
                        } else {
                            $old = (@(Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue) | ForEach-Object { "$($_.Name) $($_.InitialSize)-$($_.MaximumSize) MB" }) -join '; '
                            Add-JournalNote -Target 'PageFile gerenciado pelo sistema' -Manual "Antes era tamanho fixo ($old). Para voltar: Propriedades do Sistema > Avancado > Desempenho > Memoria virtual."
                            if (-not $DryRun) {
                                Set-CimInstance -InputObject $cs -Property @{AutomaticManagedPagefile = $true} -ErrorAction Stop
                                Send-Status "PageFile voltou a ser gerenciado pelo sistema (antes: $old). Vale apos reiniciar."
                            }
                        }
                    } catch {
                        Send-Status "Erro ao configurar PageFile: $_"
                    }
                }
            }

            'defender' {
                Send-Status "[$current/$total] Configurando Defender..."
                Add-JournalNote -Target 'Exclusoes do Defender (CapCut, OBS)' -Manual 'Para remover: Remove-MpPreference -ExclusionPath "C:\Program Files\CapCut","C:\Program Files\obs-studio" -ExclusionProcess "CapCut.exe","obs64.exe"'
                # Add-MpPreference pode ter "cold start" lento (observado em teste real:
                # > 100s na primeira chamada apos boot, quando o MpCmdRun ainda nao esta
                # totalmente pronto). Roda em Job com timeout para nao travar o restante
                # da otimizacao caso o servico de Defender esteja ocupado/lento.
                if (-not $DryRun) {
                    $defenderJob = Start-Job -ScriptBlock {
                        Add-MpPreference -ExclusionPath "C:\Program Files\CapCut" -ErrorAction SilentlyContinue
                        Add-MpPreference -ExclusionPath "C:\Program Files\obs-studio" -ErrorAction SilentlyContinue
                        Add-MpPreference -ExclusionProcess "CapCut.exe" -ErrorAction SilentlyContinue
                        Add-MpPreference -ExclusionProcess "obs64.exe" -ErrorAction SilentlyContinue
                    }
                    $defenderDone = Wait-Job $defenderJob -Timeout 25
                    if (-not $defenderDone) {
                        Send-Status "Defender esta demorando, continuando sem esperar..."
                        Stop-Job $defenderJob -ErrorAction SilentlyContinue
                    }
                    Remove-Job $defenderJob -Force -ErrorAction SilentlyContinue
                }
            }

            'updates' {
                Send-Status "[$current/$total] Configurando Windows Update..."
                Set-ServiceTracked -Name "wuauserv" -StartupType Manual -Stop
            }

            'video' {
                Send-Status "[$current/$total] Otimizando para Vídeo..."
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Pro Audio" -Name "GPU Priority" -Value 8 -CreateKey
                Set-RegTracked -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Pro Audio" -Name "Priority" -Value 1 -CreateKey
            }

            'background' {
                Send-Status "[$current/$total] Desabilitando Apps em Background..."
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" -Name "GlobalUserDisabled" -Value 1
            }

            'startup' {
                Send-Status "[$current/$total] Desabilitando itens de inicialização pesados..."
                # Mesma lista de nomes que o desfazer aceita (lib\journal.ps1).
                $heavyStartup = $script:FFStartupNames
                try {
                    $items = Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue
                    foreach ($item in $items) {
                        foreach ($h in $heavyStartup) {
                            # Itens da pasta Inicializar (Location sem "HK") nao sao
                            # valores de registro e ficam como estao.
                            if ($item.Name -like "*$h*" -and $item.Location -match '^HK') {
                                # O comando removido fica no diario: o desfazer recria
                                # o valor exatamente como era.
                                try {
                                    Remove-RegTracked -Path "Registry::$($item.Location)" -Name $item.Name
                                } catch {
                                    Send-Status "Pulado: item de inicializacao $($item.Name) - $($_.Exception.Message)"
                                }
                                break
                            }
                        }
                    }
                } catch {}
            }

            'boot' {
                Send-Status "[$current/$total] Otimizando Boot..."
                Add-JournalNote -Target 'bcdedit timeout=3 e bootux=disabled' -Manual 'Para voltar ao padrao: bcdedit /timeout 30 e bcdedit /deletevalue bootux'
                if (-not $DryRun) {
                    bcdedit /timeout 3 2>&1 | Out-Null
                    bcdedit /set bootux disabled 2>&1 | Out-Null
                }
            }

            'priority' {
                Send-Status "[$current/$total] Configurando Prioridade Automática..."
                if (-not (Test-Skip 'priority')) {
                    $script = @'
$capcut = Get-Process -Name "CapCut" -ErrorAction SilentlyContinue
if ($capcut) { $capcut.PriorityClass = "High" }
$obs = Get-Process -Name "obs64" -ErrorAction SilentlyContinue
if ($obs) { $obs.PriorityClass = "High" }
'@
                    $scriptPath = "$env:APPDATA\VideoAppsPriority.ps1"
                    Add-JournalNote -Target "Arquivo $scriptPath" -Manual 'Pode ser apagado depois que a tarefa VideoAppsOptimizer for removida.'
                    if (-not $DryRun) { $script | Out-File -FilePath $scriptPath -Force }

                    # A tarefa roda como o proprio usuario, sem elevacao: subir a
                    # prioridade de um processo do mesmo usuario nao exige mais
                    # que isso. Antes rodava como SYSTEM executando um script em
                    # %APPDATA%, que o usuario comum pode reescrever (= qualquer
                    # programa do usuario virava SYSTEM em ate 5 minutos).
                    # ponytail: sessao interativa pode piscar uma janela a cada
                    # execucao; se incomodar, trocar por um executavel sem console.
                    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
                    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptPath`""
                    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration ([TimeSpan]::MaxValue)
                    $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
                    if (-not (Register-TaskTracked -TaskName "VideoAppsOptimizer" -Action $action -Trigger $trigger -Principal $principal)) {
                        Send-Status "Pulado: tarefa de prioridade - nao foi possivel ler ou guardar a tarefa existente, ou o registro falhou; nada foi sobrescrito."
                    }
                }
            }

            'gpu' {
                Send-Status "[$current/$total] Otimizando GPU..."
                try {
                    $gpus = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue
                    foreach ($g in $gpus) {
                        if ($g.Name -match 'NVIDIA') {
                            Set-RegTracked -Path "HKCU:\Software\NVIDIA Corporation\Global\NVTweak\Devices\D3D" -Name "PerfLevelSrc" -Value 8738
                        }
                        elseif ($g.Name -match 'AMD|Radeon') {
                            Set-RegTracked -Path "HKLM:\SOFTWARE\AMD\CN" -Name "PP_GPUPowerPlay" -Value 1 -CreateKey
                        }
                        elseif ($g.Name -match 'Intel') {
                            # Intel nao expoe tweak de registro publico/estavel.
                        }
                    }
                } catch {}
            }

            'win11ai' {
                Send-Status "[$current/$total] Desativando Windows Recall e drivers automáticos do Windows Update..."
                if (-not (Test-Skip 'win11ai' '*')) {
                    Set-RegTracked -Path "HKCU:\Software\Policies\Microsoft\Windows\WindowsAI" -Name "DisableAIDataAnalysis" -Value 1 -CreateKey
                    Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" -Name "DisableAIDataAnalysis" -Value 1 -CreateKey
                    Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate" -Name "ExcludeWUDriversInQualityUpdate" -Value 1 -CreateKey
                }
            }

            'privacydeep' {
                Send-Status "[$current/$total] Aplicando privacidade profunda (Win 7 / 10 / 11)..."
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "EnableActivityFeed" -Value 0 -CreateKey
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "PublishUserActivities" -Value 0 -CreateKey
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "UploadUserActivities" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackProgs" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\InputPersonalization" -Name "RestrictImplicitInkCollection" -Value 1 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\InputPersonalization" -Name "RestrictImplicitTextCollection" -Value 1 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Siuf\Rules" -Name "NumberOfSIUFInPeriod" -Value 0 -CreateKey
            }

            'explorer' {
                Send-Status "[$current/$total] Ajustando Explorer e interface produtiva..."
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "HideFileExt" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Hidden" -Value 1 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "LaunchTo" -Value 1 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Policies\Microsoft\Windows\Explorer" -Name "DisableSearchBoxSuggestions" -Value 1 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarDa" -Value 0 -CreateKey
                Set-RegTracked -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ShowTaskViewButton" -Value 0 -CreateKey
            }

            'networkpro' {
                Send-Status "[$current/$total] Otimizando QoS, Delivery Optimization e cache DNS..."
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched" -Name "NonBestEffortLimit" -Value 0 -CreateKey
                Set-RegTracked -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization" -Name "DODownloadMode" -Value 0 -CreateKey
                Set-RegTracked -Path "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters" -Name "MaxCacheTtl" -Value 86400 -CreateKey
            }

            'inputlag' {
                Send-Status "[$current/$total] Configurando mouse 1:1 e desativando popups de acessibilidade..."
                Set-RegTracked -Path "HKCU:\Control Panel\Mouse" -Name "MouseSpeed" -Value "0" -Type String
                Set-RegTracked -Path "HKCU:\Control Panel\Mouse" -Name "MouseThreshold1" -Value "0" -Type String
                Set-RegTracked -Path "HKCU:\Control Panel\Mouse" -Name "MouseThreshold2" -Value "0" -Type String
                Set-RegTracked -Path "HKCU:\Control Panel\Accessibility\StickyKeys" -Name "Flags" -Value "506" -Type String -CreateKey
                Set-RegTracked -Path "HKCU:\Control Panel\Accessibility\ToggleKeys" -Name "Flags" -Value "58" -Type String -CreateKey
                Set-RegTracked -Path "HKCU:\Control Panel\Accessibility\Keyboard Response" -Name "Flags" -Value "122" -Type String -CreateKey
            }
        }

        # O que este modulo mudou (ou mudaria), item a item, para a tela Execucao.
        for ($k = $firstEntry; $k -lt $script:FFJournalEntries.Count; $k++) { Send-Item $script:FFJournalEntries[$k] }
        if ($script:moduleSkipped) { Send-Module $option 'skipped' } else { Send-Module $option 'done' }
        Send-Progress $percent
        Start-Sleep -Milliseconds 100
    }

    # Resumo do diario: o que da para desfazer sozinho e o que nao da.
    $entries = @($script:FFJournalEntries)
    $manualEntries = @($entries | Where-Object { -not $_.reversible })
    foreach ($m in $manualEntries) { Send-Status "Sem desfazer automatico: $($m.target)" }
    $failedCount = @($entries | Where-Object { $_.failed }).Count
    $reversibleCount = @($entries | Where-Object { $_.reversible -and -not $_.failed }).Count
    if ($failedCount -gt 0) { Send-Status "Aviso: $failedCount mudanca(s) nao puderam ser aplicadas (detalhes no diario)." }
    if ($DryRun) {
        # Fim proprio: nada de "otimizacao completa" nem de pedir reinicio.
        Send-Status "Simulacao concluida: $reversibleCount mudanca(s) seriam feitas com desfazer automatico, $($manualEntries.Count) sem, $($script:skipCount) item(ns) pulado(s). Nada foi alterado nesta maquina."
        Send-Progress 100
        exit 0
    }
    if ($script:FFJournalPath) {
        Send-Status "Diario $(Split-Path $script:FFJournalPath -Leaf): $reversibleCount mudanca(s) com desfazer automatico, $($manualEntries.Count) sem, $($script:skipCount) item(ns) pulado(s)."
    } else {
        Send-Status "Nenhuma mudanca aplicada: tudo ja estava no alvo ou foi pulado ($($script:skipCount) item(ns) pulado(s))."
    }

    Send-Status "Otimização completa!"
    Send-Progress 100

} catch {
    [System.IO.File]::AppendAllText($LogFile, "[ERROR:$($_.Exception.Message)]`n", $utf8NoBom)
    exit 1
}
