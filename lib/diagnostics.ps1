# FrameForge - Leitura profunda somente leitura do Windows, configuracoes e todos os discos
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File lib\diagnostics.ps1
# Nunca altera configuracoes, registro, servicos ou arquivos do sistema.

$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Auxiliar somente leitura em C# para medir pastas rapido sem travar em junctions/reparse points
if (-not ('FFDirScan' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;

public class FFDirScanResult {
    public long Bytes;
    public int Files;
    public bool Truncated;
}

public static class FFDirScan {
    public static FFDirScanResult Measure(string root, int maxMs, int maxFiles) {
        var res = new FFDirScanResult();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return res;
        var sw = Stopwatch.StartNew();
        var stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count > 0) {
            if (sw.ElapsedMilliseconds >= maxMs || res.Files >= maxFiles) {
                res.Truncated = true;
                break;
            }
            string dir = stack.Pop();
            try {
                var attr = File.GetAttributes(dir);
                if ((attr & FileAttributes.ReparsePoint) != 0) continue;
            } catch { continue; }
            try {
                foreach (var f in Directory.EnumerateFiles(dir)) {
                    try {
                        var fi = new FileInfo(f);
                        res.Bytes += fi.Length;
                        res.Files++;
                    } catch { }
                    if (res.Files >= maxFiles || sw.ElapsedMilliseconds >= maxMs) {
                        res.Truncated = true;
                        break;
                    }
                }
                if (res.Truncated) break;
                foreach (var sub in Directory.EnumerateDirectories(dir)) {
                    stack.Push(sub);
                }
            } catch { }
        }
        return res;
    }
}
"@ -Language CSharp -ErrorAction SilentlyContinue
}

function Measure-FolderSafe {
    param([string]$Path, [int]$MaxMs = 250, [int]$MaxFiles = 40000)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        return @{ exists = $false; bytes = 0L; sizeMB = 0.0; sizeGB = 0.0; truncated = $false }
    }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if (-not $item.PSIsContainer) {
            $b = [int64]$item.Length
            return @{
                exists = $true
                bytes = $b
                sizeMB = [math]::Round($b / 1MB, 1)
                sizeGB = [math]::Round($b / 1GB, 2)
                truncated = $false
            }
        }
        $r = [FFDirScan]::Measure($Path, $MaxMs, $MaxFiles)
        return @{
            exists = $true
            bytes = [int64]$r.Bytes
            sizeMB = [math]::Round($r.Bytes / 1MB, 1)
            sizeGB = [math]::Round($r.Bytes / 1GB, 2)
            truncated = [bool]$r.Truncated
        }
    } catch {
        return @{ exists = $false; bytes = 0L; sizeMB = 0.0; sizeGB = 0.0; truncated = $false }
    }
}

function To-IsoTime($dt) {
    if ($null -eq $dt) { return $null }
    try { return ([datetime]$dt).ToString('yyyy-MM-dd HH:mm') } catch { return $null }
}

function Get-RegVal {
    param([string]$Path, [string]$Name)
    try {
        $p = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
        return $p.$Name
    } catch { return $null }
}

