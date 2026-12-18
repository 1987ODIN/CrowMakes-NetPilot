#requires -Version 5.1
param([switch]$SmokeTest)
$ErrorActionPreference='Stop'
trap {
    $msg=$_.Exception.Message + [Environment]::NewLine + $_.InvocationInfo.PositionMessage
    if($SmokeTest){throw $msg}
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($msg,'NetPilot - erro de arranque')
    exit 1
}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
if($SmokeTest){[Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::ThrowException)}
$psbin="$PSHOME\powershell.exe"
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(!$admin -and !$SmokeTest){
    Start-Process $psbin -Verb RunAs -WindowStyle Hidden -ArgumentList "-WindowStyle Hidden -NoProfile -STA -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    return
}
$guard=[Threading.Mutex]::new($false,'Local\CrowMakesNetPilot1')
try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
if(!$locked){[void][Windows.Forms.MessageBox]::Show('O NetPilot já está aberto.');return}
$root=Join-Path $env:LOCALAPPDATA 'CrowMakes\NetPilot'
[IO.Directory]::CreateDirectory($root)|Out-Null
$engine=Join-Path $PSScriptRoot 'Engine.ps1'
$script:exe=Join-Path $root 'Ookla-1.3.0\speedtest.exe'
$script:worker=$null
$script:closeAfter=$false
$script:resume=''
$script:report=''
$script:values=@(0,0,0)
$script:last=''
$script:task=''
$form=[Windows.Forms.Form]::new()
$form.Text='CrowMakes NetPilot   /   0.2.0 beta'
$form.ClientSize=[Drawing.Size]::new(1000,744)
$form.AutoScroll=$true
$form.AutoScaleMode='None'
$form.StartPosition='CenterScreen'
$form.BackColor='#0B1422'
$form.ForeColor='#EDF5FF'
$form.Font=[Drawing.Font]::new('Segoe UI',10)
function UI($type,$x,$y,$w,$h,$txt=''){
    $o=New-Object "System.Windows.Forms.$type"
    $o.SetBounds($x,$y,$w,$h)
    if($txt){$o.Text=$txt}
    $o.ForeColor='#EDF5FF'
    if($type -ne 'Label'){
        $o.BackColor='#192D44'
        if($type -eq 'Button'){$o.FlatStyle='Flat';$o.FlatAppearance.BorderSize=0;$o.Cursor='Hand'}
        if($type -eq 'ComboBox'){$o.DropDownStyle='DropDownList';$o.FlatStyle='Flat'}
    }
    $form.Controls.Add($o)
    return $o
}
function Note($msg){[Windows.Forms.MessageBox]::Show($form,$msg,'NetPilot')|Out-Null}
function Ask($msg){return ([Windows.Forms.MessageBox]::Show($form,$msg,'NetPilot','YesNo','Question') -eq 'Yes')}
$title=UI Label 24 12 460 40 'CrowMakes   /   NetPilot'
$title.Font=[Drawing.Font]::new('Segoe UI',19,[Drawing.FontStyle]::Bold)
$title.ForeColor='#58E4C0'
$setupBtn=UI Button 490 15 165 32 'Configurar ligação'
$setupBtn.add_Click({Wizard})
$folder=UI Button 663 15 145 32 'Resultados locais'
$chat=UI Button 816 15 160 32 'Copiar + ChatGPT'
$chat.Enabled=$false
$intro=UI Label 26 58 942 26 '1    Escolhe a ligação e procura o servidor mais estável antes de comparar os perfis.'
$ad=UI ComboBox 26 87 332 32
$find=UI Button 367 84 182 32 'Procurar servidor'
$find.BackColor='#116760'
$dest=UI ComboBox 558 87 310 32
$manual=UI Button 874 84 102 32 'Usar ID'
$cards=@(Get-NetAdapter -Physical|Where-Object Status -eq 'Up'|Sort-Object LinkSpeed -Descending)
if($SmokeTest -and !$cards.Count){$cards=@([pscustomobject]@{Name='Test';LinkSpeed='1 Gbps';InterfaceDescription='Simulation';ifIndex=999999;ReceiveLinkSpeed=1e9})}
foreach($a in $cards){[void]$ad.Items.Add("$($a.Name)  ·  $($a.LinkSpeed)  ·  $($a.InterfaceDescription)")}
if($cards.Count){$ad.SelectedIndex=0}
$ad.DropDownWidth=550

