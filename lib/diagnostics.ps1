# FrameForge - Leitura somente leitura de saude do Windows e de todos os discos
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File lib\diagnostics.ps1
# Nunca altera configuracoes, registro, servicos ou arquivos do sistema.

$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function To-IsoTime($dt) {
    if ($null -eq $dt) { return $null }
    try { return ([datetime]$dt).ToString('yyyy-MM-dd HH:mm') } catch { return $null }
}

function Get-EventSummary {
    param(
        [hashtable]$Filter,
        [int]$MaxEvents = 100
    )
    try {
        $ev = @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $MaxEvents -ErrorAction Stop)
        if ($ev.Count -eq 0) {
            return @{ count = 0; latest = $null; latestProvider = $null; latestMessage = $null }
        }
        $first = $ev[0]
        $msg = $null
        if ($first.Message) {
            $firstLine = ($first.Message -split "`r?`n")[0].Trim()
            if ($firstLine.Length -gt 180) { $firstLine = $firstLine.Substring(0, 180) + '...' }
            $msg = $firstLine
        }
        return @{
            count = $ev.Count
            latest = To-IsoTime $first.TimeCreated
            latestProvider = $first.ProviderName
            latestMessage = $msg
        }
    } catch {
        # Sem eventos correspondentes retorna 0; erro de permissao/servico retorna null
        if ($_.FullyQualifiedErrorId -like '*NoMatchingEventsFound*' -or $_.Exception.Message -like '*No events were found*' -or $_.Exception.Message -like '*Nenhum evento*') {
            return @{ count = 0; latest = $null; latestProvider = $null; latestMessage = $null }
        }
        return @{ count = $null; latest = $null; latestProvider = $null; latestMessage = $null }
    }
}

$since7d = (Get-Date).AddDays(-7)
$findings = New-Object System.Collections.Generic.List[object]

function Add-Finding {
    param([string]$Severity, [string]$Category, [string]$Title, [string]$Evidence, [string]$NextStep)
    $findings.Add([ordered]@{
        severity = $Severity
        category = $Category
        title = $Title
        evidence = $Evidence
        nextStep = $NextStep
    }) | Out-Null
}

# ------------------------------------------------------------------
# 1. Volumes fixos (C:, D:, E:, ...)
# ------------------------------------------------------------------
$volumes = @()
try {
    $logicalDisks = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType = 3' -ErrorAction Stop | Sort-Object DeviceID)
    foreach ($d in $logicalDisks) {
        if (-not $d.Size -or $d.Size -le 0) { continue }
        $totalGB = [math]::Round($d.Size / 1GB, 1)
        $freeGB = [math]::Round($d.FreeSpace / 1GB, 1)
        $usedGB = [math]::Round(($d.Size - $d.FreeSpace) / 1GB, 1)
        $freePct = [math]::Round(($d.FreeSpace / $d.Size) * 100, 1)
        $usedPct = [math]::Round(100 - $freePct, 1)

        $status = 'ok'
        if ($freePct -lt 8 -or $freeGB -lt 10) {
            $status = 'critico'
            Add-Finding -Severity 'critico' -Category 'Disco' `
                -Title ("Pouco espaco livre em " + $d.DeviceID) `
                -Evidence ("Livre: $freeGB GB de $totalGB GB ($usedPct% em uso).") `
                -NextStep ("Libere pelo menos 20 GB em " + $d.DeviceID + " para evitar travamentos de paginacao, cache e atualizacoes.")
        } elseif ($freePct -lt 15 -or $freeGB -lt 20) {
            $status = 'atencao'
            Add-Finding -Severity 'atencao' -Category 'Disco' `
                -Title ("Espaco reduzido em " + $d.DeviceID) `
                -Evidence ("Livre: $freeGB GB de $totalGB GB ($usedPct% em uso).") `
                -NextStep ("Revise arquivos grandes ou caches em " + $d.DeviceID + " para manter folga acima de 15%.")
        }

        $volumes += [ordered]@{
            drive = $d.DeviceID
            label = if ($d.VolumeName) { $d.VolumeName } else { '' }
            filesystem = if ($d.FileSystem) { $d.FileSystem } else { '' }
            totalGB = $totalGB
            freeGB = $freeGB
            usedGB = $usedGB
            usedPercent = $usedPct
            status = $status
        }
    }
} catch { }