function Get-EventSummary {
    param([hashtable]$Filter, [int]$MaxEvents = 100)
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
                -NextStep ("Libere pelo menos 20 GB em " + $d.DeviceID + " usando os modulos de limpeza ou removendo arquivos pesados listados abaixo.")
        } elseif ($freePct -lt 15 -or $freeGB -lt 20) {
            $status = 'atencao'
            Add-Finding -Severity 'atencao' -Category 'Disco' `
                -Title ("Espaco reduzido em " + $d.DeviceID) `
                -Evidence ("Livre: $freeGB GB de $totalGB GB ($usedPct% em uso).") `
                -NextStep ("Revise caches e pastas pesadas em " + $d.DeviceID + " para manter folga acima de 15%.")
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
        if ($smartMap.Count -gt 0 -and $pd.SerialNumber) {
            $matched = $smartMap.Keys | Where-Object { $_ -like ('*' + $pd.SerialNumber.Trim().ToUpper() + '*') } | Select-Object -First 1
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
# 3. Auditoria de armazenamento (caches recuperaveis + pastas pesadas)
# ------------------------------------------------------------------
$localApp = $env:LOCALAPPDATA
$roamingApp = $env:APPDATA
$userProf = $env:USERPROFILE

$cacheTargets = @(
    @{ id = 'user_temp'; label = 'Temporarios do usuario (%TEMP%)'; path = $env:TEMP; reclaimable = $true; kind = 'cache' },
    @{ id = 'win_temp'; label = 'Temporarios do Windows (C:\Windows\Temp)'; path = 'C:\Windows\Temp'; reclaimable = $true; kind = 'cache' },
    @{ id = 'wu_download'; label = 'Cache do Windows Update'; path = 'C:\Windows\SoftwareDistribution\Download'; reclaimable = $true; kind = 'cache' },
    @{ id = 'minidump'; label = 'Dumps de tela azul (Minidump)'; path = 'C:\Windows\Minidump'; reclaimable = $true; kind = 'cache' },
    @{ id = 'memory_dmp'; label = 'Dump completo de memoria (MEMORY.DMP)'; path = 'C:\Windows\MEMORY.DMP'; reclaimable = $true; kind = 'cache' },
    @{ id = 'wer_cache'; label = 'Relatorios de falha (Windows WER)'; path = 'C:\ProgramData\Microsoft\Windows\WER'; reclaimable = $true; kind = 'cache' },
    @{ id = 'nv_dxcache'; label = 'Cache de shaders NVIDIA (DXCache)'; path = (Join-Path $localApp 'NVIDIA\DXCache'); reclaimable = $true; kind = 'cache' },
    @{ id = 'nv_glcache'; label = 'Cache OpenGL NVIDIA (GLCache)'; path = (Join-Path $localApp 'NVIDIA\GLCache'); reclaimable = $true; kind = 'cache' },
    @{ id = 'chrome_cache'; label = 'Cache do Google Chrome'; path = (Join-Path $localApp 'Google\Chrome\User Data\Default\Cache\Cache_Data'); reclaimable = $true; kind = 'cache' },
    @{ id = 'edge_cache'; label = 'Cache do Microsoft Edge'; path = (Join-Path $localApp 'Microsoft\Edge\User Data\Default\Cache\Cache_Data'); reclaimable = $true; kind = 'cache' },
    @{ id = 'capcut_cache'; label = 'Cache do CapCut'; path = (Join-Path $localApp 'CapCut\User Data\Cache'); reclaimable = $true; kind = 'cache' },
    @{ id = 'davinci_cache'; label = 'Cache do DaVinci Resolve'; path = (Join-Path $roamingApp 'Blackmagic Design\DaVinci Resolve\Support\CacheClip'); reclaimable = $true; kind = 'cache' },
    @{ id = 'premiere_cache'; label = 'Media Cache do Adobe Premiere'; path = (Join-Path $roamingApp 'Adobe\Common\Media Cache Files'); reclaimable = $true; kind = 'cache' },
    @{ id = 'hiberfil'; label = 'Arquivo de hibernacao (C:\hiberfil.sys)'; path = 'C:\hiberfil.sys'; reclaimable = $false; kind = 'system' },
    @{ id = 'pagefile'; label = 'Arquivo de paginacao (C:\pagefile.sys)'; path = 'C:\pagefile.sys'; reclaimable = $false; kind = 'system' }
)

$cacheList = @()
$reclaimableBytes = 0L
$hiberGB = 0.0
foreach ($ct in $cacheTargets) {
    $m = Measure-FolderSafe -Path $ct.path -MaxMs 200 -MaxFiles 35000
    if ($m.exists -and $m.bytes -gt 0) {
        if ($ct.reclaimable) { $reclaimableBytes += $m.bytes }
        if ($ct.id -eq 'hiberfil') { $hiberGB = $m.sizeGB }
        $cacheList += [ordered]@{
            id = $ct.id
            label = $ct.label
            path = $ct.path
            sizeMB = $m.sizeMB
            sizeGB = $m.sizeGB
            truncated = $m.truncated
            reclaimable = $ct.reclaimable
            kind = $ct.kind
        }
    }
}
$cacheList = @($cacheList | Sort-Object { $_.sizeMB } -Descending)
$reclaimableGB = [math]::Round($reclaimableBytes / 1GB, 2)

if ($reclaimableGB -ge 2.0) {
    Add-Finding -Severity 'atencao' -Category 'Armazenamento' `
        -Title ("$reclaimableGB GB em caches recuperaveis medidos") `
        -Evidence 'Soma de TEMP, cache do Windows Update, WER, dumps e caches de navegador/shaders/editores.' `
        -NextStep 'Voce pode usar os modulos Arquivos temporarios e Limpeza profunda de disco no FrameForge (atencao: limpeza e Sem volta).'
}
if ($hiberGB -ge 4.0) {
    Add-Finding -Severity 'info' -Category 'Armazenamento' `
        -Title ("Arquivo de hibernacao ocupa $hiberGB GB (C:\hiberfil.sys)") `
        -Evidence ("Medido em C:\hiberfil.sys: $hiberGB GB.") `
        -NextStep 'Em desktops (que nao usam hibernacao), o modulo Hibernacao do FrameForge desliga esse arquivo de forma reversivel.'
}

# Pastas principais do usuario em C:
$userFolderNames = @('Downloads', 'Desktop', 'Documents', 'Videos', 'AppData\Local', 'AppData\Roaming')
$userFolders = @()
foreach ($uf in $userFolderNames) {
    $full = Join-Path $userProf $uf
    $m = Measure-FolderSafe -Path $full -MaxMs 250 -MaxFiles 40000
    if ($m.exists) {
        $userFolders += [ordered]@{
            name = $uf
            path = $full
            sizeGB = $m.sizeGB
            sizeMB = $m.sizeMB
            truncated = $m.truncated
        }
    }
}
$userFolders = @($userFolders | Sort-Object { $_.sizeMB } -Descending)

# Maiores pastas de 1o nivel em unidades secundarias (D:, E:, ...)
$skipDirs = @('System Volume Information', '$RECYCLE.BIN', 'Recovery', 'Config.Msi', 'WindowsApps', 'WpSystem', 'WUDownloadCache')
$driveTopFolders = @()
foreach ($vol in $volumes) {
    if ($vol.drive -eq 'C:') { continue }
    $root = $vol.drive + '\'
    $subList = @()
    try {
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop | Where-Object { $skipDirs -notcontains $_.Name } | Select-Object -First 15)
        foreach ($sd in $dirs) {
            $m = Measure-FolderSafe -Path $sd.FullName -MaxMs 140 -MaxFiles 25000
            if ($m.bytes -gt 0) {
                $subList += [ordered]@{
                    name = $sd.Name
                    sizeGB = $m.sizeGB
                    sizeMB = $m.sizeMB
                    truncated = $m.truncated
                }
            }
        }
    } catch { }
    $subList = @($subList | Sort-Object { $_.sizeMB } -Descending | Select-Object -First 5)
    $driveTopFolders += [ordered]@{
        drive = $vol.drive
        folders = $subList
    }
}

# ------------------------------------------------------------------
# 4. Logs de eventos do Windows (ultimos 7 dias, leitura limitada)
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
            [ordered]@{ app = $_.Key; count = $_.Value.count; latest = $_.Value.latest }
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
# 5. Dispositivos e drivers com erro (ConfigManagerErrorCode != 0)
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
# 6. Configuracao profunda do Windows (GPU, flags, startup nomeado, servicos, top RAM)
# ------------------------------------------------------------------
$gpuInfo = [ordered]@{ name = $null; driverVersion = $null; driverDate = $null; driverAgeDays = $null; resolution = $null; refreshRateHz = $null }
try {
    $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)
    $primaryGpu = $gpus | Where-Object { $_.Name -match 'NVIDIA|AMD|Radeon|GeForce|RTX|GTX|Arc' } | Select-Object -First 1
    if (-not $primaryGpu) { $primaryGpu = $gpus | Select-Object -First 1 }
    if ($primaryGpu) {
        $gpuInfo.name = [string]$primaryGpu.Name
        $gpuInfo.driverVersion = [string]$primaryGpu.DriverVersion
        if ($primaryGpu.DriverDate) {
            $dd = [datetime]$primaryGpu.DriverDate
            $gpuInfo.driverDate = $dd.ToString('yyyy-MM-dd')
            $gpuInfo.driverAgeDays = [math]::Round(((Get-Date) - $dd).TotalDays, 0)
        }
        $activeDisplay = $gpus | Where-Object { $_.CurrentHorizontalResolution -gt 0 } | Select-Object -First 1
        if ($activeDisplay) {
            $gpuInfo.resolution = "$($activeDisplay.CurrentHorizontalResolution)x$($activeDisplay.CurrentVerticalResolution)"
            $gpuInfo.refreshRateHz = if ($activeDisplay.CurrentRefreshRate) { [int]$activeDisplay.CurrentRefreshRate } else { $null }
        }
    }
} catch { }

if ($gpuInfo.driverAgeDays -and $gpuInfo.driverAgeDays -gt 180) {
    Add-Finding -Severity 'atencao' -Category 'Video' `
        -Title ("Driver da GPU com $($gpuInfo.driverAgeDays) dias") `
        -Evidence ("$($gpuInfo.name): versao $($gpuInfo.driverVersion) de $($gpuInfo.driverDate).") `
        -NextStep 'Baixe a versao estavel mais recente no site do fabricante (NVIDIA/AMD/Intel).'
}

