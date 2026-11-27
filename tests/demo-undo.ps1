# Desfazer do modo de demonstracao do servidor (node server.js --demo <pasta>).
# Liga o modo de teste do diario, que so aceita a chave HKCU:\Software\FrameForgeTest
# e se recusa a ligar em processo elevado. Nunca e chamado fora da demonstracao:
# o desfazer de verdade e o optimizer.ps1 -Undo.
param(
    [Parameter(Mandatory = $true)][string]$JournalDir,
    [Parameter(Mandatory = $true)][string]$LogFile,
    [string]$Journal,
    [int]$Entry = -1
)

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($LogFile, "", $utf8NoBom)
function Send-Status {
    param($Message)
    [System.IO.File]::AppendAllText($LogFile, "[STATUS:$Message]`n", $utf8NoBom)
}

try {
    . (Join-Path $PSScriptRoot '..\lib\journal.ps1')
    Enable-JournalTestMode -JournalDir $JournalDir
    # Na demonstracao o diario traz tambem servico, energia e tarefa (so gravados
    # por tests\demo-seed.ps1, nunca aplicados). Estas funcoes tomam o lugar dos
    # comandos de verdade DENTRO deste processo: desfazer esses itens e simulado e
    # nada fora da chave de teste e tocado.
    function Set-Service { }
    function Start-Service { }
    function Stop-Service { }
    function Enable-ScheduledTask { }
    function Disable-ScheduledTask { }
    function Register-ScheduledTask { }
    function Unregister-ScheduledTask { }
    function powercfg { $global:LASTEXITCODE = 0 }
    function sc.exe { $global:LASTEXITCODE = 0 }
    if ($Journal) {
        $r = Undo-Journal -Path $Journal -Index $Entry
        $r.runs = 1
    } else {
        $r = Undo-AllJournals
    }
    foreach ($m in $r.messages) { Send-Status $m }
    if (($r.restored + $r.failed + $r.manual + $r.refused) -eq 0) {
        Send-Status "Nenhuma mudanca pendente no diario: nada a desfazer."
    } else {
        Send-Status "Desfazer concluido: $($r.restored) item(ns) restaurado(s), $($r.failed) falha(s), $($r.refused) recusado(s), $($r.manual) sem desfazer automatico."
    }
    exit 0
} catch {
    [System.IO.File]::AppendAllText($LogFile, "[ERROR:$($_.Exception.Message)]`n", $utf8NoBom)
    exit 1
}
