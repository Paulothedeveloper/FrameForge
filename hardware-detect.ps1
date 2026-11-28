# Deteccao de hardware, apps instalados e perfil de uso da maquina. Somente
# leitura, sem exigir admin. Projetado para rodar em qualquer PC: cada bloco
# tem fallback proprio, uma falha isolada (ex: sem GPU dedicada, sem apps de
# video) nunca derruba o restante da deteccao. Nos campos do perfil, falha de
# leitura = $null (desconhecido), e as regras em lib\rules.ps1 tratam
# desconhecido pelo lado seguro. Saida: um unico objeto JSON em stdout.
#
# -FromFile <json>: nao le a maquina; carrega um perfil pronto e so aplica as
# regras. Serve a simulacao sobre perfis de teste (tests\fixtures) e ao modo de
# demonstracao do servidor. O optimizer.ps1 so aceita isso junto com -DryRun.
param([string]$FromFile)

if ($FromFile) {
    . (Join-Path $PSScriptRoot 'lib\rules.ps1')
    $loaded = Get-Content -LiteralPath $FromFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $rules = Get-MachineRules $loaded
    $loaded | Add-Member -NotePropertyName skips -NotePropertyValue @($rules.skips) -Force
    $loaded | Add-Member -NotePropertyName notices -NotePropertyValue @($rules.notices) -Force
    $loaded | ConvertTo-Json -Compress -Depth 6
    exit 0
}

$result = [ordered]@{
    diskType  = "unknown"
    ramGB     = 0
    cpuName   = "Desconhecido"
    osFamily  = "win11"
    osCaption = "Windows"
    osBuild   = 0
    gpu       = [ordered]@{ vendor = "unknown"; name = "Desconhecido" }
    apps      = [ordered]@{ capcut = $false; obs = $false; davinci = $false; premiere = $false }
    isAdmin   = $false
    isLaptop  = $null
    onBattery = $null
    memoryPressure   = [ordered]@{ resourceExhaustionEvents = $null; ramGB = $null; commitGB = $null; commitLimitGB = $null; pagefileSystemManaged = $null }
    instability      = [ordered]@{ kernelPower41 = $null; whea = $null }
    usesSearch       = $null
    transparencyOn   = $null
    hibernateEnabled = $null
    hagsMode         = $null
    topApps          = $null
    vendorPowerTool  = $null
    appProfiles      = $null
    powerPlan        = $null
    skips   = @()
    notices = @()
}

# --- Disco (SSD vs HDD, mesma logica usada no optimizer.ps1) ---
try {
    $diskNum = (Get-Partition -DriveLetter C -ErrorAction Stop).DiskNumber
    $media = (Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq $diskNum }).MediaType
    if ($media -eq 'SSD') { $result.diskType = 'SSD' }
    elseif ($media -eq 'HDD') { $result.diskType = 'HDD' }
} catch {}

# --- RAM + pagefile gerenciado pelo sistema ---
try {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $result.ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB)
    $result.memoryPressure.ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    $result.memoryPressure.pagefileSystemManaged = [bool]$cs.AutomaticManagedPagefile
} catch {}

# --- Commit atual/limite + versao do Windows (7 / 10 / 11) ---
try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $result.memoryPressure.commitLimitGB = [math]::Round($os.TotalVirtualMemorySize / 1MB, 1)
    $result.memoryPressure.commitGB = [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB, 1)
    if ($os.Caption) { $result.osCaption = "$($os.Caption)".Trim() }
    $build = 0
    if ($os.BuildNumber -and [int]::TryParse("$($os.BuildNumber)", [ref]$build)) { $result.osBuild = $build }
    if ($build -ge 22000) { $result.osFamily = 'win11' }
    elseif ($build -ge 10240) { $result.osFamily = 'win10' }
    elseif ($build -gt 0 -and $build -lt 10000) { $result.osFamily = 'win7' }
    else { $result.osFamily = 'other' }
} catch {}

# --- CPU ---
try {
    $cpu = (Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1).Name
    if ($cpu) { $result.cpuName = $cpu.Trim() }
} catch {}

# --- GPU: prioriza dedicada (NVIDIA/AMD) sobre integrada (Intel) ---
try {
    $gpus = Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name -and $_.Name -notmatch 'Basic Display|Remote Display' }
    $primary = $gpus | Where-Object { $_.Name -match 'NVIDIA|AMD|Radeon' } | Select-Object -First 1
    if (-not $primary) { $primary = $gpus | Select-Object -First 1 }
    if ($primary) {
        $result.gpu.name = $primary.Name.Trim()
        if ($primary.Name -match 'NVIDIA') { $result.gpu.vendor = 'NVIDIA' }
        elseif ($primary.Name -match 'AMD|Radeon') { $result.gpu.vendor = 'AMD' }
        elseif ($primary.Name -match 'Intel') { $result.gpu.vendor = 'Intel' }
    }
} catch {}