$hagsVal = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode'
$hagsMode = if ($null -ne $hagsVal) { [int]$hagsVal } else { $null }
if ($hagsMode -eq 1 -and $gpuInfo.name -match 'NVIDIA|RTX|GTX|Radeon|RX') {
    Add-Finding -Severity 'info' -Category 'Video' `
        -Title 'Agendamento de GPU por hardware (HAGS) esta desligado' `
        -Evidence ("HwSchMode = 1 em $($gpuInfo.name).") `
        -NextStep 'O modulo opcional HAGS no FrameForge permite testar ligado (pode variar por editor; teste com seu projeto).'
}

$dvr1 = Get-RegVal -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled'
$dvr2 = Get-RegVal -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled'
$gameDvrEnabled = $null
if ($null -ne $dvr1 -or $null -ne $dvr2) {
    $gameDvrEnabled = ($dvr1 -eq 1) -or ($dvr2 -eq 1)
}
if ($gameDvrEnabled -eq $true) {
    Add-Finding -Severity 'atencao' -Category 'Windows' `
        -Title 'Gravacao em segundo plano (Game DVR) esta ligada' `
        -Evidence ("GameDVR_Enabled = $dvr1, AppCaptureEnabled = $dvr2.") `
        -NextStep 'Se nao usa gravacao da Xbox Game Bar, desligue em Configuracoes -> Jogos -> Capturas para evitar uso extra de encoder da GPU.'
}

$gmVal = Get-RegVal -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled'
$gameModeEnabled = if ($null -ne $gmVal) { [bool]($gmVal -eq 1) } else { $null }

$fsVal = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled'
$fastStartupEnabled = if ($null -ne $fsVal) { [bool]($fsVal -eq 1) } else { $null }

$vbsStatus = $null; $hvciEnabled = $null
try {
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop | Select-Object -First 1
    if ($dg) {
        $vbsMap = @{ 0 = 'Desligado'; 1 = 'Habilitado (inativo)'; 2 = 'Ativo' }
        $vbsStatus = $vbsMap[[int]$dg.VirtualizationBasedSecurityStatus]
        if ($dg.SecurityServicesRunning) { $hvciEnabled = ($dg.SecurityServicesRunning -contains 2) }
    }
} catch { }
if ($null -eq $hvciEnabled) {
    $hvReg = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Name 'Enabled'
    if ($null -ne $hvReg) { $hvciEnabled = ($hvReg -eq 1) }
}
if ($hvciEnabled -eq $true) {
    Add-Finding -Severity 'info' -Category 'Windows' `
        -Title 'Integridade de Memoria (VBS/HVCI) esta ativa' `
        -Evidence ("VBS: $vbsStatus, HVCI = true.") `
        -NextStep 'Recurso de seguranca do Windows (mantem protecao de kernel). So avalie desligar se precisar de compatibilidade especifica.'
}

$trimVal = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'NtfsDisableDeleteNotify'
$ssdTrimEnabled = if ($null -ne $trimVal) { [bool]($trimVal -eq 0) } else { $true }

$activeGuid = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name 'ActivePowerScheme'
$schemeNames = @{
    '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Equilibrado'
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'Alto desempenho'
    'a1841308-3541-4fab-bc81-f71556f20b4a' = 'Economia de energia'
    'e9a42b02-d5df-448d-aa00-03f14749eb61' = 'Desempenho maximo'
}
$powerPlanName = if ($activeGuid -and $schemeNames.ContainsKey($activeGuid.ToLower())) { $schemeNames[$activeGuid.ToLower()] } elseif ($activeGuid) { "Personalizado ($activeGuid)" } else { $null }

$biosVersion = $null; $biosDate = $null; $motherboard = $null
try {
    $b = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop | Select-Object -First 1
    if ($b) {
        $biosVersion = [string]$b.SMBIOSBIOSVersion
        if ($b.ReleaseDate) { $biosDate = ([datetime]$b.ReleaseDate).ToString('yyyy-MM-dd') }
    }
    $mb = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction Stop | Select-Object -First 1
    if ($mb) { $motherboard = ("$($mb.Manufacturer) $($mb.Product)").Trim() }
} catch { }

# Startup items nomeados
$startupItems = @()
$runSources = @(
    @{ source = 'HKCU Run'; path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ source = 'HKLM Run'; path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ source = 'HKLM Run (32-bit)'; path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' }
)
foreach ($rs in $runSources) {
    try {
        if (Test-Path $rs.path) {
            $item = Get-Item -Path $rs.path -ErrorAction Stop
            $props = Get-ItemProperty -Path $rs.path -ErrorAction Stop
            foreach ($pn in $item.Property) {
                $cmd = [string]$props.$pn
                if ($cmd.Length -gt 120) { $cmd = $cmd.Substring(0, 120) + '...' }
                $startupItems += [ordered]@{ name = [string]$pn; source = $rs.source; command = $cmd }
            }
        }
    } catch { }
}
foreach ($sf in @(
    @{ source = 'Pasta Inicializar (Usuario)'; path = (Join-Path $roamingApp 'Microsoft\Windows\Start Menu\Programs\Startup') },
    @{ source = 'Pasta Inicializar (Todos)'; path = 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup' }
)) {
    try {
        if (Test-Path $sf.path) {
            foreach ($lnk in @(Get-ChildItem -LiteralPath $sf.path -File -ErrorAction Stop | Where-Object { $_.Name -ne 'desktop.ini' })) {
                $startupItems += [ordered]@{ name = $lnk.BaseName; source = $sf.source; command = $lnk.Name }
            }
        }
    } catch { }
}

if ($startupItems.Count -ge 10) {
    $sampleNames = ($startupItems | Select-Object -First 5 | ForEach-Object { $_.name }) -join ', '
    Add-Finding -Severity 'atencao' -Category 'Inicializacao' `
        -Title ("$($startupItems.Count) programas iniciam junto com o Windows") `
        -Evidence ("Exemplos: $sampleNames.") `
        -NextStep 'Revise a lista na aba Diagnostico ou use o modulo Inicializacao no FrameForge para remover itens pesados do boot.'
}

