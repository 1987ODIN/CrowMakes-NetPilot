param([switch]$detailed,[string]$driverOn='',[string]$driverRate='',[string]$cardGuid='',[int]$expected=0,[string]$root,[string]$mode,[int]$index,[string]$exe,[int]$serverId=0)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$levels='disabled','highlyrestricted','restricted','normal','experimental'
$backup=Join-Path $root 'Pendente.json'
$net=Join-Path $env:SystemRoot 'System32\netsh.exe'
function Status($msg){Add-Content "$root/status" $msg -Encoding UTF8}
function Read-Level {
    $out=& $net int tcp show global
    if($LASTEXITCODE -ne 0){throw 'Falhou a leitura TCP'}
    $line=@($out | Where-Object {$_ -match '(?i)auto.?tun|ajuste autom|auto.?ajust'})
    if($line.Count -ne 1 -or $line[0] -notmatch ':\s*(disabled|highlyrestricted|restricted|normal|experimental)\s*$'){throw 'Nivel TCP desconhecido. Verifica netsh int tcp show global.'}
    return $Matches[1].ToLowerInvariant()
}
function Set-Level($level){
    if($level -notin $levels){throw 'Nivel invalido'}
    if((Read-Level) -ne $level){
        & $net int tcp set global "autotuninglevel=$level" | Out-Host
        if($LASTEXITCODE -ne 0 -or (Read-Level) -ne $level){throw "Falha ao aplicar $level"}
    }
}
function Read-Nic {
    $all=@(Get-NetAdapterAdvancedProperty -Name ([WildcardPattern]::Escape($nic.Name)) -AllProperties)
    $flag=@($all | Where-Object RegistryKeyword -eq '*InterruptModeration')
    $rate=@($all | Where-Object { $_.RegistryKeyword -in 'ITR','InterruptModerationRate','*InterruptModerationRate' -or $_.DisplayName -match 'Interrupt Moderation Rate|Taxa de modera' })
    if($flag.Count -ne 1 -or [string]$flag[0].RegistryValue[0] -notin '0','1'){throw 'Sem interruptor de moderacao reconhecido.'}
    $cfg=[pscustomobject]@{On=[string]$flag[0].RegistryValue[0];Rate='';Key='';Label='Original';Options=@();Values=@()}
    if($rate.Count -eq 1){
        $r=$rate[0]
        $names=@($r.ValidDisplayValues)
        $codes=@($r.ValidRegistryValues)
        $current=[string]$r.RegistryValue[0]
        if($names.Count -and $names.Count -eq $codes.Count -and $current -in $codes -and !@($codes|Where-Object {$_ -notmatch '^[0-9]+$'}).Count){
            $cfg.Rate=$current
            $cfg.Key=$r.RegistryKeyword
            $cfg.Label=$r.DisplayValue
            $cfg.Options=$names
            $cfg.Values=$codes
        }
    }
    return $cfg
}
function Get-Plan($cfg){
    $variants=@()
    if($null -ne $cfg){
        $variants+=@{Name='Moderacao desativada';On='0';Rate=$cfg.Rate}
        if(!$cfg.Options.Count){$variants+=@{Name='Moderacao ativa';On='1';Rate=''}}
        for($i=0;$i -lt $cfg.Options.Count;$i++){
            $variants+=@{Name="Ativa - $($cfg.Options[$i])";On='1';Rate=[string]$cfg.Values[$i]}
        }
    }
    return $variants
}
function Wait-Link {
    for($i=0;$i -lt 30;$i++){
        $a=Get-NetAdapter -InterfaceIndex $nic.ifIndex -ErrorAction SilentlyContinue
        if($a -and $a.Status -eq 'Up' -and (Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})){return}
        Start-Sleep 2
    }
    throw 'Sem ligacao IPv4 apos 60 segundos.'
}
function Set-Nic($on,$rate){
    $s=Read-Nic
    if($s.On -eq $on -and $s.Rate -eq $rate){return}
    if($on -notin '0','1' -or ($rate -ne '' -and $rate -notin $s.Values) -or ($rate -eq '' -and $s.Rate -ne '')){throw 'Valor de placa invalido'}
    if($s.Rate -ne $rate){Set-NetAdapterAdvancedProperty -Name ([WildcardPattern]::Escape($nic.Name)) -RegistryKeyword $s.Key -RegistryValue $rate -NoRestart}
    if($s.On -ne $on){Set-NetAdapterAdvancedProperty -Name ([WildcardPattern]::Escape($nic.Name)) -RegistryKeyword '*InterruptModeration' -RegistryValue $on -NoRestart}
    Restart-NetAdapter -Name ([WildcardPattern]::Escape($nic.Name)) -Confirm:$false
    Start-Sleep 4
    Wait-Link
    $s=Read-Nic
    if($s.On -ne $on -or $s.Rate -ne $rate){throw 'O controlador nao confirmou os valores.'}
}
function Restore-State {
    $old=Get-Content $backup -Raw | ConvertFrom-Json
    if($old.Change -and $old.Guid -ne [string]$nic.InterfaceGuid){throw 'A placa nao corresponde a copia guardada.'}
    try{Set-Level $old.Level}finally{if($old.Change){Set-Nic $old.On $old.Rate}}
    Remove-Item -LiteralPath $backup
    Status 'Configuracao inicial reposta e verificada.'
}
function Median($v){
    $sorted=@($v | Sort-Object)
    $n=$sorted.Count
    return [math]::Round(($sorted[[math]::Floor(($n-1)/2)]+$sorted[[math]::Floor($n/2)])/2,3)
}
function Summary([switch]$Preview) {
    $reference=[math]::Max(1.0, [double](($rows|ForEach-Object {[math]::Min([double]$_.Down,[double]$_.Up)}|Measure-Object -Maximum).Maximum)*0.85)

    $stats=foreach($g in ($rows | Group-Object Perfil)){
        $r=$g.Group
        $d=Median $r.Down
        $u=Median $r.Up
        $delay=Median $r.Extra
        $j=Median $r.JitterMax
        $score=[math]::Round(100*(0.30*[math]::Min(1.0,([math]::Min($d,$u)/$reference))+0.45/(1+$delay/3)+0.15/(1+$j/0.5)+0.10/(1+(Median $r.Idle)/2)),2)
        [pscustomobject]@{Perfil=$g.Name;N=$r.Count;Down=$d;Up=$u;Idle=Median $r.Idle;PingDL=Median $r.PingDL;PingUL=Median $r.PingUL;Extra=$delay;JitterMax=$j;Perdas=@($r|Where-Object {$_.Loss -gt 0}).Count;SemDados=@($r|Where-Object {$null -eq $_.Loss}).Count;Pontos=$score;CPUBase=Mean-Field $r CPUBase;CPUDL=Mean-Field $r CPUDL;CPUUL=Mean-Field $r CPUUL;OBSUL=Mean-Field $r OBSUL;DPCUL=Mean-Field $r DPCUL;IRQUL=Mean-Field $r IRQUL}
    }
    $rank=@($stats | Sort-Object @{Expression={$_.N -lt $rounds}},Perdas,SemDados,@{Expression='Pontos';Descending=$true})
    $rank | ConvertTo-Json -Depth 4 | Set-Content "$root/rank" -Encoding UTF8
    if($Preview){return}
    $rank | Export-Csv "$dir\Resumo.csv" -NoTypeInformation -UseCulture -Encoding UTF8
    $rank | Format-Table Perfil,N,Down,Up,Extra,JitterMax,Perdas,Pontos -AutoSize | Out-Host
    $rank | Format-Table Perfil,CPUBase,CPUDL,CPUUL,OBSUL,DPCUL,IRQUL -AutoSize | Out-Host
    if($rank[0].N -eq $rounds -and !$rank[0].Perdas){
        Write-Host "Melhor pontuacao de rede, sem ponderar CPU: $($rank[0].Perfil) (nao aplicado)."
        if($rank[0].SemDados){Write-Warning 'Faltam medicoes de perda de pacotes.'}
    }else{Write-Warning 'Sem perfil completo livre de perdas observadas.'}
}
function Init-Sampler {
    if(!('NetPilotCpu' -as [type])){
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class NetPilotCpu {
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle,out long kernel,out long user);
    long prevIdle,prevTime;
    public double Read(){
        long idle,k,u;
        if(!GetSystemTimes(out idle,out k,out u))return double.NaN;
        long total=k+u;
        double result=double.NaN;
        if(prevTime>0 && total>prevTime)result=Math.Max(0,Math.Min(100,100.0*(1.0-(double)(idle-prevIdle)/(total-prevTime))));
        prevTime=total; prevIdle=idle;
        return Math.Round(result,2);
    }
}
'@
    }
    $script:cpuReader=[NetPilotCpu]::new()
    $script:adapterReader=[Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {$_.Id.Trim('{}') -eq ([string]$nic.InterfaceGuid).Trim('{}')} | Select-Object -First 1
}
function Sample-Cpu($phase){
    $time=[datetime]::UtcNow
    if($adapterReader){
        $stats=$adapterReader.GetIPv4Statistics()
        $sent=$stats.BytesSent
        $received=$stats.BytesReceived
    }else{
        $stats=Get-NetAdapterStatistics -Name ([WildcardPattern]::Escape($nic.Name))
        $sent=$stats.SentBytes
        $received=$stats.ReceivedBytes
    }
    $obs=$null
    foreach($app in $tracker.ObsApps){
        try{if(!$app.HasExited){$obs+=$app.TotalProcessorTime.TotalSeconds}}catch{}
    }
    $peak=$dpc=$irq=$interrupts=$null
    $util=$cpuReader.Read()
    if($detailed){
        $peak=0
        foreach($part in (Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Processor)){
            if($part.Name -eq '_Total'){
                $dpc=$part.PercentDPCTime
                $irq=$part.PercentInterruptTime
                $interrupts=$part.InterruptsPersec
            }elseif($part.PercentProcessorTime -gt $peak){$peak=$part.PercentProcessorTime}
        }
    }
    $prev=$tracker.Prev
    $tracker.Prev=@{Time=$time;Tx=$sent;Rx=$received;Obs=$obs}
    if(!$prev){return}
    $sec=($time-$prev.Time).TotalSeconds
    if($sec -lt 0.1 -or [double]::IsNaN($util)){return}
    $tx=[math]::Round(([double]$sent-$prev.Tx)*8/1e6/$sec,2)
    $rx=[math]::Round(([double]$received-$prev.Rx)*8/1e6/$sec,2)
    $obsPct=$null
    if($null -ne $obs -and $null -ne $prev.Obs -and $obs -ge $prev.Obs){$obsPct=[math]::Round(($obs-$prev.Obs)*100/$sec/[Environment]::ProcessorCount,2)}
    if($phase -eq 'Teste'){
        if($tx -gt 50 -and $tx -gt 2*$rx){$phase='UL'}
        elseif($rx -gt 50 -and $rx -gt 2*$tx){$phase='DL'}
        else{$phase='Mista'}
    }
    [pscustomobject]@{Teste=$k;Perfil=$profile;HoraUTC=$time.ToString('o');Fase=$phase;TxMbps=$tx;RxMbps=$rx;CPU=$util;NucleoMax=$peak;DPC=$dpc;IRQ=$irq;InterrupcoesSeg=$interrupts;OBS=$obsPct}
}
function Mean-Field($list,$field){
    if(!$list){return}
    $vals=@($list|Where-Object {$null -ne $_.$field})
    if($vals.Count){return [math]::Round(($vals|Measure-Object -Property $field -Average).Average,2)}
}
function Collect-Run {
    Status "[$k/$total] A medir CPU em repouso durante 4 segundos..."
    Init-Sampler
    $tracker=@{Prev=$null;ObsApps=@(Get-Process -Name obs64,obs32 -ErrorAction SilentlyContinue)}
    $samples=@()
    Sample-Cpu 'Base'
    for($i=0;$i -lt 4;$i++){Start-Sleep -Milliseconds 1000;$samples+=@(Sample-Cpu 'Base')}
    if(!(Valid-Ookla $exe)){throw 'Speedtest modificado ou em falta. Repete a pesquisa.'}
    $path="$dir\$k.json"
    Status "[$k/$total] Speedtest em curso no servidor $serverId..."
    $job=Start-Process -FilePath $exe -ArgumentList @('-s',$serverId,'-i',$ip[0].IPAddress,'-f','json','--progress=no') -RedirectStandardOutput $path -RedirectStandardError "$dir\$k-erro.txt" -NoNewWindow -PassThru
    try{
        [IO.File]::WriteAllText("$root/ookpid",[string]$job.Id)
        $timer=[Diagnostics.Stopwatch]::StartNew()
        while(!$job.WaitForExit(1000)){
            if($timer.Elapsed.TotalSeconds -gt 180){throw 'Ookla excedeu 180 segundos.'}
            if(Test-Path "$root/stop"){throw 'Teste interrompido pelo utilizador.'}
            $point=Sample-Cpu 'Teste'
            if($point){
                $samples+=@($point)
            }
        }
        $job.WaitForExit()
    }finally{
        if(!$job.HasExited){$job.Kill()}
        [IO.File]::Delete("$root/ookpid")
        foreach($o in $tracker.ObsApps){$o.Dispose()}
        $samples | Export-Csv "$dir\CPU.csv" -Append -UseCulture -NoTypeInformation -Encoding UTF8
    }
    $json=$null
    try{$json=Get-Content $path -Raw | ConvertFrom-Json}catch{}
    if(!$json -or !$json.PSObject.Properties['type'] -or $json.type -ne 'result'){
        $detail=Get-Content "$dir/$k-erro.txt" -Tail 2 -ErrorAction SilentlyContinue
        throw "Falha no servidor $serverId. $detail Consulta $k-erro.txt ou escolhe outro servidor."
    }
    return @{Data=$json;Samples=$samples}
}
function Measure-Run($k,$profile,$round){
    Wait-Link
    $ip=@(Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
    if($ip.Count -ne 1){throw 'Esperava um unico IPv4 ativo na placa.'}
    $run=Collect-Run
    $v=$run.Data
    $base=@($run.Samples|Where-Object Fase -eq 'Base')
    $dl=@($run.Samples|Where-Object Fase -eq 'DL')
    $ul=@($run.Samples|Where-Object Fase -eq 'UL')
    $active=@($dl)+@($ul)
    if(!$ul.Count -or !$dl.Count){Write-Warning 'Fase sem amostras de CPU. Consulta CPU.csv.'}
    $peak=$null
    if($detailed -and $active.Count){$peak=($active|Measure-Object NucleoMax -Maximum).Maximum}
    if($v.server.id -ne $serverId -or $v.interface.internalIp -ne $ip[0].IPAddress){throw 'Servidor ou interface inesperados.'}
    $d=$v.download.latency
    $u=$v.upload.latency
    $p=$v.ping
    "$($p.latency)|$($p.jitter)|$($d.jitter)|$($u.jitter)" | Set-Content "$root/ping" -Encoding ASCII
    foreach($x in @($p.latency,$d.iqm,$u.iqm,$p.jitter,$d.jitter,$u.jitter,$v.download.bandwidth,$v.upload.bandwidth)){if($null -eq $x -or $x -lt 0){throw 'Medicao incompleta'}}
    $loss=$null
    if($v.PSObject.Properties['packetLoss']){$loss=$v.packetLoss}
    [pscustomobject]@{ServidorID=$serverId;Perfil=$profile;Ronda=$round;Hora=$v.timestamp;Down=[math]::Round($v.download.bandwidth*8/1e6,2);Up=[math]::Round($v.upload.bandwidth*8/1e6,2);Idle=$p.latency;PingDL=$d.iqm;PingUL=$u.iqm;JIdle=$p.jitter;JDL=$d.jitter;JUL=$u.jitter;PicoDL=$d.high;PicoUL=$u.high;Extra=[math]::Max(0.0,([math]::Max([double]$d.iqm,[double]$u.iqm)-$p.latency));JitterMax=($p.jitter,$d.jitter,$u.jitter|Measure-Object -Maximum).Maximum;Loss=$loss;URL=$v.result.url;CPUBase=Mean-Field $base CPU;CPUDL=Mean-Field $dl CPU;CPUUL=Mean-Field $ul CPU;NucleoPico=$peak;DPCUL=Mean-Field $ul DPC;IRQUL=Mean-Field $ul IRQ;OBSBase=Mean-Field $base OBS;OBSUL=Mean-Field $ul OBS;AmostrasUL=$ul.Count;AmostrasDL=$dl.Count}
}
function Valid-Ookla([string]$path){
    return ((Test-Path -LiteralPath $path -PathType Leaf) -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq 'dda7a5f1283b1cd535645412a1b2fe36abc7d95e6d671553e741dd370a06c939')
}
function Install-Ookla {
    if(![Environment]::Is64BitOperatingSystem){throw 'Esta versao requer Windows x64.'}
    if(Valid-Ookla $exe){return}
    $folder=Split-Path $exe
    [void][IO.Directory]::CreateDirectory($folder)
    $tmp=Join-Path $folder ([guid]::NewGuid().ToString())
    [void][IO.Directory]::CreateDirectory($tmp)
    try{
        $zip=Join-Path $tmp 'ookla.zip'
        $output=Join-Path $tmp 'files'
        $candidates=@((Join-Path $PSScriptRoot 'speedtest.exe'))
        $desktop=[Environment]::GetFolderPath('Desktop')
        if($desktop){$candidates+=Join-Path $desktop 'ookla-speedtest-1.3.0-win64\speedtest.exe'}
        $source=$null
        foreach($candidate in $candidates){
            if(Valid-Ookla $candidate){$source=$candidate;break}
        }
        if(!$source){
            Status 'A descarregar Speedtest CLI 1.3.0 diretamente de install.speedtest.net...'
            $ProgressPreference='SilentlyContinue'
            [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri 'https://install.speedtest.net/app/cli/ookla-speedtest-1.3.0-win64.zip' -OutFile $zip -TimeoutSec 60
            if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne '6607af8f02d293e735b96d0eb25275f990bd28e8a847a3719d72decc9bf8f10f'){throw 'SHA-256 do ZIP inesperado. Transferencia rejeitada.'}
            Expand-Archive -LiteralPath $zip -DestinationPath $output
            $source=Join-Path $output 'speedtest.exe'
            Copy-Item -LiteralPath (Join-Path $output 'speedtest.md') -Destination $folder -Force
        }
        if(!(Valid-Ookla $source)){throw 'O executavel da Ookla falhou a verificacao.'}
        Copy-Item -LiteralPath $source -Destination $exe -Force
        if(!(Valid-Ookla $exe)){throw 'Falha ao confirmar a copia do Speedtest.'}
        Status 'Speedtest CLI 1.3.0 verificado.'
    }finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
}
function Prepare-Ookla {
    Install-Ookla
    $first=Join-Path (Split-Path $exe) 'configured'
    if(!(Test-Path $first)){
        Status 'Na janela da Ookla, le os termos e decide se aceitas. Fecha essa janela para cancelar.'
        $lic=Start-Process -FilePath $exe -ArgumentList '-L' -WindowStyle Normal -PassThru
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while(!$lic.WaitForExit(500)){
            if($watch.Elapsed.TotalSeconds -gt 120){$lic.Kill();throw 'A janela da Ookla nao respondeu. Verifica os termos no Speedtest CLI.'}
            if(Test-Path "$root/stop"){$lic.Kill();throw 'Configuracao cancelada.'}
        }
        $lic.WaitForExit()
        if($null -ne $lic.ExitCode -and $lic.ExitCode -ne 0){throw 'A Ookla nao concluiu a configuracao. Verifica a ligacao e os termos.'}
        Set-Content $first '1.3.0'
    }
}
function Server-List($ip4){
    foreach($fmt in 'json','human-readable'){
        $argsList=@('-L','-i',$ip4,'-f',$fmt)
        $file="$root/list-$fmt.txt"
        $list=Start-Process -FilePath $exe -ArgumentList $argsList -RedirectStandardOutput $file -RedirectStandardError "$root/list.err" -NoNewWindow -PassThru
        if(!$list.WaitForExit(30000)){$list.Kill();continue}
        $list.WaitForExit()
        $raw=Get-Content $file -Raw -Encoding UTF8
        if(!$raw){continue}
        $entries=@()
        try{
            $res=ConvertFrom-Json -InputObject $raw
            if($res.PSObject.Properties['servers']){$entries=@($res.servers)}else{$entries=@($res)}
            $entries=@($entries|Where-Object {$_.PSObject.Properties['id'] -and $_.id -match '^[1-9][0-9]{0,8}$'})
        }catch{$entries=@()}
        if(!$entries.Count){
            foreach($line in ($raw -split '\r?\n')){
                if($line -match '^\s*([1-9][0-9]{0,8})\s+(.+)$'){
                    $entries+=[pscustomobject]@{id=[int]$Matches[1];name=$Matches[2].Trim();location='Lista Ookla'}
                }
            }
        }
        if($entries.Count){return $entries}
    }
    throw 'Sem lista da Ookla. Verifica list.err ou escolhe Usar ID (ex. 60452).'
}
function Discover {
    Wait-Link
    $address=@(Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
    if($address.Count -ne 1){throw 'Seleciona uma interface com um unico IPv4 ativo.'}
    $ip4=$address[0].IPAddress
    Status 'A procurar servidores proximos da tua ligacao...'
    $near=@(Server-List $ip4)
    $pool=@()
    foreach($sv in ($near | Select-Object -First 6)){
        try{
            $hostname=[string]$sv.host
            $port=8080
            if($hostname -match '^([^:]+):([0-9]+)$'){$hostname=$Matches[1];$port=[int]$Matches[2]}
            if(!$hostname){continue}
            $addr=[Net.Dns]::GetHostAddresses($hostname) | Where-Object AddressFamily -eq 'InterNetwork'|Select-Object -First 1
            if(!$addr){continue}
            if($sv.PSObject.Properties['port'] -and $sv.port){$port=[int]$sv.port}
            $pool+=@{Server=$sv;IP=$addr;Port=$port;Times=@()}
        }catch{continue}
    }

    for($i=0;$i -lt 9 -and $pool.Count;$i++){
        Status "Sondagem TCP $($i+1)/9 em $($pool.Count) destinos"
        foreach($c in $pool){
            if(Test-Path "$root/stop"){throw 'Pesquisa cancelada.'}
            $client=[Net.Sockets.TcpClient]::new([Net.IPEndPoint]::new([ipaddress]$ip4,0))
            try{
                $watch=[Diagnostics.Stopwatch]::StartNew()
                $op=$client.BeginConnect($c.IP,$c.Port,$null,$null)
                if($op.AsyncWaitHandle.WaitOne(900)){
                    $client.EndConnect($op)
                    if($i){$c.Times+=@($watch.Elapsed.TotalMilliseconds)}
                }
            }catch{}finally{$client.Dispose()}
            Start-Sleep -Milliseconds 90
        }
    }
    $result=foreach($c in $pool){
        $times=@($c.Times|Sort-Object)
        $n=$times.Count
        if($n -lt 6){continue}
        $med=Median $times
        $mad=Median @($times|ForEach-Object {[math]::Abs($_-$med)})
        $cost=$med+4*$mad+($times[-1]-$med)*0.4+($times.Count-8)*(-100)
        [pscustomobject]@{Id=[int]$c.Server.id;Nome=$c.Server.name;Local=$(if($c.Server.PSObject.Properties['location']){$c.Server.location}else{'Ookla'});TCPms=$med;MAD=$mad;Amostras=$n;Custo=[math]::Round($cost,3);Interface=$index;IPv4=$ip4}
    }
    $order=@($result | Sort-Object Custo)
    if(!$order.Count){
        $order=@(foreach($candidate in $near){
            $display=if($candidate.PSObject.Properties['name']){$candidate.name}else{'Ookla'}
            [pscustomobject]@{Id=[int]$candidate.id;Nome=$display;Local='Sem sondagem';TCPms=$null;MAD=$null;Amostras=0;Custo=$null;Interface=$index;IPv4=$ip4}
        })
    }
    $order|Select-Object Id,Nome,Local,TCPms,MAD,Amostras,Custo|Export-Csv "$root/Servidores.csv" -NoTypeInformation -Encoding UTF8 -UseCulture
    $order | ConvertTo-Json | Set-Content "$root/servers" -Encoding UTF8
    if($null -eq $order[0].TCPms){Status 'Sem sondagem. A apresentar a lista da Ookla.';return}
    Status "Escolhido $($order[0].Nome) #$($order[0].Id) | TCP $($order[0].TCPms) ms | MAD $($order[0].MAD) ms"
}
function Main {
    Status "A verificar a placa de rede ($index)..."
    $nic=Get-NetAdapter -InterfaceIndex $index
    if($cardGuid -and ([guid]$cardGuid -ne [guid]$nic.InterfaceGuid)){throw 'A placa mudou. Abre o assistente novamente.'}
    if(Test-Path $backup){Restore-State;return}
    if($mode -eq 'restore'){return}
    if($mode -in 'scan','manual','1','2','3','4'){
        Status 'A verificar o IPv4 da placa selecionada...'
        $ready=@(Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
        if($ready.Count -ne 1){throw "Placa $($nic.Name) com $($ready.Count) enderecos IPv4 utilizaveis. Seleciona uma placa com um unico IPv4 ativo."}
    }
    if($mode -in 'setup','scan','manual'){
        if($mode -eq 'manual'){
            if($serverId -lt 1){throw 'ID invalido'}
            Prepare-Ookla
            Wait-Link
            $ips=@(Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
            if($ips.Count -ne 1){throw 'Seleciona a placa com um unico IPv4 ativo.'}
            [pscustomobject]@{Id=$serverId;Nome='Manual';Local='ID fixo';TCPms=$null;Interface=$index;IPv4=$ips[0].IPAddress}|ConvertTo-Json|Set-Content "$root/servers" -Encoding UTF8
            Status "Servidor manual $serverId. O ID sera verificado no teste."
            return
        }
        Prepare-Ookla
        if($mode -eq 'setup'){Status 'Speedtest pronto. Clica em Procurar servidor.';return}
        Discover
        return
    }
    Status "A confirmar o Auto-Tuning TCP..."
    $initial=Read-Level
    if($mode -in 'driver','undo'){
        $state=Read-Nic
        $saved=Join-Path $root "Placa-$($nic.InterfaceGuid).json"
        $before=@{Guid=[string]$nic.InterfaceGuid;Level=$initial;Change=$true;On=$state.On;Rate=$state.Rate}
        if($mode -eq 'undo'){
            $orig=Get-Content $saved -Raw|ConvertFrom-Json
            if($orig.Guid -ne $before.Guid){throw 'A copia pertence a outra placa.'}
            $driverOn=$orig.On
            $driverRate=$orig.Rate
        }elseif(!(Test-Path $saved)){
            $before|ConvertTo-Json|Set-Content $saved -Encoding UTF8
        }
        $before|ConvertTo-Json|Set-Content $backup -Encoding UTF8
        try{
            Set-Nic $driverOn $driverRate
        }catch{Restore-State;throw}
        Remove-Item -LiteralPath $backup
        if($mode -eq 'undo'){Remove-Item -LiteralPath $saved}
        Status 'Moderacao confirmada no controlador.'
        return
    }
    if($mode -in 'normal','disabled'){
        try{Set-Level $mode}catch{Set-Level $initial;throw}
        Status "TCP global confirmado: $mode"
        return
    }
    if($mode -notin '1','2','3','4' -or $serverId -lt 1){throw 'Seleciona um teste e um servidor.'}
    $choice=@(Get-Content "$root/servers" -Raw|ConvertFrom-Json|ForEach-Object {$_}|Where-Object {$_.Id -eq $serverId -and $_.Interface -eq $index})
    if(!$choice.Count -or $choice[0].IPv4 -notin @(Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4).IPAddress){throw 'A rede mudou. Repete a pesquisa.'}
    $start=@{On='';Rate='';Label='Original'}
    $rounds=1
    if($mode -eq '1'){
        $modes=@(@{Name='Atual';On='';Rate=''})
    }else{
        $start=Read-Nic
        $modes=@(Get-Plan $start)
        if($mode -eq '3'){$rounds=3}
        if($mode -eq '4'){$levels=@($initial);$rounds=3}
    }
$total=$levels.Count*$modes.Count*$rounds
if($expected -and $total -ne $expected){throw 'Opcoes da placa alteradas. Volta a selecionar a placa.'}
Status "$total testes no servidor $serverId. Pausa de 30 s."
$dir=Join-Path $root (Get-Date -Format 'yyyyMMdd-HHmmss')
New-Item $dir -ItemType Directory | Out-Null
$save=@{Guid=[string]$nic.InterfaceGuid;Level=$initial;Change=($mode -ne '1');On=$start.On;Rate=$start.Rate;Taxa=$start.Label}
$choice[0] | Select-Object Id,Nome,Local,TCPms | ConvertTo-Json | Set-Content "$dir\Servidor.json" -Encoding UTF8
$save | ConvertTo-Json | Set-Content "$dir\Inicial.json"  -Encoding UTF8
Copy-Item "$dir\Inicial.json" $backup
$rows=@()
$k=0
try{
    :runs for($round=1;$round -le $rounds;$round++){
        $ordered=if($round -eq 1){$modes}else{$modes|Get-Random -Count $modes.Count}
        foreach($m in $ordered){
            $sequence=if($k -eq 0){$levels}else{$levels|Get-Random -Count $levels.Count}
            foreach($level in $sequence){
                if($k -gt 0){
                    Status 'Pausa de 30 segundos entre os testes.'
                    for($t=0;$t -lt 30;$t++){
                        if(Test-Path "$root/stop"){break runs}
                        Start-Sleep 1
                    }
                }
                $k++
                $profile="$level / $($m.Name)"
                Status "[$k/$total] $profile"
                if($mode -ne '1'){Set-Nic $m.On $m.Rate}
                Set-Level $level
                Start-Sleep 3
                $row=Measure-Run $k $profile $round
                $rows+=$row
                $row | Export-Csv "$dir\Testes.csv" -Append -UseCulture -NoTypeInformation -Encoding UTF8
                Summary -Preview
                Status "DL $($row.Down) Mbps | UL $($row.Up) Mbps | atraso adicional $($row.Extra) ms"
            }
        }
    }
}finally{
    try{Restore-State}finally{
        Status "Resultados em $dir"
        if($rows.Count){Summary}
    }
}
}
if($mode -eq 'library'){return}
try{Main;Set-Content "$root/done" 'ok'}catch{
    $reason=$_.Exception.Message -replace '[\r\n]+',' '
    Status "ERRO $($_.InvocationInfo.ScriptLineNumber) - $reason"
    [Console]::Error.WriteLine($_.ScriptStackTrace)
    exit 1
}
