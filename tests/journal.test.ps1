# Teste do diario/desfazer. Roda sem admin e so toca a chave de teste
# HKCU:\Software\FrameForgeTest (apagada no fim) e um diario temporario.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
# Sai com codigo 1 se qualquer afirmacao falhar.

. (Join-Path $PSScriptRoot '..\lib\journal.ps1')
. (Join-Path $PSScriptRoot '..\lib\rules.ps1')

$key = 'HKCU:\Software\FrameForgeTest'
$journal = Join-Path $env:TEMP ("frameforge-journal-test-" + [guid]::NewGuid().ToString('N') + '.json')
$jdir = Join-Path $env:TEMP ("frameforge-journal-dir-" + [guid]::NewGuid().ToString('N'))
$script:fails = 0

function Assert {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { Write-Output "PASS  $Message" }
    else { Write-Output "FAIL  $Message"; $script:fails++ }
}

function Read-Entries {
    return @((Get-Content -LiteralPath $journal -Raw -Encoding UTF8 | ConvertFrom-Json).entries)
}

try {
    # A chave de teste so entra na lista fechada com o modo de teste ligado
    # (que se recusa a ligar em processo elevado).
    Enable-JournalTestMode -JournalDir (Split-Path -Parent $journal)
    if (Test-Path $key) { Remove-Item $key -Recurse -Force }
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name 'Existing' -Value 'original' -PropertyType String | Out-Null
    New-ItemProperty -Path $key -Name 'Bin' -Value ([byte[]](1, 2, 255)) -PropertyType Binary | Out-Null
    New-ItemProperty -Path $key -Name 'Multi' -Value ([string[]]('a')) -PropertyType MultiString | Out-Null
    New-ItemProperty -Path $key -Name 'Same' -Value 7 -PropertyType DWord | Out-Null
    New-ItemProperty -Path $key -Name 'Startup' -Value 'app.exe /bg' -PropertyType String | Out-Null

    Start-Journal -Path $journal
    Set-JournalModule 'test'
    Assert (-not (Test-Path $journal)) 'diario nao e criado antes da primeira mudanca'

    # --- aplicar ---
    Set-RegTracked -Path $key -Name 'Existing' -Value 42 -Type DWord       # existente, muda valor E tipo
    Set-RegTracked -Path $key -Name 'Missing' -Value 1                      # inexistente
    Set-RegTracked -Path $key -Name 'Bin' -Value ([byte[]](9, 9)) -Type Binary
    Set-RegTracked -Path $key -Name 'Multi' -Value ([string[]]('x', 'y')) -Type MultiString
    Set-RegTracked -Path $key -Name 'Wide' -Value 0xffffffff -Type DWord    # mesmo literal do optimizer
    Set-RegTracked -Path $key -Name 'Same' -Value 7                         # ja no alvo: nao registra
    Set-RegTracked -Path "$key\NoSuchSubKey" -Name 'X' -Value 1             # chave ausente sem -CreateKey
    Set-RegTracked -Path "$key\Sub" -Name 'Y' -Value 'txt' -CreateKey       # cria a chave
    Set-JournalModule 'startup'
    Remove-RegTracked -Path $key -Name 'Startup'
    Set-JournalModule 'test'
    Add-JournalNote -Target 'limpeza' -Manual 'arquivos apagados nao voltam'

    $s = Get-RegState $key 'Existing'
    Assert ($s.kind -eq 'DWord' -and $s.value -eq 42) 'aplicado: Existing virou DWord 42'
    Assert ((Get-RegState $key 'Missing').value -eq 1) 'aplicado: Missing criado com 1'
    Assert ((Get-RegState $key 'Wide').value -eq -1) 'aplicado: 0xffffffff gravado como DWord'
    Assert (-not (Get-RegState $key 'Startup').exists) 'aplicado: Startup removido'
    Assert (-not (Test-Path "$key\NoSuchSubKey")) 'chave ausente sem -CreateKey nao e criada'
    Assert ((Get-RegState "$key\Sub" 'Y').value -eq 'txt') 'aplicado: -CreateKey criou a chave e o valor'
    Assert ((Get-RegState $key 'Same').value -eq 7) 'New-Item nao apagou valores vizinhos da chave'

    $entries = Read-Entries
    Assert ($entries.Count -eq 8) "diario tem 8 entradas (tem $($entries.Count)): valor ja no alvo e chave ausente nao entram"
    Assert ($entries[0].module -eq 'test' -and $entries[0].type -eq 'reg' -and $entries[0].before.value -eq 'original' -and $entries[0].before.kind -eq 'String' -and $entries[0].after.value -eq 42 -and $entries[0].time) 'entrada tem modulo, tipo, alvo, antes, depois e hora'
    Assert ($entries[1].before.exists -eq $false) 'entrada do inexistente registra "nao existia"'
    Assert (@($entries | Where-Object { -not $_.reversible }).Count -eq 1) 'acao sem volta fica marcada como nao reversivel'

    # --- desfazer so um modulo ---
    $r = Undo-Journal -Path $journal -Module 'startup'
    Assert ($r.restored -eq 1 -and (Get-RegState $key 'Startup').value -eq 'app.exe /bg') 'desfazer -Module startup restaurou so o item de inicializacao'
    Assert ((Get-RegState $key 'Existing').value -eq 42) 'desfazer -Module nao tocou os outros modulos'

    # --- desfazer tudo ---
    $r = Undo-Journal -Path $journal
    $s = Get-RegState $key 'Existing'
    Assert ($s.exists -and $s.kind -eq 'String' -and $s.value -eq 'original') 'desfeito: Existing voltou ao valor E tipo originais (String "original")'
    Assert (-not (Get-RegState $key 'Missing').exists) 'desfeito: Missing (nao existia) foi removido'
    $s = Get-RegState $key 'Bin'
    Assert ($s.kind -eq 'Binary' -and (($s.value -join ',') -eq '1,2,255')) 'desfeito: Binary voltou byte a byte'
    $s = Get-RegState $key 'Multi'
    Assert ($s.kind -eq 'MultiString' -and @($s.value).Count -eq 1 -and @($s.value)[0] -eq 'a') 'desfeito: MultiString de 1 item voltou como lista'
    Assert (-not (Get-RegState $key 'Wide').exists) 'desfeito: Wide removido'
    Assert (-not (Get-RegState "$key\Sub" 'Y').exists) 'desfeito: valor da chave criada foi removido'
    Assert ($r.restored -eq 6 -and $r.failed -eq 0 -and $r.manual -eq 1) "resumo: 6 restaurados, 0 falhas, 1 sem desfazer automatico (veio $($r.restored)/$($r.failed)/$($r.manual))"

    # --- idempotencia ---
    Set-ItemProperty -Path $key -Name 'Existing' -Value 'mexido depois'
    $r = Undo-Journal -Path $journal
    Assert ($r.restored -eq 0 -and $r.failed -eq 0) 'segundo desfazer nao restaura nada de novo'
    Assert ((Get-RegState $key 'Existing').value -eq 'mexido depois') 'segundo desfazer nao sobrescreve mudanca feita depois'

    # --- parser do powercfg /qh (texto fixo, nao chama powercfg) ---
    $en = "Power Scheme GUID: 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c  (High performance)`n  Subgroup GUID: 54533251-82be-4824-96c1-47b60b740d00  (Processor power management)`n    Power Setting GUID: bc5038f7-23e0-4960-96da-33abaf5935ec  (Maximum processor state)`n      Minimum Possible Setting: 0x00000000`n      Maximum Possible Setting: 0x00000064`n      Possible Settings increments: 0x00000001`n    Current AC Power Setting Index: 0x00000064`n    Current DC Power Setting Index: 0x00000032"
    $q = ConvertFrom-PowerQuery $en
    Assert ($q.scheme -eq '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' -and $q.subgroup -eq '54533251-82be-4824-96c1-47b60b740d00' -and $q.setting -eq 'bc5038f7-23e0-4960-96da-33abaf5935ec' -and $q.ac -eq 100 -and $q.dc -eq 50) 'powercfg /qh em ingles: GUIDs e indices AC=100 DC=50'
    $pt = "GUID do Esquema de Energia: 381b4222-f694-41f0-9685-ff5bb260df2e  (Equilibrado)`n  GUID do Subgrupo: 238c9fa8-0aad-41ed-83f4-97be242c8f20  (Suspender)`n    GUID da Configuracao de Energia: 29f6c1db-86da-48c5-9fdb-f2b67b1f44da  (Suspender apos)`n      Configuracao Minima Possivel: 0x00000000`n      Configuracao Maxima Possivel: 0xffffffff`n    Indice de Configuracao de Energia AC Atual: 0x00000708`n    Indice de Configuracao de Energia DC Atual: 0x00000384"
    $q = ConvertFrom-PowerQuery $pt
    Assert ($q.setting -eq '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' -and $q.ac -eq 1800 -and $q.dc -eq 900) 'powercfg /qh em portugues: indices AC=1800 DC=900'
    Assert ($null -eq (ConvertFrom-PowerQuery 'Parametros invalidos')) 'powercfg /qh ilegivel devolve nulo (ajuste nao e aplicado)'

    # --- regras de seguranca (funcao pura) ---
    $safe = Get-MachineRules $null
    $mods = @($safe.skips | ForEach-Object { "$($_.module)/$($_.item)" })
    Assert (($mods -contains 'power/*') -and ($mods -contains 'hibernation/*') -and ($mods -contains 'services/WSearch') -and ($mods -contains 'registry/VisualFXSetting')) 'perfil desconhecido cai no lado seguro (pula energia, hibernacao, WSearch, efeitos visuais)'
    $desktop = @{ isLaptop = $false; onBattery = $false; usesSearch = $false; transparencyOn = $false; vendorPowerTool = @(); instability = @{ kernelPower41 = 0; whea = 0 }; memoryPressure = @{ resourceExhaustionEvents = 0; pagefileSystemManaged = $false } }
    $ok = Get-MachineRules $desktop
    Assert (@($ok.skips).Count -eq 0 -and @($ok.notices).Count -eq 0) 'desktop estavel, sem busca/transparencia/utilitario: nada e pulado'
    $desktop.vendorPowerTool = $null
    $mods = @((Get-MachineRules $desktop).skips | ForEach-Object { "$($_.module)/$($_.item)" })
    Assert (($mods -contains 'power/settings') -and ($mods -notcontains 'power/*')) 'utilitario do fabricante desconhecido (leitura falhou): ajustes finos de energia sao pulados, o plano nao'
    $desktop.vendorPowerTool = @()
    $desktop.instability.whea = 3
    $desktop.memoryPressure.resourceExhaustionEvents = 2
    $bad = Get-MachineRules $desktop
    $mods = @($bad.skips | ForEach-Object { "$($_.module)/$($_.item)" })
    Assert (($mods -contains 'power/*') -and ($mods -contains 'priority/*') -and @($bad.notices).Count -eq 1) 'WHEA recente bloqueia energia/CPU; eventos 2004 geram aviso do limite de commit'

    # --- desfazer UM item (-Index) e a ordem entre execucoes ---
    # Duas execucoes numa pasta propria: a 1 muda A e B, a 2 muda A de novo.
    New-Item -ItemType Directory -Path $jdir | Out-Null
    Enable-JournalTestMode -JournalDir $jdir
    Set-ItemProperty -Path $key -Name 'A' -Value 1 -Type DWord
    Set-ItemProperty -Path $key -Name 'B' -Value 1 -Type DWord
    Start-Journal
    Set-JournalModule 'test'
    Set-RegTracked -Path $key -Name 'A' -Value 2
    Set-RegTracked -Path $key -Name 'B' -Value 2
    Add-JournalNote -Target 'limpeza' -Manual 'nao volta'
    $run1 = $script:FFJournalPath
    Start-Journal
    Set-RegTracked -Path $key -Name 'A' -Value 3
    $run2 = $script:FFJournalPath
    Assert ((Split-Path $run1 -Leaf) -match '^000001-' -and (Split-Path $run2 -Leaf) -match '^000002-') 'duas execucoes geram dois diarios numerados em ordem'

    $r = Undo-Journal -Path $run1 -Index 1
    $e1 = @((Get-Content -LiteralPath $run1 -Raw -Encoding UTF8 | ConvertFrom-Json).entries)
    Assert ($r.restored -eq 1 -and (Get-RegState $key 'B').value -eq 1 -and (Get-RegState $key 'A').value -eq 3) '-Index 1 desfaz so aquele item (B voltou, A intocado)'
    Assert ($e1[1].undone -eq $true -and $e1[0].undone -eq $false -and $e1[2].undone -eq $false) '-Index marca so aquele item como desfeito no diario'

    $r = Undo-Journal -Path $run1 -Index 0
    Assert ($r.restored -eq 0 -and $r.refused -eq 1 -and (Get-RegState $key 'A').value -eq 3) 'item cujo alvo foi alterado de novo por execucao mais nova e recusado (A continua 3)'
    Assert ("$($r.messages)" -match '000002-') 'a recusa diz qual execucao mais nova precisa ser desfeita antes'
    $r = Undo-Journal -Path $run1
    Assert ($r.restored -eq 0 -and $r.refused -eq 1 -and (Get-RegState $key 'A').value -eq 3) 'desfazer a execucao antiga inteira tambem nao passa por cima da mais nova'

    $r = Undo-Journal -Path $run1 -Index 7
    Assert ($r.restored -eq 0 -and $r.failed -eq 1) '-Index fora do diario: falha relatada, nada restaurado'
    $r = Undo-Journal -Path $run1 -Index 1
    Assert ($r.restored -eq 0 -and $r.failed -eq 0 -and $r.refused -eq 0) '-Index de item ja desfeito nao faz nada'

    $r = Undo-Journal -Path $run2 -Index 0
    Assert ($r.restored -eq 1 -and (Get-RegState $key 'A').value -eq 2) 'desfeita a mais nova, A volta ao valor da execucao anterior (2)'
    $r = Undo-Journal -Path $run1 -Index 0
    Assert ($r.restored -eq 1 -and (Get-RegState $key 'A').value -eq 1) 'agora o item antigo desfaz: A volta ao original (1)'

    # Mesmo alvo duas vezes no mesmo diario: o item mais antigo espera o mais novo.
    Start-Journal
    Set-RegTracked -Path $key -Name 'A' -Value 5
    Set-RegTracked -Path $key -Name 'A' -Value 6
    $run3 = $script:FFJournalPath
    $r = Undo-Journal -Path $run3 -Index 0
    Assert ($r.refused -eq 1 -and (Get-RegState $key 'A').value -eq 6) 'no mesmo diario, item antigo do mesmo alvo e recusado enquanto o mais novo esta pendente'
    $r = Undo-AllJournals
    Assert ($r.failed -eq 0 -and $r.refused -eq 0 -and (Get-RegState $key 'A').value -eq 1) 'desfazer tudo continua indo da mais nova para a mais antiga (A = 1)'

    # --- simulacao: mesma decisao, nenhuma escrita ---
    $filesBefore = @(Get-ChildItem -LiteralPath $jdir -Filter '*.json').Count
    Enable-JournalDryRun
    Set-JournalModule 'test'
    Set-RegTracked -Path $key -Name 'A' -Value 9
    Set-RegTracked -Path $key -Name 'Novo' -Value 1
    Set-RegTracked -Path $key -Name 'B' -Value 1          # ja no alvo: nao conta
    Remove-RegTracked -Path $key -Name 'B'
    Add-JournalNote -Target 'limpeza' -Manual 'nao volta'
    $sim = @($script:FFJournalEntries)
    Assert ((Get-RegState $key 'A').value -eq 1 -and -not (Get-RegState $key 'Novo').exists -and (Get-RegState $key 'B').value -eq 1) 'simulacao: nenhum valor de registro mudou'
    Assert (@(Get-ChildItem -LiteralPath $jdir -Filter '*.json').Count -eq $filesBefore -and $null -eq $script:FFJournalPath) 'simulacao: nenhum diario gravado nem aberto (a pasta protegida nem chega a ser criada)'
    Assert ($sim.Count -eq 4 -and $sim[0].before.value -eq 1 -and $sim[0].after.value -eq 9 -and $sim[3].type -eq 'manual') "simulacao: as 4 mudancas que seriam feitas ficam na memoria, com antes e depois (tem $($sim.Count))"
    Disable-JournalDryRun
    Start-Journal
    Set-RegTracked -Path $key -Name 'A' -Value 9
    Assert ((Get-RegState $key 'A').value -eq 9) 'simulacao desligada: volta a aplicar de verdade'
}
finally {
    Disable-JournalDryRun
    Disable-JournalTestMode
    if (Test-Path $key) { Remove-Item $key -Recurse -Force }
    if (Test-Path $journal) { Remove-Item $journal -Force }
    if (Test-Path -LiteralPath $jdir) { Remove-Item -LiteralPath $jdir -Recurse -Force }
}

Assert (-not (Test-Path $key)) 'chave de teste removida'
if ($script:fails -gt 0) { Write-Output "$($script:fails) FALHA(S)"; exit 1 }
Write-Output 'TODOS OS TESTES PASSARAM'
exit 0