# Servicos chave
$keySvcNames = @('SysMain', 'WSearch', 'DiagTrack', 'DoSvc', 'Spooler', 'XblGameSave', 'wuauserv')
$servicesList = @()
$wuStatus = $null; $wuStart = $null
foreach ($sn in $keySvcNames) {
    try {
        $svc = Get-CimInstance -ClassName Win32_Service -Filter ("Name='" + $sn + "'") -ErrorAction Stop
        if ($svc) {
            $servicesList += [ordered]@{
                name = [string]$svc.Name
                displayName = [string]$svc.DisplayName
                status = [string]$svc.State
                startType = [string]$svc.StartMode
            }
            if ($sn -eq 'wuauserv') { $wuStatus = [string]$svc.State; $wuStart = [string]$svc.StartMode }
            if ($sn -eq 'DiagTrack' -and $svc.State -eq 'Running') {
                Add-Finding -Severity 'info' -Category 'Servicos' `
                    -Title 'Servico de telemetria (DiagTrack) esta em execucao' `
                    -Evidence 'DiagTrack = Running.' `
                    -NextStep 'O modulo Servicos dispensaveis ou Telemetria do FrameForge desativa este servico de forma reversivel.'
            }
        }
    } catch { }
}

# Top 8 processos por RAM agora
$topProcesses = @()
try {
    $procs = @(Get-Process -ErrorAction Stop)
    $byName = @{}
    foreach ($p in $procs) {
        $n = [string]$p.ProcessName
        if (-not $byName.ContainsKey($n)) { $byName[$n] = @{ bytes = 0L; count = 0 } }
        $byName[$n].bytes += [int64]$p.WorkingSet64
        $byName[$n].count++
    }
    $topProcesses = @($byName.GetEnumerator() | Sort-Object { $_.Value.bytes } -Descending | Select-Object -First 8 | ForEach-Object {
        [ordered]@{
            name = $_.Key
            memoryMB = [math]::Round($_.Value.bytes / 1MB, 0)
            count = $_.Value.count
        }
    })
} catch { }

# ------------------------------------------------------------------
# 7. Saude geral do sistema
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
    $pfr = Get-RegVal -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations'
    if ($pfr -and $pfr.Count -gt 0) { $pendingReboot = $true }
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

$defenderRealtime = $null
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    if ($null -ne $mp.RealTimeProtectionEnabled) { $defenderRealtime = [bool]$mp.RealTimeProtectionEnabled }
} catch { }

# ------------------------------------------------------------------
# 8. Auditoria profunda de RAM (slot por slot, pentes mistos, reservada HW, BSOD)
# ------------------------------------------------------------------
$memTypeMap = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 34 = 'DDR5' }
$formMap = @{ 8 = 'DIMM'; 12 = 'SO-DIMM' }
$sticks = @()
$installedBytes = 0L
try {
    $physMem = @(Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop)
    foreach ($m in $physMem) {
        $capBytes = if ($m.Capacity) { [int64]$m.Capacity } else { 0L }
        $installedBytes += $capBytes
        $mTypeCode = if ($m.SMBIOSMemoryType) { [int]$m.SMBIOSMemoryType } else { 0 }
        $ffCode = if ($m.FormFactor) { [int]$m.FormFactor } else { 0 }
        $sticks += [ordered]@{
            slot = if ($m.DeviceLocator) { ([string]$m.DeviceLocator).Trim() } else { '' }
            bank = if ($m.BankLabel) { ([string]$m.BankLabel).Trim() } else { '' }
            manufacturer = if ($m.Manufacturer) { ([string]$m.Manufacturer).Trim() } else { '' }
            partNumber = if ($m.PartNumber) { ([string]$m.PartNumber).Trim() } else { '' }
            capacityGB = [math]::Round($capBytes / 1GB, 1)
            speedMHz = if ($m.Speed) { [int]$m.Speed } else { $null }
            configuredMHz = if ($m.ConfiguredClockSpeed) { [int]$m.ConfiguredClockSpeed } else { $null }
            voltageMv = if ($m.ConfiguredVoltage) { [int]$m.ConfiguredVoltage } else { $null }
            minVoltageMv = if ($m.MinVoltage) { [int]$m.MinVoltage } else { $null }
            maxVoltageMv = if ($m.MaxVoltage) { [int]$m.MaxVoltage } else { $null }
            memoryType = if ($memTypeMap.ContainsKey($mTypeCode)) { $memTypeMap[$mTypeCode] } else { 'Outro' }
            formFactor = if ($formMap.ContainsKey($ffCode)) { $formMap[$ffCode] } else { 'Outro' }
        }
    }
} catch { }

$installedGB = [math]::Round($installedBytes / 1GB, 1)
$usableGB = $null
try {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop | Select-Object -First 1
    if ($cs -and $cs.TotalPhysicalMemory) {
        $usableGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
    }
} catch { }
if ($null -eq $usableGB -and $ramTotalGB) { $usableGB = $ramTotalGB }
$hardwareReservedGB = if ($installedGB -gt 0 -and $null -ne $usableGB) { [math]::Max(0.0, [double][math]::Round($installedGB - $usableGB, 2)) } else { $null }

$mismatchReasons = @()
if ($sticks.Count -ge 2) {
    $mfrs = @($sticks | Where-Object { $_.manufacturer } | ForEach-Object { $_.manufacturer.ToUpper() } | Sort-Object -Unique)
    if ($mfrs.Count -gt 1) { $mismatchReasons += 'Fabricante diferente' }
    $parts = @($sticks | Where-Object { $_.partNumber } | ForEach-Object { $_.partNumber.ToUpper() } | Sort-Object -Unique)
    if ($parts.Count -gt 1) { $mismatchReasons += 'Part number diferente' }
    $caps = @($sticks | ForEach-Object { $_.capacityGB } | Sort-Object -Unique)
    if ($caps.Count -gt 1) { $mismatchReasons += 'Capacidade diferente' }
    $spds = @($sticks | Where-Object { $null -ne $_.speedMHz } | ForEach-Object { $_.speedMHz } | Sort-Object -Unique)
    if ($spds.Count -gt 1) { $mismatchReasons += 'Velocidade nominal diferente' }
    $cfgs = @($sticks | Where-Object { $null -ne $_.configuredMHz } | ForEach-Object { $_.configuredMHz } | Sort-Object -Unique)
    if ($cfgs.Count -gt 1) { $mismatchReasons += 'Frequencia configurada diferente' }
    $volts = @($sticks | Where-Object { $null -ne $_.voltageMv } | ForEach-Object { $_.voltageMv } | Sort-Object -Unique)
    if ($volts.Count -gt 1) { $mismatchReasons += 'Voltagem diferente' }
}
$mismatchedSticks = ($mismatchReasons.Count -gt 0)

$xmpSuspected = $false
if ($mismatchedSticks) {
    foreach ($st in $sticks) {
        if ($st.memoryType -eq 'DDR4' -and (($st.configuredMHz -and $st.configuredMHz -gt 2666) -or ($st.voltageMv -and $st.voltageMv -ge 1350))) {
            $xmpSuspected = $true
        }
        if ($st.memoryType -eq 'DDR5' -and (($st.configuredMHz -and $st.configuredMHz -gt 4800) -or ($st.voltageMv -and $st.voltageMv -ge 1250))) {
            $xmpSuspected = $true
        }
    }
}

# Checagem somente leitura de limite de memoria no BCD (requer admin; gracioso null sem admin)
$bootMemLimit = $null
try {
    if (Test-Path 'HKLM:\BCD00000000\Objects') {
        $objs = @(Get-ChildItem -Path 'HKLM:\BCD00000000\Objects' -ErrorAction Stop)
        $foundLimit = $false
        foreach ($o in $objs) {
            if ((Test-Path (Join-Path $o.PSPath 'Elements\25000060')) -or (Test-Path (Join-Path $o.PSPath 'Elements\25000061'))) {
                $foundLimit = $true
                break
            }
        }
        $bootMemLimit = $foundLimit
    }
} catch { $bootMemLimit = $null }

# Resultados recentes do Diagnostico de Memoria do Windows
$memDiagResults = [ordered]@{ count = 0; latest = $null; summary = $null }
try {
    $mdEv = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 5 -ErrorAction Stop)
    if ($mdEv.Count -gt 0) {
        $memDiagResults.count = $mdEv.Count
        $memDiagResults.latest = To-IsoTime $mdEv[0].TimeCreated
        $line = if ($mdEv[0].Message) { ($mdEv[0].Message -split "`r?`n")[0].Trim() } else { '' }
        if ($line.Length -gt 180) { $line = $line.Substring(0, 180) + '...' }
        $memDiagResults.summary = $line
    }
} catch { }

# Codigos de parada de BSOD nos ultimos 30 dias (correlacao com RAM)
$ramStopMap = @{
    '0x0000001a' = 'MEMORY_MANAGEMENT'
    '0x0000000a' = 'IRQL_NOT_LESS_OR_EQUAL'
    '0x00000050' = 'PAGE_FAULT_IN_NONPAGED_AREA'
    '0x0000003b' = 'SYSTEM_SERVICE_EXCEPTION'
    '0x00000139' = 'KERNEL_SECURITY_CHECK_FAILURE'
    '0x00000124' = 'WHEA_UNCORRECTABLE_ERROR'
}
$bsodCodes = @()
try {
    $since30d = (Get-Date).AddDays(-30)
    $bEvs = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = $since30d } -MaxEvents 25 -ErrorAction Stop | Where-Object { $_.ProviderName -match 'BugCheck|WER-SystemErrorReporting' })
    foreach ($be in $bEvs) {
        $msg = [string]$be.Message
        $mHex = [regex]::Match($msg, '0x[0-9a-fA-F]{1,8}')
        if ($mHex.Success) {
            $norm = '0x' + $mHex.Value.Substring(2).ToLower().PadLeft(8, '0')
            $isRam = $ramStopMap.ContainsKey($norm)
            $bsodCodes += [ordered]@{
                code = $norm
                name = if ($isRam) { $ramStopMap[$norm] } else { 'STOP_CODE' }
                ramRelated = $isRam
                time = To-IsoTime $be.TimeCreated
            }
        }
    }
} catch { }

if ($mismatchedSticks) {
    $hasInstab = ($bsod.count -gt 0) -or ($kp41.count -gt 0) -or ($whea.count -gt 0) -or ($null -ne $hardwareReservedGB -and $hardwareReservedGB -ge 2.0)
    $sev = if ($hasInstab) { 'critico' } else { 'atencao' }
    $stickSummary = ($sticks | ForEach-Object { "$($_.slot): $($_.manufacturer) $($_.partNumber) $($_.capacityGB)GB $($_.configuredMHz)MHz $($_.voltageMv)mV" }) -join ' | '
    $xmpTxt = if ($xmpSuspected) { ' XMP/DOCP/EXPO ativo suspeito com pentes diferentes.' } else { '' }
    Add-Finding -Severity $sev -Category 'Memoria RAM' `
        -Title 'Pentes de memoria RAM diferentes detectados' `
        -Evidence ("Diferencas: $($mismatchReasons -join ', ').$xmpTxt Pentes: $stickSummary.") `
        -NextStep '1) Desative XMP/DOCP/EXPO na BIOS para rodar na frequencia JEDEC padrao; 2) Confira encaixe nos slots recomendados (A2 + B2 em placas de 4 slots); 3) Atualize a BIOS da placa-mae; 4) Rode o Diagnostico de Memoria do Windows (mdsched.exe) e teste um pente por vez para isolar defeito.'
}

if ($null -ne $hardwareReservedGB -and ($hardwareReservedGB -ge 2.0 -or ($installedGB -gt 0 -and ($hardwareReservedGB / $installedGB) -ge 0.10))) {
    Add-Finding -Severity 'critico' -Category 'Memoria RAM' `
        -Title ("$hardwareReservedGB GB de RAM retidos como Reservada para Hardware") `
        -Evidence ("Instalada: $installedGB GB | Utilizavel pelo Windows: $usableGB GB | Reservada HW: $hardwareReservedGB GB.") `
        -NextStep 'Verifique msconfig -> Inicializacao do sistema -> Opcoes avancadas (desmarque Memoria maxima), limpe contatos e reencaixe os pentes nos slots A2/B2, e teste um pente por vez.'
}

$ramBsods = @($bsodCodes | Where-Object { $_.ramRelated -eq $true })
if ($ramBsods.Count -gt 0) {
    $codesTxt = ($ramBsods | Select-Object -First 4 | ForEach-Object { "$($_.code) ($($_.name))" }) -join ', '
    Add-Finding -Severity 'critico' -Category 'Memoria RAM' `
        -Title ("$($ramBsods.Count) tela(s) azul(is) com codigo associado a RAM (30 dias)") `
        -Evidence ("Codigos medidos: $codesTxt.") `
        -NextStep 'Desative XMP/DOCP na BIOS, rode mdsched.exe e teste os pentes separadamente para confirmar se ha incompatibilidade ou defeito fisico.'
}

# ------------------------------------------------------------------
# 9. Verificacao de seguranca e persistencia suspeita (somente leitura)
# ------------------------------------------------------------------
$suspiciousProcesses = @()
$sysNames = @('svchost.exe', 'csrss.exe', 'lsass.exe', 'winlogon.exe', 'services.exe', 'smss.exe', 'explorer.exe', 'taskhostw.exe')
$highRiskPathRx = '(?i)(\\Temp\\|\\Downloads\\|\\Users\\Public\\|\\\$Recycle\.Bin\\)'
$sigCache = @{}

try {
    $wmiProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop)
    foreach ($wp in $wmiProcs) {
        $pPath = if ($wp.ExecutablePath) { [string]$wp.ExecutablePath } else { '' }
        if (-not $pPath) { continue }
        $pName = if ($wp.Name) { [string]$wp.Name } else { '' }
        $pNameLower = $pName.ToLower()

        if ($sysNames -contains $pNameLower -and $pPath -notmatch '(?i)^C:\\Windows\\') {
            $suspiciousProcesses += [ordered]@{
                name = $pName
                pid = [int]$wp.ProcessId
                path = $pPath
                severity = 'critico'
                reason = 'Nome de processo do sistema rodando fora de C:\Windows'
            }
            continue
        }

        if ($pPath -match $highRiskPathRx) {
            if (-not $sigCache.ContainsKey($pPath)) {
                try {
                    $sig = Get-AuthenticodeSignature -FilePath $pPath -ErrorAction Stop
                    $sigCache[$pPath] = [string]$sig.Status
                } catch {
                    $sigCache[$pPath] = 'Unreadable'
                }
            }
            $st = $sigCache[$pPath]
            if ($st -ne 'Valid') {
                $suspiciousProcesses += [ordered]@{
                    name = $pName
                    pid = [int]$wp.ProcessId
                    path = $pPath
                    severity = 'critico'
                    reason = "Executavel sem assinatura valida ($st) rodando em pasta temporaria ou publica"
                }
            }
        }
    }
} catch { }

$suspiciousPersistence = @()
$suspCmdRx = '(?i)(-EncodedCommand|\s-enc\s|\bmshta(\.exe)?\b|\bwscript(\.exe)?\b|\bcscript(\.exe)?\b|powershell[^\r\n]*-w\w*\s+hidden|\\Temp\\|\\Downloads\\|\\Users\\Public\\)'
foreach ($si in $startupItems) {
    $cmd = [string]$si.command
    if ($cmd -match $suspCmdRx) {
        $suspiciousPersistence += [ordered]@{
            name = $si.name
            source = $si.source
            command = $cmd
            reason = 'Comando de inicializacao usa padrao de script oculto ou pasta temporaria/publica'
        }
    }
}

try {
    $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | Select-Object -First 80)
    foreach ($tk in $tasks) {
        $actStr = ''
        if ($tk.Actions) {
            $actStr = ($tk.Actions | ForEach-Object { ("$($_.Execute) $($_.Arguments)").Trim() }) -join ' ; '
        }
        if ($actStr -match $suspCmdRx) {
            if ($actStr.Length -gt 160) { $actStr = $actStr.Substring(0, 160) + '...' }
            $suspiciousPersistence += [ordered]@{
                name = [string]$tk.TaskName
                source = 'Tarefa agendada (' + [string]$tk.TaskPath + ')'
                command = $actStr
                reason = 'Tarefa agendada nao-Microsoft usa script oculto ou aponta para pasta temporaria/publica'
            }
        }
    }
} catch { }

$defenderAudit = [ordered]@{ exclusionsCount = $null; broadExclusions = @(); recentDetections = @() }
try {
    $mpPref = Get-MpPreference -ErrorAction Stop
    $exPaths = @($mpPref.ExclusionPath | Where-Object { $_ })
    $exProcs = @($mpPref.ExclusionProcess | Where-Object { $_ })
    $defenderAudit.exclusionsCount = $exPaths.Count + $exProcs.Count
    $broadRx = '(?i)(^[A-Za-z]:\\?$|^C:\\Users\\?$|\\Temp\\?$|\\AppData\\?$)'
    $defenderAudit.broadExclusions = @($exPaths | Where-Object { $_ -match $broadRx } | Select-Object -First 10)
} catch { }
try {
    $since30dSec = (Get-Date).AddDays(-30)
    $dets = @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge $since30dSec } | Select-Object -First 5)
    $defenderAudit.recentDetections = @($dets | ForEach-Object {
        [ordered]@{
            threatId = [string]$_.ThreatID
            process = if ($_.ProcessName) { [string]$_.ProcessName } else { '' }
            time = To-IsoTime $_.InitialDetectionTime
        }
    })
} catch { }