# ------------------------------------------------------------------
# 2. Discos fisicos + SMART (gracioso sem admin)
# ------------------------------------------------------------------
$smartMap = @{}
try {
    $smartRows = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop)
    foreach ($s in $smartRows) {
        if ($s.InstanceName) { $smartMap[$s.InstanceName.ToUpper()] = [bool]$s.PredictFailure }
    }
} catch { }

$physicalDisks = @()
try {
    $pDisks = @(Get-PhysicalDisk -ErrorAction Stop | Sort-Object DeviceId)
    foreach ($pd in $pDisks) {
        $sizeGB = if ($pd.Size) { [math]::Round($pd.Size / 1GB, 1) } else { $null }
        $health = if ($pd.HealthStatus) { [string]$pd.HealthStatus } else { $null }
        $opStatus = if ($pd.OperationalStatus) { ($pd.OperationalStatus -join ', ') } else { $null }
        $media = if ($pd.MediaType) { [string]$pd.MediaType } else { $null }
        $bus = if ($pd.BusType) { [string]$pd.BusType } else { $null }

        $smartFail = $null
        if ($smartMap.Count -gt 0) {
            $matched = $smartMap.Keys | Where-Object { $pd.SerialNumber -and $_ -like ('*' + $pd.SerialNumber.Trim().ToUpper() + '*') } | Select-Object -First 1
            if ($matched) { $smartFail = $smartMap[$matched] }
        }

        if ($health -and $health -ne 'Healthy') {
            $sev = if ($health -eq 'Unhealthy') { 'critico' } else { 'atencao' }
            Add-Finding -Severity $sev -Category 'Disco' `
                -Title ("Saude do disco fisico: " + $pd.FriendlyName) `
                -Evidence ("HealthStatus = $health, OperationalStatus = $opStatus.") `
                -NextStep 'Faca backup dos dados deste disco e verifique os atributos SMART detalhados antes de continuar usando para trabalho.'
        }
        if ($smartFail -eq $true) {
            Add-Finding -Severity 'critico' -Category 'Disco' `
                -Title ("SMART sinalizou previsao de falha: " + $pd.FriendlyName) `
                -Evidence 'MSStorageDriver_FailurePredictStatus retornou PredictFailure = true.' `
                -NextStep 'Copie imediatamente os arquivos importantes para outro disco e substitua a unidade.'
        }

        $physicalDisks += [ordered]@{
            name = [string]$pd.FriendlyName
            mediaType = $media
            busType = $bus
            sizeGB = $sizeGB
            healthStatus = $health
            operationalStatus = $opStatus
            smartPredictFailure = $smartFail
        }
    }
} catch {
    try {
        $wmiDisks = @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction Stop | Sort-Object Index)
        foreach ($wd in $wmiDisks) {
            $sizeGB = if ($wd.Size) { [math]::Round($wd.Size / 1GB, 1) } else { $null }
            $physicalDisks += [ordered]@{
                name = [string]$wd.Model
                mediaType = [string]$wd.MediaType
                busType = [string]$wd.InterfaceType
                sizeGB = $sizeGB
                healthStatus = [string]$wd.Status
                operationalStatus = $null
                smartPredictFailure = $null
            }
        }
    } catch { }
}