# --- Apps instalados: combina registro de desinstalacao (32/64 bit) + AppX (Store) + pastas comuns ---
# A lista de nomes e lida uma vez so e reaproveitada por todas as buscas
# (editores, streamers e utilitarios de fabricante).
$script:installedNames = $null
# $true quando alguma das fontes nao pode ser lida: a lista pode estar
# incompleta, entao "nao achei" deixa de significar "nao esta instalado".
$script:installedIncomplete = $false
function Get-InstalledNames {
    if ($null -ne $script:installedNames) { return $script:installedNames }
    $names = @()
    foreach ($root in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )) {
        # Chave ausente = nada instalado ali, nao e falha.
        if (-not (Test-Path -LiteralPath $root)) { continue }
        try {
            # GetValue direto: Get-ItemProperty com curinga lanca erro de
            # conversao numa unica entrada malformada e perde o resto.
            foreach ($k in Get-ChildItem -LiteralPath $root -ErrorAction Stop) {
                $n = $k.GetValue('DisplayName')
                if ($n) { $names += "$n" }
            }
        } catch { $script:installedIncomplete = $true }
    }
    try {
        $names += @(Get-AppxPackage -ErrorAction Stop | ForEach-Object { $_.Name; $_.PackageFullName } | Where-Object { $_ })
    } catch { $script:installedIncomplete = $true }
    $script:installedNames = $names
    return $names
}

# $true = achou; $false = procurou em tudo e nao achou; $null = nao achou, mas
# alguma fonte falhou (desconhecido).
function Test-AppInstalled {
    param([string[]]$NamePatterns, [string[]]$CommonPaths)

    $names = Get-InstalledNames
    foreach ($pattern in $NamePatterns) {
        if ($names | Where-Object { $_ -match $pattern } | Select-Object -First 1) { return $true }
    }
    foreach ($p in $CommonPaths) {
        if (Test-Path $p -ErrorAction SilentlyContinue) { return $true }
    }
    if ($script:installedIncomplete) { return $null }
    return $false
}

# Nos apps de video o desconhecido conta como "nao encontrado": so muda qual
# preset e sugerido, nunca o que e aplicado.
try {
    $result.apps.capcut = [bool](Test-AppInstalled -NamePatterns @('CapCut') -CommonPaths @(
        "$env:ProgramFiles\CapCut", "$env:LOCALAPPDATA\CapCut", "${env:ProgramFiles(x86)}\CapCut"
    ))
} catch {}
try {
    $result.apps.obs = [bool](Test-AppInstalled -NamePatterns @('OBS Studio') -CommonPaths @(
        "$env:ProgramFiles\obs-studio", "${env:ProgramFiles(x86)}\obs-studio"
    ))
} catch {}
try {
    $result.apps.davinci = [bool](Test-AppInstalled -NamePatterns @('DaVinci Resolve') -CommonPaths @(
        "$env:ProgramFiles\Blackmagic Design\DaVinci Resolve"
    ))
} catch {}
try {
    $result.apps.premiere = [bool](Test-AppInstalled -NamePatterns @('Adobe Premiere Pro') -CommonPaths @())
} catch {}

try {
    $result.isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

# --- Notebook / bateria: bateria presente OU chassis portatil ---
$batteries = $null
try { $batteries = @(Get-CimInstance Win32_Battery -ErrorAction Stop) } catch {}
$portableChassis = $null
try {
    $chassis = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes)
    $portableChassis = [bool]($chassis | Where-Object { @(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32) -contains $_ })
} catch {}
if ($null -ne $batteries -or $null -ne $portableChassis) {
    $result.isLaptop = (($null -ne $batteries -and $batteries.Count -gt 0) -or ($portableChassis -eq $true))
}
if ($null -ne $batteries) {
    # BatteryStatus 1 = descarregando (fora da tomada)
    $result.onBattery = [bool]($batteries | Where-Object { $_.BatteryStatus -eq 1 })
}

# --- Log de eventos (ultimos 30 dias): pressao de memoria e instabilidade ---
# Zero eventos faz o Get-WinEvent lancar "nenhum evento encontrado": isso e 0,
# nao falha. Qualquer outro erro = $null (desconhecido).
function Get-EventCount {
    param([hashtable]$Filter)
    try {
        return @(Get-WinEvent -FilterHashtable $Filter -MaxEvents 1000 -ErrorAction Stop).Count
    } catch {
        if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return 0 }
        return $null
    }
}
$since = (Get-Date).AddDays(-30)
$result.memoryPressure.resourceExhaustionEvents = Get-EventCount @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004; StartTime = $since }
$result.instability.kernelPower41 = Get-EventCount @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since }
$result.instability.whea = Get-EventCount @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since }