$hostsCustomCount = 0
$hostsSuspicious = @()
try {
    $hostsPath = 'C:\Windows\System32\drivers\etc\hosts'
    if (Test-Path -LiteralPath $hostsPath) {
        $hLines = @(Get-Content -LiteralPath $hostsPath -ErrorAction Stop)
        foreach ($hl in $hLines) {
            $tLine = $hl.Trim()
            if (-not $tLine -or $tLine.StartsWith('#')) { continue }
            if ($tLine -match '^(127\.0\.0\.1|::1)\s+localhost(\s|$)') { continue }
            $hostsCustomCount++
            if ($tLine -match '(?i)(microsoft|windowsupdate|defender|kaspersky|bitdefender|malwarebytes|virustotal|avast|norton|mcafee)') {
                $hostsSuspicious += $tLine
            }
        }
    }
} catch { }

if ($suspiciousProcesses.Count -gt 0) {
    $spNames = ($suspiciousProcesses | Select-Object -First 3 | ForEach-Object { "$($_.name) ($($_.path))" }) -join '; '
    Add-Finding -Severity 'critico' -Category 'Seguranca' `
        -Title ("$($suspiciousProcesses.Count) processo(s) com indicador suspeito em execucao") `
        -Evidence $spNames `
        -NextStep 'Verifique a origem dos arquivos listados e rode uma verificacao completa do Windows Defender (ou verificacao offline).'
}
if ($suspiciousPersistence.Count -gt 0) {
    $spList = ($suspiciousPersistence | Select-Object -First 3 | ForEach-Object { "$($_.name) [$($_.source)]" }) -join '; '
    Add-Finding -Severity 'critico' -Category 'Seguranca' `
        -Title ("$($suspiciousPersistence.Count) item(ns) de persistencia com padrao suspeito") `
        -Evidence $spList `
        -NextStep 'Inspecione o comando listado na secao de Seguranca e remova entradas desconhecidas no Agendador de Tarefas ou Inicializacao.'
}
if ($defenderAudit.broadExclusions.Count -gt 0) {
    Add-Finding -Severity 'atencao' -Category 'Seguranca' `
        -Title 'Exclusoes amplas encontradas no Windows Defender' `
        -Evidence ("Caminhos excluidos: $($defenderAudit.broadExclusions -join ', ').") `
        -NextStep 'Revise Seguranca do Windows -> Protecao contra virus -> Exclusoes e remova caminhos amplos que voce nao adicionou.'
}
if ($hostsSuspicious.Count -gt 0 -or $hostsCustomCount -gt 15) {
    Add-Finding -Severity 'atencao' -Category 'Seguranca' `
        -Title ("Arquivo hosts possui $hostsCustomCount entrada(s) personalizada(s)") `
        -Evidence (if ($hostsSuspicious.Count -gt 0) { "Redirecionamento de dominio de seguranca/update: $($hostsSuspicious[0])." } else { "$hostsCustomCount entradas ativas em C:\Windows\System32\drivers\etc\hosts." }) `
        -NextStep 'Revise C:\Windows\System32\drivers\etc\hosts e remova entradas que voce nao configurou.'
}