# ------------------------------------------------------------------
# 3. Logs de eventos do Windows (ultimos 7 dias, leitura limitada)
# ------------------------------------------------------------------
$kp41 = Get-EventSummary -Filter @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since7d } -MaxEvents 50
$bsod = Get-EventSummary -Filter @{ LogName = 'System'; Id = 1001; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; StartTime = $since7d } -MaxEvents 50
if ($bsod.count -eq 0) {
    $bsodBug = Get-EventSummary -Filter @{ LogName = 'System'; ProviderName = 'BugCheck'; Id = 1001; StartTime = $since7d } -MaxEvents 50
    if ($bsodBug.count -gt 0) { $bsod = $bsodBug }
}
$diskIo = Get-EventSummary -Filter @{ LogName = 'System'; ProviderName = @('disk', 'ntfs', 'stornvme', 'volsnap'); Id = @(7, 11, 51, 55, 153); StartTime = $since7d } -MaxEvents 100
$gpuTdr = Get-EventSummary -Filter @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $since7d } -MaxEvents 50
$whea = Get-EventSummary -Filter @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since7d } -MaxEvents 50

$crashingApps = @()
try {
    $appErrs = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since7d } -MaxEvents 120 -ErrorAction Stop)
    if ($appErrs.Count -gt 0) {
        $grouped = @{}
        foreach ($ae in $appErrs) {
            $appName = 'Desconhecido'
            if ($ae.Properties -and $ae.Properties.Count -gt 0 -and $ae.Properties[0].Value) {
                $appName = [string]$ae.Properties[0].Value
            }
            if (-not $grouped.ContainsKey($appName)) {
                $grouped[$appName] = @{ count = 0; latest = To-IsoTime $ae.TimeCreated }
            }
            $grouped[$appName].count++
        }
        $crashingApps = @($grouped.GetEnumerator() | Sort-Object { $_.Value.count } -Descending | Select-Object -First 5 | ForEach-Object {
            [ordered]@{
                app = $_.Key
                count = $_.Value.count
                latest = $_.Value.latest
            }
        })
    }
} catch { }

if ($kp41.count -gt 0) {
    $sev = if ($kp41.count -ge 2) { 'critico' } else { 'atencao' }
    Add-Finding -Severity $sev -Category 'Estabilidade' `
        -Title 'Reinicios inesperados (Kernel-Power 41)' `
        -Evidence ("$($kp41.count) ocorrencia(s) nos ultimos 7 dias. Mais recente: $($kp41.latest).") `
        -NextStep 'Verifique fonte de alimentacao, temperaturas sob carga, cabos e memoria RAM antes de aplicar ajustes de energia.'
}
if ($bsod.count -gt 0) {
    Add-Finding -Severity 'critico' -Category 'Estabilidade' `
        -Title 'Telas azuis registradas (BugCheck 1001)' `
        -Evidence ("$($bsod.count) tela(s) azul(is) nos ultimos 7 dias. Mais recente: $($bsod.latest).") `
        -NextStep 'Inspecione C:\Windows\Minidump para identificar o driver responsavel e atualize BIOS/chipset/GPU.'
}
if ($diskIo.count -gt 0) {
    Add-Finding -Severity 'critico' -Category 'Disco' `
        -Title 'Erros de leitura ou escrita em disco (Event Log)' `
        -Evidence ("$($diskIo.count) evento(s) de disk/ntfs/stornvme/volsnap em 7 dias. Ultimo ($($diskIo.latestProvider)): $($diskIo.latest).") `
        -NextStep 'Faca backup dos dados, confira cabo SATA/slot M.2 e rode chkdsk /scan no volume afetado.'
}
if ($gpuTdr.count -gt 0) {
    $sev = if ($gpuTdr.count -ge 2) { 'critico' } else { 'atencao' }
    Add-Finding -Severity $sev -Category 'Video' `
        -Title 'Driver de video reiniciou (Display TDR 4101)' `
        -Evidence ("$($gpuTdr.count) reinicio(s) do driver de video em 7 dias. Mais recente: $($gpuTdr.latest).") `
        -NextStep 'Atualize ou reinstale de forma limpa o driver da GPU e monitore temperatura e clocks em carga.'
}
if ($whea.count -gt 0) {
    Add-Finding -Severity 'critico' -Category 'Hardware' `
        -Title 'Erros de hardware relatados (WHEA-Logger)' `
        -Evidence ("$($whea.count) evento(s) WHEA nos ultimos 7 dias. Mais recente: $($whea.latest).") `
        -NextStep 'Remova overclock/undervolt, teste a memoria RAM e atualize BIOS e drivers de chipset.'
}
if ($crashingApps.Count -gt 0 -and $crashingApps[0].count -ge 3) {
    $topApp = $crashingApps[0]
    Add-Finding -Severity 'atencao' -Category 'Aplicativos' `
        -Title ("Fechamentos recorrentes em " + $topApp.app) `
        -Evidence ("$($topApp.count) erro(s) Event ID 1000 nos ultimos 7 dias. Mais recente: $($topApp.latest).") `
        -NextStep ("Atualize ou repare " + $topApp.app + " e verifique plugins ou drivers de video associados.")
}