# --- Busca do Windows em uso ---
# ponytail: heuristica. "Em uso" = servico WSearch rodando E indice com pelo
# menos um item (consulta SELECT somente leitura). Servico rodando sem
# conseguir consultar = assume em uso. Nao mede se o usuario pesquisa de fato.
try {
    $ws = Get-Service -Name WSearch -ErrorAction Stop
    if ($ws.Status -ne 'Running') {
        $result.usesSearch = $false
    } else {
        $result.usesSearch = $true
        try {
            $conn = New-Object System.Data.OleDb.OleDbConnection "Provider=Search.CollatorDSO;Extended Properties='Application=Windows';"
            $conn.Open()
            try {
                $cmd = $conn.CreateCommand()
                $cmd.CommandTimeout = 5
                $cmd.CommandText = 'SELECT TOP 1 System.ItemUrl FROM SystemIndex'
                $result.usesSearch = ($null -ne $cmd.ExecuteScalar())
            } finally { $conn.Close() }
        } catch {}
    }
} catch {}

# --- Aparencia, hibernacao e HAGS (leituras de registro) ---
function Get-RegValueOrNull {
    param([string]$Path, [string]$Name)
    try { return (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}
$v = Get-RegValueOrNull 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
if ($null -ne $v) { $result.transparencyOn = ($v -eq 1) }
$v = Get-RegValueOrNull 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
if ($null -ne $v) { $result.hibernateEnabled = ($v -eq 1) }
# HwSchMode: 2 = ligado, 1 = desligado, ausente ($null) = padrao do driver
$result.hagsMode = Get-RegValueOrNull 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'

# --- Processos que mais usam CPU (tempo acumulado) e memoria agora ---
try {
    $groups = Get-Process -ErrorAction Stop | Where-Object { $_.ProcessName -ne 'Idle' } | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{
            name       = $_.Name
            cpuSeconds = [math]::Round([double](($_.Group | Measure-Object CPU -Sum).Sum), 0)
            memoryMB   = [math]::Round([double](($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0)
        }
    }
    $result.topApps = [ordered]@{
        byCpu    = @($groups | Sort-Object cpuSeconds -Descending | Select-Object -First 5)
        byMemory = @($groups | Sort-Object memoryMB -Descending | Select-Object -First 5)
    }
} catch {}

# --- Perfil por aplicativo: instalado, aberto agora e quanto esta usando ---
# running = $null quando a lista de processos nao pode ser lida.
try {
    $appProc = [ordered]@{ davinci = '^Resolve$'; premiere = '^Adobe Premiere Pro$'; capcut = '^CapCut$'; obs = '^obs(64|32)$' }
    $list = @()
    foreach ($k in $appProc.Keys) {
        $g = @($groups | Where-Object { $_.name -match $appProc[$k] })
        $running = $null
        if ($null -ne $result.topApps) { $running = ($g.Count -gt 0) }
        $list += [ordered]@{
            id         = $k
            installed  = [bool]$result.apps[$k]
            running    = $running
            cpuSeconds = [double](($g | Measure-Object cpuSeconds -Sum).Sum)
            memoryMB   = [double](($g | Measure-Object memoryMB -Sum).Sum)
        }
    }
    $result.appProfiles = $list
} catch {}

# --- Plano de energia ativo (so leitura) ---
try {
    $m = [regex]::Match((powercfg /getactivescheme 2>$null | Out-String), '([0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})')
    if ($m.Success) { $result.powerPlan = $m.Groups[1].Value.ToLower() }
} catch {}

# --- Utilitario do fabricante que gerencia energia/ventoinha ---
try {
    $tools = @()
    $vendorApps = [ordered]@{
        'PredatorSense'  = 'PredatorSense'
        'NitroSense'     = 'NitroSense'
        'Armoury Crate'  = 'Armoury\s?Crate'
        'Lenovo Vantage' = 'Lenovo\s?Vantage|LenovoCompanion'
        'MSI Center'     = 'MSI\s?Center'
    }
    $unknown = $false
    foreach ($k in $vendorApps.Keys) {
        $hit = Test-AppInstalled -NamePatterns @($vendorApps[$k]) -CommonPaths @()
        if ($hit) { $tools += $k }
        elseif ($null -eq $hit) { $unknown = $true }
    }
    if (Get-Service -Name ipfsvc, dptftcs -ErrorAction SilentlyContinue) { $tools += 'Intel Dynamic Tuning (DTT)' }
    # Lista vazia so quer dizer "nenhum" se deu para ler os programas
    # instalados. Leitura incompleta sem nenhum achado = desconhecido ($null),
    # e as regras pulam os ajustes finos de energia.
    if ($tools.Count -gt 0 -or -not $unknown) { $result.vendorPowerTool = $tools }
} catch {}

# --- Regras: o que sera pulado nesta maquina e por que (mesma funcao que o optimizer usa) ---
try {
    . (Join-Path $PSScriptRoot 'lib\rules.ps1')
    $rules = Get-MachineRules $result
    $result.skips = @($rules.skips)
    $result.notices = @($rules.notices)
} catch {}

$result | ConvertTo-Json -Compress -Depth 6