# ------------------------------------------------------------------
# 10. Auditoria de gargalos ao vivo ("O que esta pesando no PC agora")
# ------------------------------------------------------------------
$topCpuProcesses = @()
$logicalCores = [math]::Max(1, [int]$env:NUMBER_OF_PROCESSORS)
try {
    $snap1 = @{}
    foreach ($p in @(Get-Process -ErrorAction Stop)) {
        if ($p.Id -eq 0) { continue }
        try { $snap1[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch { }
    }
    Start-Sleep -Milliseconds 750
    $cpuAgg = @{}
    foreach ($p in @(Get-Process -ErrorAction Stop)) {
        if ($p.Id -eq 0) { continue }
        $ms2 = $null
        try { $ms2 = $p.TotalProcessorTime.TotalMilliseconds } catch { continue }
        $delta = if ($snap1.ContainsKey($p.Id)) { [math]::Max(0.0, ($ms2 - $snap1[$p.Id])) } else { 0.0 }
        $pct = ($delta / (750.0 * $logicalCores)) * 100.0
        $n = [string]$p.ProcessName
        if (-not $cpuAgg.ContainsKey($n)) {
            $exeP = ''
            try { if ($p.Path) { $exeP = [string]$p.Path } } catch { }
            $cpuAgg[$n] = @{ cpu = 0.0; ramBytes = 0L; count = 0; path = $exeP }
        }
        $cpuAgg[$n].cpu += $pct
        $cpuAgg[$n].ramBytes += [int64]$p.WorkingSet64
        $cpuAgg[$n].count++
    }
    $topCpuProcesses = @($cpuAgg.GetEnumerator() | Sort-Object { $_.Value.cpu } -Descending | Select-Object -First 6 | ForEach-Object {
        [ordered]@{
            name = $_.Key
            cpuPercent = [math]::Round($_.Value.cpu, 1)
            ramMB = [math]::Round($_.Value.ramBytes / 1MB, 0)
            count = $_.Value.count
            path = $_.Value.path
        }
    })
} catch { }

# Suites pesadas / concorrentes em segundo plano (observacao neutra)
$suitePatterns = @(
    @{ suite = 'Avast / AVG'; rx = '^(AvastSvc|AvastUI|AVGSvc|AVGUI)$' },
    @{ suite = 'McAfee'; rx = '^(mcshield|McUICnt|mcapexe|MfeAVSvc)$' },
    @{ suite = 'Norton'; rx = '^(NortonSecurity|nsWscSvc)$' },
    @{ suite = 'Kaspersky'; rx = '^(avp|avpui)$' },
    @{ suite = 'Bitdefender'; rx = '^(vsserv|bdagent)$' },
    @{ suite = 'IObit / Advanced SystemCare'; rx = '^(ASC|ASCTray|IObitUnlocker|IMF)$' },
    @{ suite = 'CCleaner'; rx = '^(CCleaner|CCleaner64)$' },
    @{ suite = 'Overwolf'; rx = '^(Overwolf|OverwolfBrowser|OverwolfHelper)$' },
    @{ suite = 'Wallpaper Engine'; rx = '^(wallpaper32|wallpaper64)$' },
    @{ suite = 'Armoury Crate'; rx = '^(ArmouryCrate|AsusOptimization|LightingService)$' },
    @{ suite = 'Razer Synapse'; rx = '^(Razer Synapse|RazerCentralService)$' }
)
$backgroundSuites = @()
try {
    $runningNames = @(Get-Process -ErrorAction Stop | Select-Object -ExpandProperty ProcessName -Unique)
    foreach ($sp in $suitePatterns) {
        $hits = @($runningNames | Where-Object { $_ -match $sp.rx })
        if ($hits.Count -gt 0) {
            $backgroundSuites += [ordered]@{ suite = $sp.suite; processes = $hits }
        }
    }
} catch { }

# Verifica se C: roda em HDD mecanico
$osOnHdd = $false
try {
    $cPart = Get-Partition -DriveLetter C -ErrorAction Stop | Select-Object -First 1
    if ($cPart) {
        $cDisk = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq [string]$cPart.DiskNumber } | Select-Object -First 1
        if ($cDisk -and $cDisk.MediaType -eq 'HDD') { $osOnHdd = $true }
    }
} catch { }

# Sintese ranqueada: ate 6 gargalos principais medidos neste PC
$bottlenecks = New-Object System.Collections.Generic.List[object]
function Add-Bottleneck {
    param([string]$Severity, [string]$Title, [string]$Evidence, [string]$Action)
    $bottlenecks.Add([ordered]@{ severity = $Severity; title = $Title; evidence = $Evidence; action = $Action }) | Out-Null
}

if ($suspiciousProcesses.Count -gt 0 -or $suspiciousPersistence.Count -gt 0) {
    Add-Bottleneck -Severity 'critico' `
        -Title 'Processos ou persistencia suspeita detectados' `
        -Evidence ("$($suspiciousProcesses.Count) processo(s) suspeito(s) e $($suspiciousPersistence.Count) item(ns) de persistencia.") `
        -Action 'Revise a secao Seguranca abaixo e rode verificacao completa do Windows Defender.'
}
if ($osOnHdd) {
    Add-Bottleneck -Severity 'critico' `
        -Title 'Windows rodando em disco mecanico (HDD)' `
        -Evidence 'A unidade C: esta instalada em um HDD.' `
        -Action 'Migrar o sistema para SSD/NVMe e o ganho estrutural mais direto em tempo de boot e carregamento.'
}
if ($mismatchedSticks -or ($null -ne $hardwareReservedGB -and $hardwareReservedGB -ge 2.0) -or $ramBsods.Count -gt 0) {
    Add-Bottleneck -Severity 'critico' `
        -Title 'Instabilidade ou incompatibilidade de memoria RAM' `
        -Evidence ("Pentes diferentes: $mismatchedSticks | Reservada HW: $hardwareReservedGB GB | BSOD RAM (30d): $($ramBsods.Count).") `
        -Action 'Desative XMP/DOCP na BIOS, confira slots A2/B2 e teste os pentes com mdsched.exe.'
}
if ($diskIo.count -gt 0 -or $whea.count -gt 0 -or $kp41.count -ge 2) {
    Add-Bottleneck -Severity 'critico' `
        -Title 'Erros de hardware, disco ou reinicios inesperados' `
        -Evidence ("Disk/NTFS: $($diskIo.count) | WHEA: $($whea.count) | Kernel-Power 41: $($kp41.count) nos ultimos 7 dias.") `
        -Action 'Faca backup dos dados, confira cabos/slots, fonte e temperaturas antes de otimizar.'
}
if ($topCpuProcesses.Count -gt 0 -and $topCpuProcesses[0].cpuPercent -ge 20) {
    $hog = $topCpuProcesses[0]
    $sev = if ($hog.cpuPercent -ge 45) { 'critico' } else { 'atencao' }
    Add-Bottleneck -Severity $sev `
        -Title ("Alto uso de CPU agora por $($hog.name)") `
        -Evidence ("$($hog.name) consumiu $($hog.cpuPercent)% da CPU ($($hog.ramMB) MB RAM) na janela medida.") `
        -Action "Verifique se $($hog.name) precisa ficar aberto durante seu trabalho ou jogo."
}
if ($ramUsedPct -and $ramUsedPct -ge 85) {
    $sev = if ($ramUsedPct -ge 92) { 'critico' } else { 'atencao' }
    $topRamTxt = if ($topProcesses.Count -gt 0) { " Maior consumidor: $($topProcesses[0].name) ($($topProcesses[0].memoryMB) MB)." } else { '' }
    Add-Bottleneck -Severity $sev `
        -Title ("Memoria RAM saturada ($ramUsedPct% em uso)") `
        -Evidence ("Livre: $ramFreeGB GB de $ramTotalGB GB.$topRamTxt") `
        -Action 'Feche navegadores ou apps pesados em segundo plano durante edicao ou jogos.'
}
$cVol = $volumes | Where-Object { $_.drive -eq 'C:' } | Select-Object -First 1
if ($cVol -and $cVol.usedPercent -ge 85) {
    $sev = if ($cVol.usedPercent -ge 92) { 'critico' } else { 'atencao' }
    Add-Bottleneck -Severity $sev `
        -Title ("Disco C: com pouco espaco livre ($($cVol.usedPercent)% cheio)") `
        -Evidence ("Livre: $($cVol.freeGB) GB de $($cVol.totalGB) GB. Caches recuperaveis medidos: $reclaimableGB GB.") `
        -Action 'Libere espaco em C: removendo caches ou movendo pastas pesadas para outro disco.'
}
if ($brokenDevices.Count -gt 0) {
    Add-Bottleneck -Severity 'atencao' `
        -Title ("$($brokenDevices.Count) dispositivo(s) com erro de driver") `
        -Evidence ("$($brokenDevices[0].name) (codigo $($brokenDevices[0].errorCode)).") `
        -Action 'Reinstale ou atualize o driver no Gerenciador de Dispositivos.'
}
if ($powerPlanName -eq 'Economia de energia') {
    Add-Bottleneck -Severity 'atencao' `
        -Title 'Plano de energia em Economia de energia' `
        -Evidence 'O Windows esta limitando o desempenho do processador.' `
        -Action 'Troque para Equilibrado ou use o modulo Plano de energia do FrameForge.'
}
if ($startupItems.Count -ge 12) {
    Add-Bottleneck -Severity 'atencao' `
        -Title ("Inicializacao carregada ($($startupItems.Count) programas)") `
        -Evidence ("$($startupItems.Count) entradas iniciam junto com o Windows.") `
        -Action 'Desative programas desnecessarios no boot pelo modulo Inicializacao.'
}

$sevRank = @{ 'critico' = 0; 'atencao' = 1; 'info' = 2 }
$topBottlenecks = @($bottlenecks | Sort-Object { $sevRank[$_.severity] } | Select-Object -First 6)

# Ordena findings: critico -> atencao -> info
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
        startupCount = $startupItems.Count
    }
    volumes = $volumes
    physicalDisks = $physicalDisks
    ramAudit = [ordered]@{
        installedGB = $installedGB
        usableGB = $usableGB
        hardwareReservedGB = $hardwareReservedGB
        stickCount = $sticks.Count
        mismatchedSticks = $mismatchedSticks
        mismatchReasons = $mismatchReasons
        xmpSuspected = $xmpSuspected
        bootMemLimit = $bootMemLimit
        memoryDiagResults = $memDiagResults
        bsodCodes = $bsodCodes
        sticks = $sticks
    }
    bottleneckAudit = [ordered]@{
        osOnHdd = $osOnHdd
        topCpuProcesses = $topCpuProcesses
        backgroundSuites = $backgroundSuites
        topBottlenecks = $topBottlenecks
    }
    securityAudit = [ordered]@{
        suspiciousProcesses = $suspiciousProcesses
        suspiciousPersistence = $suspiciousPersistence
        defender = $defenderAudit
        hostsCustomEntries = $hostsCustomCount
        hostsSuspicious = $hostsSuspicious
    }
    storageAudit = [ordered]@{
        reclaimableGB = $reclaimableGB
        caches = $cacheList
        userFolders = $userFolders
        driveTopFolders = $driveTopFolders
    }
    windowsConfig = [ordered]@{
        gpu = $gpuInfo
        flags = [ordered]@{
            hagsMode = $hagsMode
            gameDvrEnabled = $gameDvrEnabled
            gameModeEnabled = $gameModeEnabled
            fastStartupEnabled = $fastStartupEnabled
            vbsStatus = $vbsStatus
            hvciEnabled = $hvciEnabled
            ssdTrimEnabled = $ssdTrimEnabled
            powerPlanName = $powerPlanName
            powerPlanGuid = $activeGuid
            biosVersion = $biosVersion
            biosDate = $biosDate
            motherboard = $motherboard
        }
        startupItems = $startupItems
        services = $servicesList
        topProcesses = $topProcesses
    }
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

$result | ConvertTo-Json -Depth 7 -Compress