# ------------------------------------------------------------------
# 4. Dispositivos e drivers com erro (ConfigManagerErrorCode != 0)
# ------------------------------------------------------------------
$brokenDevices = @()
try {
    $pnp = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -ErrorAction Stop | Select-Object -First 20)
    foreach ($dev in $pnp) {
        $brokenDevices += [ordered]@{
            name = if ($dev.Name) { [string]$dev.Name } else { [string]$dev.DeviceID }
            errorCode = [int]$dev.ConfigManagerErrorCode
            status = if ($dev.Status) { [string]$dev.Status } else { '' }
        }
    }
    if ($brokenDevices.Count -gt 0) {
        $names = ($brokenDevices | Select-Object -First 3 | ForEach-Object { "$($_.name) (codigo $($_.errorCode))" }) -join '; '
        Add-Finding -Severity 'atencao' -Category 'Drivers' `
            -Title ("$($brokenDevices.Count) dispositivo(s) com erro de driver") `
            -Evidence $names `
            -NextStep 'Abra o Gerenciador de Dispositivos e reinstale ou atualize o driver dos itens listados.'
    }
} catch { }

# ------------------------------------------------------------------
# 5. Saude geral do sistema
# ------------------------------------------------------------------
$osCaption = $null; $osBuild = $null; $osArch = $null
$uptimeHours = $null; $uptimeDays = $null
$ramTotalGB = $null; $ramFreeGB = $null; $ramUsedPct = $null
try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $osCaption = [string]$os.Caption
    $osBuild = [string]$os.BuildNumber
    $osArch = [string]$os.OSArchitecture
    if ($os.LastBootUpTime) {
        $span = (Get-Date) - ([datetime]$os.LastBootUpTime)
        $uptimeHours = [math]::Round($span.TotalHours, 1)
        $uptimeDays = [math]::Round($span.TotalDays, 1)
        if ($uptimeDays -gt 7) {
            Add-Finding -Severity 'atencao' -Category 'Sistema' `
                -Title 'Sistema ha mais de 7 dias sem reinicio completo' `
                -Evidence ("Tempo ligado medido: $uptimeDays dias ($uptimeHours h).") `
                -NextStep 'Use Iniciar -> Reiniciar (Desligar com Inicializacao Rapida nao limpa o kernel) para aplicar atualizacoes e liberar memoria.'
        }
    }
    if ($os.TotalVisibleMemorySize -gt 0) {
        $ramTotalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $ramFreeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $ramUsedPct = [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 0)
        if ($ramUsedPct -ge 90) {
            Add-Finding -Severity 'atencao' -Category 'Memoria' `
                -Title 'Uso de memoria RAM acima de 90%' `
                -Evidence ("RAM em uso: $ramUsedPct% (livre: $ramFreeGB GB de $ramTotalGB GB).") `
                -NextStep 'Feche programas pesados em segundo plano ou avalie expansao de memoria para projetos grandes.'
        }
    }
} catch { }

$pendingReboot = $false
try {
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pendingReboot = $true }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pendingReboot = $true }
    $pfr = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction SilentlyContinue
    if ($pfr -and $pfr.PendingFileRenameOperations -and $pfr.PendingFileRenameOperations.Count -gt 0) { $pendingReboot = $true }
} catch { }

if ($pendingReboot) {
    Add-Finding -Severity 'info' -Category 'Sistema' `
        -Title 'Reinicio pendente do Windows' `
        -Evidence 'Chaves de reinicio pendente (Windows Update/CBS/Session Manager) estao presentes.' `
        -NextStep 'Reinicie o PC quando puder para concluir instalacoes pendentes.'
}

$pfAllocated = $null; $pfCurrent = $null
try {
    $pf = @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction Stop)
    if ($pf.Count -gt 0) {
        $pfAllocated = ($pf | Measure-Object -Property AllocatedBaseSize -Sum).Sum
        $pfCurrent = ($pf | Measure-Object -Property CurrentUsage -Sum).Sum
    }
} catch { }

