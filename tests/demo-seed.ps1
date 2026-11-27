# Prepara o historico do modo de demonstracao: grava diarios reais, pelas
# funcoes de lib\journal.ps1, em <DemoDir>\journal, e aplica as mudancas de
# registro na chave de teste HKCU:\Software\FrameForgeTest (a unica que o modo
# de teste aceita; ele se recusa a ligar em processo elevado). Entradas de
# servico, energia e tarefa so sao GRAVADAS no diario, nunca aplicadas; o
# desfazer da demonstracao (tests\demo-undo.ps1) tambem nao as aplica.
#   -Clean apaga a chave de teste e a pasta do diario.
param(
    [Parameter(Mandatory = $true)][string]$DemoDir,
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\journal.ps1')
$key = 'HKCU:\Software\FrameForgeTest'
$jdir = Join-Path $DemoDir 'journal'

if ($Clean) {
    if (Test-Path $key) { Remove-Item $key -Recurse -Force }
    if (Test-Path $jdir) { Remove-Item $jdir -Recurse -Force }
    Write-Output 'limpo'
    exit 0
}

Enable-JournalTestMode -JournalDir $jdir
if (Test-Path $key) { Remove-Item $key -Recurse -Force }
New-Item -Path $key -Force | Out-Null
New-ItemProperty -Path $key -Name 'MenuShowDelay' -Value '400' -PropertyType String | Out-Null
New-ItemProperty -Path $key -Name 'AutoEndTasks' -Value '0' -PropertyType String | Out-Null
New-ItemProperty -Path $key -Name 'SystemResponsiveness' -Value 20 -PropertyType DWord | Out-Null
New-ItemProperty -Path $key -Name 'NetworkThrottlingIndex' -Value 10 -PropertyType DWord | Out-Null
New-ItemProperty -Path $key -Name 'GlobalUserDisabled' -Value 0 -PropertyType DWord | Out-Null
if (Test-Path $jdir) { Remove-Item $jdir -Recurse -Force }
New-Item -ItemType Directory -Path $jdir -Force | Out-Null

# --- Execucao 1 (20/11): registro, servicos, energia, tarefa e duas limpezas ---
Start-Journal -Path (Join-Path $jdir '000001-20261120-101500.json')
Set-JournalModule 'registry'
Set-RegTracked -Path $key -Name 'MenuShowDelay' -Value '0'
Set-RegTracked -Path $key -Name 'AutoEndTasks' -Value '1'
Set-RegTracked -Path $key -Name 'SystemResponsiveness' -Value 0 -Type DWord
Set-JournalModule 'services'
[void](Add-JournalEntry -Type 'service' -Target 'DiagTrack' -Before @{ startType = 'Automatic'; start = 2; delayedAutostart = 0; hasTrigger = $false } -After @{ startType = 'Disabled' })
[void](Add-JournalEntry -Type 'service' -Target 'XblGameSave' -Before @{ startType = 'Manual'; start = 3; delayedAutostart = 0; hasTrigger = $true } -After @{ startType = 'Disabled' })
Set-JournalModule 'power'
[void](Add-JournalEntry -Type 'powerscheme' -Target $script:FFHighPerfScheme -Before '381b4222-f694-41f0-9685-ff5bb260df2e' -After $script:FFHighPerfScheme)
$pt = $script:FFPowerTargets['VIDEOIDLE']
[void](Add-JournalEntry -Type 'power' -Target 'VIDEOIDLE' -Before @{ ac = 600; dc = 300 } -After @{ ac = 0; dc = 300 } -Data @{ scheme = $script:FFHighPerfScheme; subgroup = $pt.subgroup; setting = $pt.setting })
Set-JournalModule 'telemetry'
[void](Add-JournalEntry -Type 'task' -Target ($script:FFTelemetryTasks[0]) -Before 'Ready' -After 'Disabled' -Data @{ taskPath = (Split-Path $script:FFTelemetryTasks[0] -Parent) + '\'; taskName = (Split-Path $script:FFTelemetryTasks[0] -Leaf) })
Set-JournalModule 'temp'
Add-JournalNote -Target 'Arquivos temporarios' -Manual 'Arquivos apagados nao voltam.'
Set-JournalModule 'network'
Add-JournalNote -Target 'netsh int tcp set global' -Manual 'Para voltar ao padrao do Windows: netsh int tcp set global autotuninglevel=normal congestionprovider=default ecncapability=default rss=enabled'

# --- Execucao 2 (21/11): mexe de novo em AutoEndTasks (trava o item da execucao 1), uma falha ---
Start-Journal -Path (Join-Path $jdir '000002-20261121-183000.json')
Set-JournalModule 'registry'
Set-RegTracked -Path $key -Name 'AutoEndTasks' -Value '0'
Set-RegTracked -Path $key -Name 'NetworkThrottlingIndex' -Value 0xffffffff -Type DWord
Set-JournalModule 'background'
Set-RegTracked -Path $key -Name 'GlobalUserDisabled' -Value 1 -Type DWord
Set-JournalModule 'updates'
$failed = Add-JournalEntry -Type 'service' -Target 'wuauserv' -Before @{ startType = 'Automatic'; start = 2; delayedAutostart = 0; hasTrigger = $true } -After @{ startType = 'Manual' }
Set-JournalFailed $failed 'Acesso negado ao alterar o servico.'

# Diario que o servidor nao consegue ler: aparece como ilegivel, nunca vira comando.
[System.IO.File]::WriteAllText((Join-Path $jdir '000003-20261122-090000.json'), '{ isto nao e um diario', (New-Object System.Text.UTF8Encoding $false))
Write-Output 'semeado: 3 arquivos em journal\'