$names='DOWNLOAD   ·   Mbps','UPLOAD   ·   Mbps','CPU   ·   %'
$colors='#58E4C0','#67B5FF','#F9BC74'
$gauges=@()
foreach($i in 0..2){
    $g=UI Panel (26+320*$i) 129 310 158
    $g.Tag=$i
    $g.add_Paint({
        param($sender,$eventArgs)
        $n=[int]$sender.Tag
        $c=$eventArgs.Graphics
        $c.SmoothingMode='AntiAlias'
        $val=$script:values[$n]
        $max=if($n -eq 2){100}elseif($ad.SelectedIndex -lt 0){1000}else{[math]::Max(100.0,[double]$cards[$ad.SelectedIndex].ReceiveLinkSpeed/1e6)}
        $pct=[math]::Min(1.0,$val/$max)
        $pen=[Drawing.Pen]::new([Drawing.ColorTranslator]::FromHtml('#30475D'),8)
        $c.DrawArc($pen,65,21,180,180,180,180)
        $pen.Color=[Drawing.ColorTranslator]::FromHtml($colors[$n])
        if($pct -gt 0){$c.DrawArc($pen,65,21,180,180,180,[single](180*$pct))}
        $angle=[math]::PI*(1+$pct)
        $pen.Width=3
        $c.DrawLine($pen,155,111,[int](155+76*[math]::Cos($angle)),[int](111+76*[math]::Sin($angle)))
        $pen.Dispose()
        $fmt=[Drawing.StringFormat]::new()
        $fmt.Alignment='Center'
        $font=[Drawing.Font]::new('Segoe UI',18,[Drawing.FontStyle]::Bold)
        $c.DrawString(('{0:N1}' -f $val),$font,[Drawing.Brushes]::White,[single]155,[single]64,$fmt)
        $c.DrawString($names[$n],$form.Font,[Drawing.Brushes]::LightGray,[single]155,[single]125,$fmt)
        $font.Dispose();$fmt.Dispose()
    })
    $gauges+=$g
}
$line=UI Label 26 298 948 22 'Último teste   /   Ping —    Jitter em repouso —    Download —    Upload —'
$line.ForeColor='#58E4C0'
$hint=UI Label 26 321 950 26 'Jitter é a variação do atraso entre medições. Quanto menor, mais regular é a resposta. Os ponteiros mostram amostras locais.'
$hint.ForeColor='#ADC3DD'
$sel=UI ComboBox 26 357 345 34
$script:counts=@(5)
[void]$sel.Items.Add('Apenas TCP   ·   5 testes')
$sel.SelectedIndex=0
$go=UI Button 381 354 160 32 'Iniciar testes'
$go.BackColor='#116760'
$stop=UI Button 551 354 184 32 'Parar e repor'
$stop.BackColor='#813E48'
$restore=UI Button 745 354 231 32 'Recuperar após interrupção'
$state=UI Label 26 397 950 42 'Procurar servidor prepara automaticamente o Speedtest oficial da Ookla e verifica os ficheiros.'
$grid=UI DataGridView 26 441 950 165
$grid.ReadOnly=$true
$grid.AllowUserToAddRows=$false
$grid.RowHeadersVisible=$false
$grid.BackgroundColor='#102037'
$grid.DefaultCellStyle.BackColor='#162B40'
$grid.DefaultCellStyle.ForeColor='White'
$grid.AutoSizeColumnsMode='Fill'
foreach($name in 'Perfil','N','DL Mbps','UL Mbps','+ms','Jit. ms','CPU DL','CPU UL','Perdas','Pontos'){[void]$grid.Columns.Add($name,$name)}
$grid.Columns[0].FillWeight=260
$grid.Columns[1].FillWeight=42
$info=UI Label 26 622 950 26 'Perfis temporários   /   Mudam o Auto-Tuning TCP de todo o Windows. Parar ou fechar repõe o valor anterior.'
$game=UI TextBox 26 655 164 30 ''
$auto=UI Button 200 652 196 33 'Ativar por jogo'
$gaming=UI Button 406 652 175 33 'TCP   ·   Disabled'
$normal=UI Button 591 652 218 33 'Downloads   ·   Normal'
$ookla=UI Button 819 652 157 33 'Preparar Ookla'
$foot=UI Label 26 699 950 32 'Opcional: escreve o nome do jogo (ex. cs2.exe) e ativa para usar Disabled ao jogar e Normal ao sair.'
$foot.ForeColor='#ADC3DD'
$folder.add_Click({Start-Process explorer.exe -ArgumentList "`"$root`""})
$ookla.add_Click({Launch 'setup'})
$chat.add_Click({try{[Windows.Forms.Clipboard]::SetText($script:report);Start-Process 'https://chatgpt.com/';$state.Text='Relatório copiado. Cola com Ctrl+V, revê e envia se quiseres.'}catch{Note $_.Exception.Message}})
function Inspect-Card($card){
    $basePath=$root
    . $engine -mode library -root $basePath
    $nic=$card
    $ipv4=@(Get-NetIPAddress -InterfaceIndex $card.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue|Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
    $tcp=try{Read-Level}catch{''}
    $cfg=try{Read-Nic}catch{$null}
    $sets=@(Get-Plan $cfg)
    $infoTxt=if(!$sets.Count){'Sem moderação compatível. Apenas os cinco níveis TCP do Windows.'}elseif(!$cfg.Options.Count){'Moderação ligada e desligada. Sem taxas individuais disponíveis.'}else{"Moderação desligada e ligada com $($cfg.Options.Count) taxas: $($cfg.Options -join ', ')."}
    return @{Count=$sets.Count;Details=$infoTxt;TCP=$tcp;IP=($ipv4.Count -eq 1)}
}
function Plan-Menu($menu,$count){
    $menu.Items.Clear()
    [void]$menu.Items.Add('Apenas TCP   ·   5 testes')
    if($count -gt 0){
        [void]$menu.Items.Add("TCP × placa   ·   $(5*$count) testes")
        [void]$menu.Items.Add("TCP × placa   ·   3 rondas   ·   $(15*$count) testes")
        [void]$menu.Items.Add("Só placa   ·   3 rondas   ·   $(3*$count) testes")
        $menu.SelectedIndex=1
    }else{$menu.SelectedIndex=0}
}
function Refresh-Plans {
    $dest.Items.Clear()
    if($ad.SelectedIndex -lt 0){return}
    $script:cap=Inspect-Card $cards[$ad.SelectedIndex]
    $n=$script:cap.Count
    $script:counts=@(5,(5*$n),(15*$n),(3*$n))
    Plan-Menu $sel $n
    $state.Text=$script:cap.Details
}
function Wizard {
    $panel=[Windows.Forms.Form]::new()
    $panel.Text='NetPilot   /   Configuração inicial'
    $panel.StartPosition='CenterParent'
    $panel.ClientSize=[Drawing.Size]::new(700,510)
    $panel.FormBorderStyle='FixedDialog'
    $panel.MaximizeBox=$false
    $panel.ForeColor=$form.ForeColor
    $panel.BackColor=$form.BackColor
    $panel.Font=$form.Font
    function Part($kind,$x,$y,$w,$h,$caption){
        $q=New-Object "System.Windows.Forms.$kind"
        $q.SetBounds($x,$y,$w,$h)
        $q.ForeColor=$panel.ForeColor
        if($kind -ne 'Label'){$q.BackColor='#192D44';$q.FlatStyle='Flat'}
        if($kind -eq 'ComboBox'){$q.DropDownStyle='DropDownList'}
        $q.Text=$caption
        $panel.Controls.Add($q)
        return $q
    }
    $h1=Part Label 26 20 640 42 '1   Escolhe a tua placa de rede'
    $h1.Font=$title.Font
    $h1.ForeColor='#58E4C0'
    $choose=Part ComboBox 28 72 644 32 ''
    foreach($item in $ad.Items){[void]$choose.Items.Add($item)}
    $diag=Part Label 28 115 640 92 'Sem placa física ativa. Liga a rede e volta a abrir o NetPilot.'
    $h2=Part Label 28 212 640 28 '2   Escolhe o que comparar'
    $h2.ForeColor='#58E4C0'
    $plan=Part ComboBox 28 244 644 32 ''
    $amount=Part Label 28 284 644 52 ''
    $h3=Part Label 28 340 644 26 '3   Preparação automática'
    $h3.ForeColor='#58E4C0'
    $desc=Part Label 28 368 644 70 'O NetPilot prepara o CLI oficial da Ookla e procura um servidor. Lê os termos se aparecerem. Antes dos testes vais ver o servidor, o tráfego estimado e um pedido de confirmação. Evita transmissões e sessões remotas.'
    $later=Part Button 28 453 195 36 'Abrir só o painel'
    $startBtn=Part Button 235 453 437 36 'Continuar e procurar servidor'
    $startBtn.BackColor='#116760'
    $startBtn.Enabled=$false
    $later.DialogResult='Cancel'
    $startBtn.DialogResult='OK'
    $panel.CancelButton=$later
    $plan.add_SelectedIndexChanged({
        if($plan.SelectedIndex -ge 0){
            $num=$script:counts[$plan.SelectedIndex]
            $amount.Text="Cerca de $([math]::Round($num*2.2,1)) GB para $num testes. O volume real varia. As definições iniciais são repostas no fim."
        }
    })
    $choose.add_SelectedIndexChanged({
        if($choose.SelectedIndex -lt 0){return}
        if($ad.SelectedIndex -ne $choose.SelectedIndex){$ad.SelectedIndex=$choose.SelectedIndex}else{Refresh-Plans}
        Plan-Menu $plan $script:cap.Count
        $ipText=if($script:cap.IP){'IPv4 pronto'}else{'É necessário um único IPv4 ativo'}
        $tcpText=if($script:cap.TCP){"TCP atual  ·  $($script:cap.TCP)"}else{'Não foi possível ler o TCP do Windows'}
        $diag.Text="$ipText    /    $tcpText`r`n$($script:cap.Details)"
        $startBtn.Enabled=$script:cap.IP -and !!$script:cap.TCP
    })
    if($ad.SelectedIndex -ge 0){$choose.SelectedIndex=$ad.SelectedIndex}
    if($SmokeTest){
        $panel.Show()
        [Windows.Forms.Application]::DoEvents()
        if($choose.Items.Count -and !$plan.Items.Count){throw 'Empty plan menu'}
        $panel.Close()
        return
    }
    $answer=$panel.ShowDialog($form)
    if($plan.SelectedIndex -ge 0){$sel.SelectedIndex=$plan.SelectedIndex}
    $panel.Dispose()
    if($answer -eq 'OK'){Launch ([string]($sel.SelectedIndex+1))}
}

$ad.add_SelectedIndexChanged({Refresh-Plans})
function Busy($busy){
    foreach($b in $ad,$find,$dest,$sel,$go,$restore,$auto,$gaming,$normal,$game,$ookla,$manual){$b.Enabled=!$busy}
    $stop.Enabled=$busy
}
Busy $false
function Next-Step($requested,$pending,$selected){
    if($pending -and $requested -ne 'restore'){return 'restore'}
    if($requested -in '1','2','3','4' -and !$selected){return 'scan'}
    return $requested
}
function Show-Servers {
    $items=@(Get-Content "$root/servers" -Raw -Encoding UTF8|ConvertFrom-Json|ForEach-Object {$_})
    if(!$items.Count -or !$items[0].Id){throw 'Sem resultados. Usa o botão Usar ID.'}
    $script:servers=$items
    $dest.Items.Clear()
    foreach($sv in $items){
        $label="#$($sv.Id)  $($sv.Nome) · $($sv.Local)"
        if($null -ne $sv.TCPms){$label+=" · $($sv.TCPms) ms · MAD $($sv.MAD)"}
        [void]$dest.Items.Add($label)
    }
    $dest.DropDownWidth=600
    $dest.SelectedIndex=0
    $state.Text="Servidor selecionado · $($dest.Text)"
    if($null -eq $items[0].TCPms){$state.Text+="  |  Estabilidade não medida."}
}
function Launch($m){
    try{
        if($script:worker){return}
        if($ad.SelectedIndex -lt 0){Note 'Liga uma placa física e volta a abrir a aplicação.';return}
        $card=$cards[$ad.SelectedIndex]
        $idx=$card.ifIndex
        $sid=0
        $expected=0
        $proc=$game.Text.Trim() -replace '\.exe$',''
        $requested=$m
        $m=Next-Step $requested (Test-Path "$root/Pendente.json") ($dest.SelectedIndex -ge 0)
        if($m -eq 'restore' -and $requested -ne 'restore'){
            if(!(Ask 'Há uma reposição pendente. Recuperar agora e continuar depois de verificar as definições?')){return}
        }
        if($m -eq 'restore' -and !(Test-Path "$root/Pendente.json")){Note 'Sem recuperação pendente.';return}
        if($m -eq 'auto' -and $proc -notmatch '^[a-zA-Z0-9._ -]{1,60}$'){Note 'Indica o nome do jogo, sem a pasta.';return}
        if($m -ne 'auto'){$proc='cs2'}
        if($m -in 'setup','scan','manual'){
            if($m -eq 'manual'){
                Add-Type -AssemblyName Microsoft.VisualBasic
                $idText=[Microsoft.VisualBasic.Interaction]::InputBox('Indica o ID numérico do servidor Ookla. Exemplo para DIGI Lisboa: 60452','Servidor manual').Trim()
                if(!$idText){return}
                if($idText -notmatch '^[1-9][0-9]{0,8}$'){Note 'ID inválido.';return}
                $sid=[int]$idText
            }
            $notice="O NetPilot usa o CLI oficial da Ookla para uso pessoal, não comercial. Se necessário, descarrega-o diretamente da Ookla e verifica o SHA-256. Poderá abrir uma janela para reveres os termos. O CLI será executado com permissões de administrador."
            if($m -eq 'manual'){$notice+="`n`nUsar o servidor #$sid sem sondagem automática?"}elseif($m -eq 'scan'){$notice+="`n`nConsultar a Ookla e comparar até seis servidores?"}else{$notice+="`n`nPreparar o Speedtest?"}
            if(!(Ask $notice)){return}
            if($m -in 'scan','manual'){$dest.Items.Clear();Remove-Item "$root/servers" -ErrorAction SilentlyContinue}
        }elseif($m -in '1','2','3','4'){
            $sid=$script:servers[$dest.SelectedIndex].Id
            $expected=$script:counts[$sel.SelectedIndex]
            $gb=[math]::Round(2.2*$expected,1)
            $quality=if($null -eq $script:servers[$dest.SelectedIndex].TCPms){'Sem medição de estabilidade. Podes cancelar e escolher outro ID.'}else{'Selecionado por sondagem TCP.'}
            if(!(Ask "Servidor $sid. $quality`n$expected testes. Estimativa de $gb GB, variável com a ligação. Os testes saturam a rede e geram resultados na Ookla. Os testes da placa interrompem a ligação. Não uses durante uma transmissão ou sessão remota.`n`nIniciar e repor as definições no fim?")){return}
            $grid.Rows.Clear();$chat.Enabled=$false
        }elseif($m -ne 'restore'){
            if(!(Ask 'Aplicar o perfil temporário ao TCP global? Pode alterar a velocidade de todas as aplicações.')){return}
        }
        foreach($file in 'done','stop','live','ping','status','rank'){Remove-Item "$root/$file" -Force -ErrorAction SilentlyContinue}
        $script:resume=if($requested -ne $m){$requested}else{''}
        $script:task=$m
        foreach($gauge in $gauges){$gauge.Invalidate()}
        $script:last=''
        $script:values=@(0,0,0)
        $state.Text='A iniciar...'
        $arguments="-NoProfile -ExecutionPolicy Bypass -File `"$engine`" -root `"$root`" -mode $m -index $idx -exe `"$script:exe`" -game `"$proc`" -serverId $sid -expected $expected"
        $script:worker=Start-Process $psbin -ArgumentList $arguments -WindowStyle Hidden -PassThru -RedirectStandardError "$root/engine.err"
        Busy $true
    }catch{Note $_.Exception.Message}
}
$manual.add_Click({Launch 'manual'})
$find.add_Click({Launch 'scan'})
$auto.add_Click({Launch 'auto'})
$gaming.add_Click({Launch 'disabled'})
$normal.add_Click({Launch 'normal'})
$restore.add_Click({Launch 'restore'})
$go.add_Click({Launch ([string]($sel.SelectedIndex+1))})
function Halt {Set-Content "$root/stop" '1';$state.Text='A parar e a repor. Aguarda a confirmação.'}
$stop.add_Click({Halt})
$form.add_FormClosing({param($sender,$e)
    if($script:worker){$e.Cancel=$true;$script:closeAfter=$true;Halt}
})
function Finish {
    $script:worker.WaitForExit()
    $code=$script:worker.ExitCode
    if(Test-Path "$root/done"){$code=0}else{$code=1}
    $script:values=@(0,0,0)
    foreach($gauge in $gauges){$gauge.Invalidate()}
    $script:worker=$null
    Busy $false
    if($code -ne 0){
        $errors=@(Get-Content "$root/status" -ErrorAction SilentlyContinue|Where-Object {$_ -like 'ERRO*'})
        if($errors.Count){$state.Text=$errors[-1]}else{$state.Text='Operação interrompida. Verifica engine.err nos resultados locais.'}
        if(Test-Path "$root/Pendente.json"){$script:closeAfter=$false;Note 'Reposição por verificar. Seleciona a placa original e usa Recuperar após interrupção.'}
        if($script:task -eq 'scan'){$state.Text+='  |  Podes indicar o servidor em Usar ID.'}
    }elseif($script:task -in 'scan','manual'){
        Show-Servers
    }elseif($script:task -eq 'restore'){
        if(Test-Path "$root/Pendente.json"){$state.Text='Recuperação incompleta. Verifica engine.err.';return}
        $state.Text='Configuração reposta. Podes iniciar os testes.'
    }
    $next=$script:resume
    $script:resume=''
    if($next -and $code -eq 0 -and !$script:closeAfter -and !(Test-Path "$root/stop")){
        Launch $next
        return
    }
    if($script:task -in '1','2','3','4' -and (Test-Path "$root/rank")){
        $rank=@(Get-Content "$root/rank" -Raw|ConvertFrom-Json|ForEach-Object {$_})
        foreach($r in $rank){
            [void]$grid.Rows.Add([object[]]@($r.Perfil,$r.N,$r.Down,$r.Up,$r.Extra,$r.JitterMax,$r.CPUDL,$r.CPUUL,$r.Perdas,$r.Pontos))
        }
        $need=$script:counts[$sel.SelectedIndex]
        if($script:task -in '3','4'){$need=$need/3}
        $ok=$code -eq 0 -and !(Test-Path "$root/stop") -and $rank.Count -ge $need -and !$rank[0].Perdas -and !$rank[0].SemDados
        if($ok){
            $state.Text="Melhor pontuação de rede nesta série: $($rank[0].Perfil)  ·  $($rank[0].Pontos)/100. Compara também o CPU. Perfil original reposto."
        }elseif(!$code){$state.Text='Resultados parciais ou perdas por verificar. Sem recomendação automática.'}
        $script:report="Analisa estes dados do NetPilot. Compara latência sob carga, jitter, velocidade, perdas, CPU e OBS. Recomenda perfis para jogos, transmissão e downloads. Explica limitações, sobretudo com N=1. Extra é o maior aumento de latência, em ms. Down/Up em Mbps. Perdas conta testes com perda, SemDados conta medições em falta. Valores CPU em %. Série utilizável para classificação: $ok.`r`n"+(($rank|Select-Object Perfil,N,Down,Up,Idle,PingDL,PingUL,Extra,JitterMax,Perdas,SemDados,CPUBase,CPUDL,CPUUL,OBSUL,DPCUL,IRQUL,Pontos|ConvertTo-Csv -NoTypeInformation) -join "`r`n")
        $chat.Enabled=$true
    }
    if($script:closeAfter){$form.Close()}
    elseif($script:task -eq 'restore' -and !$code){Wizard}
}
$timer=[Windows.Forms.Timer]::new()
$timer.Interval=500
$timer.add_Tick({
    if(!$script:worker){return}
    try{
        $msg=Get-Content "$root/status" -Tail 1 -ErrorAction SilentlyContinue
        if($msg -and $msg -ne $script:last){$script:last=$msg;$state.Text=$msg}
        $live=Get-Content "$root/live" -Tail 1 -ErrorAction SilentlyContinue
        if($live){
            $parts=$live -split '\|'
            if($parts.Count -eq 4){
                $script:values=@([double]$parts[0],[double]$parts[1],[double]$parts[2])
                foreach($g in $gauges){$g.Invalidate()}
            }
        }
        $txt=Get-Content "$root/ping" -Tail 1 -ErrorAction SilentlyContinue
        if($txt){
            $a=$txt -split '\|'
            $line.Text="Último teste   /   Ping $($a[0]) ms     ·     Jitter em repouso $($a[1]) ms     ·     Download $($a[2]) ms     ·     Upload $($a[3]) ms"
        }
        if($script:worker.HasExited){Finish}
    }catch{$state.Text=$_.Exception.Message}
})
if($SmokeTest){
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    $script:values=@(100,300,50)
    $img=[Drawing.Bitmap]::new($form.Width,$form.Height)
    $form.DrawToBitmap($img,$form.ClientRectangle)
    Wizard
    Plan-Menu $sel 0
    if($sel.Items.Count -ne 1){throw 'TCP fallback'}
    Plan-Menu $sel 2
    if($sel.Items.Count -ne 4 -or $sel.Items[1] -notlike '*10 testes'){throw 'On off plan'}
    Plan-Menu $sel 7
    if($sel.Items[1] -notlike '*35 testes' -or $sel.Items[2] -notlike '*105 testes'){throw 'Full matrix'}
    Write-Host 'Wizard, TCP fallback and 10/35/105 plans OK'
    if($gauges.Count -ne 3 -or $grid.Columns.Count -ne 10 -or $sel.Items.Count -ne 4){throw 'Incomplete form'}
    if((Next-Step '1' $true $false) -ne 'restore' -or (Next-Step '1' $false $false) -ne 'scan' -or (Next-Step '1' $false $true) -ne '1'){throw 'Invalid order'}
    $root=Join-Path $env:TEMP ([guid]::NewGuid().ToString())
    [void][IO.Directory]::CreateDirectory($root)
    try{
        '[{"Id":60452,"Nome":"DIGI","Local":"Lisboa","TCPms":1.5,"MAD":0.1},{"Id":1249,"Nome":"NOS","Local":"Lisboa"}]'|Set-Content "$root/servers"
        Show-Servers
        if($dest.SelectedIndex -ne 0 -or $dest.Items.Count -ne 2 -or $script:servers[0].Id -ne 60452){throw 'Automatic selection failed'}
        '{"Id":1249,"Nome":"Manual","Local":"ID"}'|Set-Content "$root/servers"
        Show-Servers
        if($dest.SelectedIndex -ne 0 -or $dest.Items.Count -ne 1 -or $script:servers[0].Id -ne 1249){throw 'Manual selection failed'}
        Write-Host 'Recovery routing, automatic and manual server selection OK'
    }finally{Remove-Item $root -Recurse -Force}
    $img.Dispose()
    $form.Close()
    $guard.ReleaseMutex()
    $guard.Dispose()
    Write-Host 'NetPilot window, controls and gauge rendering OK'
    return
}
if(Test-Path "$root/Pendente.json"){
    $form.add_Shown({
        $state.Text='A sessão anterior ficou interrompida. Recupera as definições antes de continuar.'
        if(Ask 'Foi detetada uma sessão interrompida. Repor as definições anteriores agora?'){Launch 'restore'}
    })
 }else{$form.add_Shown({Wizard})}
$timer.Start()
try{[void]$form.ShowDialog()}finally{$timer.Stop();$guard.ReleaseMutex();$guard.Dispose()}