$wuStatus = $null; $wuStart = $null
try {
    $wu = Get-CimInstance -ClassName Win32_Service -Filter "Name='wuauserv'" -ErrorAction Stop
    if ($wu) { $wuStatus = [string]$wu.State; $wuStart = [string]$wu.StartMode }
} catch { }

$defenderRealtime = $null
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    if ($null -ne $mp.RealTimeProtectionEnabled) { $defenderRealtime = [bool]$mp.RealTimeProtectionEnabled }
} catch { }

$startupCount = 0
foreach ($runPath in @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
)) {
    try {
        if (Test-Path $runPath) {
            $props = (Get-Item -Path $runPath -ErrorAction Stop).Property
            if ($props) { $startupCount += $props.Count }
        }
    } catch { }
}
if ($startupCount -ge 12) {
    Add-Finding -Severity 'info' -Category 'Inicializacao' `
        -Title 'Muitos programas configurados na inicializacao' `
        -Evidence ("$startupCount entradas encontradas nas chaves Run do registro.") `
        -NextStep 'Revise o modulo Inicializacao ou o Gerenciador de Tarefas para desativar programas que nao precisa no boot.'
}

# Ordena findings: critico -> atencao -> info
$sevRank = @{ 'critico' = 0; 'atencao' = 1; 'info' = 2 }
$sortedFindings = @($findings | Sort-Object { $sevRank[$_.severity] })

$result = [ordered]@{
    generatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    system = [ordered]@{
        computerName = $env:COMPUTERNAME
        osCaption = $osCaption
        osBuild = $osBuild
        osArch = $osArch
        uptimeHours = $uptimeHours
        uptimeDays = $uptimeDays
        pendingReboot = $pendingReboot
        ramTotalGB = $ramTotalGB
        ramFreeGB = $ramFreeGB
        ramUsedPercent = $ramUsedPct
        pagefileAllocatedMB = $pfAllocated
        pagefileCurrentMB = $pfCurrent
        windowsUpdateStatus = $wuStatus
        windowsUpdateStartType = $wuStart
        defenderRealtime = $defenderRealtime
        startupCount = $startupCount
    }
    volumes = $volumes
    physicalDisks = $physicalDisks
    events = [ordered]@{
        windowDays = 7
        kernelPower41 = $kp41
        bsod1001 = $bsod
        diskIoErrors = $diskIo
        gpuTdr4101 = $gpuTdr
        wheaErrors = $whea
        crashingApps = $crashingApps
    }
    brokenDevices = $brokenDevices
    findings = $sortedFindings
}

$result | ConvertTo-Json -Depth 6 -Compress
