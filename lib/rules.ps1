# Regras de seguranca dirigidas pelo perfil da maquina. Funcao pura: recebe o
# objeto devolvido pelo hardware-detect.ps1 e devolve o que deve ser pulado
# (skips) e o que deve ser avisado (notices). Usada em dois lugares com o
# mesmo resultado: o detector (para a interface mostrar ANTES de aplicar) e o
# optimizer.ps1 (para decidir de fato).
#
# Campo nulo = leitura falhou = desconhecido: sempre cai no lado seguro (pula).
# item '*' = o modulo inteiro.

function New-MachineRule {
    param([string]$Module, [string]$Item, [string]$Label, [string]$Reason)
    return [ordered]@{ module = $Module; item = $Item; label = $Label; reason = $Reason }
}

function Get-MachineRules {
    param($Machine)
    $skips = @()
    $notices = @()

    # Instabilidade recente bloqueia tudo que mexe em energia/CPU.
    $inst = $Machine.instability
    $unstable = $null
    if ($null -eq $inst -or $null -eq $inst.kernelPower41 -or $null -eq $inst.whea) {
        $unstable = 'Nao foi possivel ler o log de eventos para confirmar que a maquina esta estavel.'
    } elseif (([int]$inst.kernelPower41 + [int]$inst.whea) -gt 0) {
        $unstable = "Maquina instavel: $($inst.kernelPower41) reinicio(s) inesperado(s) (Kernel-Power 41) e $($inst.whea) evento(s) WHEA nos ultimos 30 dias. Resolva isso antes de mexer em energia/CPU."
    }
    if ($unstable) {
        $skips += New-MachineRule 'power' '*' 'Plano de energia' $unstable
        $skips += New-MachineRule 'priority' '*' 'Prioridade automatica de CPU' $unstable
    }

    $tools = $Machine.vendorPowerTool
    if ($null -eq $tools) {
        $skips += New-MachineRule 'power' 'settings' 'Ajustes finos de energia' 'Nao foi possivel verificar se ha utilitario do fabricante gerenciando energia; so o plano e selecionado.'
    } elseif (@($tools).Count -gt 0) {
        $skips += New-MachineRule 'power' 'settings' 'Ajustes finos de energia' "Utilitario do fabricante presente ($(@($tools) -join ', ')): ele manda em energia/ventoinha; so o plano e selecionado."
    }

    if ($Machine.isLaptop -ne $false) {
        $why = 'Notebook: a hibernacao protege o trabalho quando a bateria acaba.'
        if ($null -eq $Machine.isLaptop) { $why = 'Nao foi possivel confirmar que e um desktop; hibernacao mantida.' }
        $skips += New-MachineRule 'hibernation' '*' 'Desabilitar hibernacao' $why
    }

    if ($Machine.usesSearch -ne $false) {
        $skips += New-MachineRule 'services' 'WSearch' 'Servico de busca (WSearch)' 'A busca do Windows esta em uso (ou nao foi possivel confirmar o contrario); servico mantido.'
    }

    if ($Machine.transparencyOn -ne $false) {
        $skips += New-MachineRule 'registry' 'VisualFXSetting' 'Efeitos visuais (VisualFXSetting)' 'A aparencia esta personalizada (transparencia ligada ou nao confirmada); efeitos visuais mantidos.'
    }

    $mem = $Machine.memoryPressure
    if ($mem -and $mem.pagefileSystemManaged -eq $true) {
        $skips += New-MachineRule 'pagefile' '*' 'Memoria virtual (PageFile)' 'Ja esta gerenciado pelo sistema; nada a fazer.'
    }
    if ($mem -and $mem.resourceExhaustionEvents -gt 0) {
        $notices += "O Windows registrou $($mem.resourceExhaustionEvents) evento(s) de memoria virtual esgotada (2004) nos ultimos 30 dias: o limite de commit foi o problema. O PageFile deve ficar gerenciado pelo sistema, nunca com tamanho fixo."
    }

    if ($Machine.onBattery -eq $true) {
        $notices += 'Rodando na bateria: os ajustes de energia so valem na tomada (AC); nada e alterado para o modo bateria.'
    }

    if ($Machine.osFamily -eq 'win7') {
        $skips += New-MachineRule 'win11bloat' '*' 'Lixos do Windows 11' 'Sistema detectado: Windows 7/8.1 (este modulo aplica-se ao Windows 10/11).'
        $skips += New-MachineRule 'win11ai' '*' 'IA, Recall e Drivers do Update' 'Sistema detectado: Windows 7/8.1 (Recall e Windows Update moderno sao do Windows 10/11).'
    }

    return @{ skips = $skips; notices = $notices }
}
