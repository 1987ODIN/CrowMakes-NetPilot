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
$script:last=''
$script:task=''
$form=[Windows.Forms.Form]::new()
$form.Text='CrowMakes NetPilot   /   0.3.2 beta'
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
$title=UI Label 24 12 322 40 'CrowMakes   /   NetPilot'
$title.Font=[Drawing.Font]::new('Segoe UI',19,[Drawing.FontStyle]::Bold)
$title.ForeColor='#58E4C0'
$setupBtn=UI Button 490 15 165 32 'Configurar ligação'
$setupBtn.add_Click({Wizard})
$folder=UI Button 663 15 145 32 'Resultados locais'
$chat=UI Button 816 15 160 32 'Copiar + ChatGPT'
$chat.Enabled=$false
$view=UI ComboBox 355 16 125 30
$view.Items.AddRange([object[]]@('Ponteiros','Gráficos'))
$view.SelectedIndex=0
$view.add_SelectedIndexChanged({foreach($chart in $charts){$chart.Dial=($view.SelectedIndex -eq 0);$chart.Invalidate()}})
$interval=UI ComboBox 630 52 162 25 ''
$interval.Items.AddRange([object[]]@('Rápido · 125 ms','Normal · 250 ms','Leve · 1 s','Pausa visual'))
$interval.SelectedIndex=1
$unit=UI ComboBox 800 52 176 25 ''
$unit.Items.AddRange([object[]]@('Mbps','KB/s e MB/s'))
$unit.SelectedIndex=0
$intro=UI Label 26 58 595 26 'Medição local do Windows    /    Ritmo e unidades dos medidores'
$ad=UI ComboBox 26 87 332 32
$find=UI Button 367 84 182 32 'Procurar servidor'
$find.BackColor='#116760'
$dest=UI ComboBox 558 87 310 32
$manual=UI Button 874 84 102 32 'Usar ID'
$cards=@(Get-NetAdapter -Physical|Where-Object Status -eq 'Up'|Sort-Object LinkSpeed -Descending)
if($SmokeTest -and !$cards.Count){$cards=@([pscustomobject]@{Name='Test';InterfaceGuid='';LinkSpeed='1 Gbps';InterfaceDescription='Simulation';ifIndex=999999;ReceiveLinkSpeed=1e9})}
foreach($a in $cards){[void]$ad.Items.Add("$($a.Name)  ·  $($a.LinkSpeed)  ·  $($a.InterfaceDescription)")}
if($cards.Count){
    $ad.SelectedIndex=0
    $preferred=@(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
    for($i=0;$i -lt $cards.Count;$i++){
        if(@($preferred | Where-Object InterfaceIndex -eq $cards[$i].ifIndex).Count -eq 1){$ad.SelectedIndex=$i;break}
    }
}
$ad.DropDownWidth=550

Add-Type -ReferencedAssemblies System.Drawing,System.Windows.Forms,System -TypeDefinition @'
using System;
using System.Drawing;
using System.Windows.Forms;
using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
public class NetPilotMeter {
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle,out long kernel,out long user);
    long prevIdle,prevTime,rx,tx,stamp;
    NetworkInterface card;
    public void SelectCard(string guid){
        card=null; stamp=0;
        foreach(NetworkInterface n in NetworkInterface.GetAllNetworkInterfaces()){
            if(n.Id.Trim('{','}').Equals(guid.Trim('{','}'),StringComparison.OrdinalIgnoreCase)){card=n;break;}
        }
    }
    public double[] Read(){
        double[] a={double.NaN,double.NaN,double.NaN};
        long idle,k,u;
        if(GetSystemTimes(out idle,out k,out u)){
            long total=k+u;
            if(prevTime>0 && total>prevTime)a[2]=Math.Max(0,Math.Min(100,100.0*(1.0-(double)(idle-prevIdle)/(total-prevTime))));
            prevTime=total; prevIdle=idle;
        }
        try{
            if(card==null)return a;
            var s=card.GetIPv4Statistics();
            long now=Stopwatch.GetTimestamp(),r=s.BytesReceived,t=s.BytesSent;
            if(stamp>0 && now>stamp && r>=rx && t>=tx){
                double scale=8.0*Stopwatch.Frequency/(now-stamp)/1000000.0;
                a[0]=(r-rx)*scale; a[1]=(t-tx)*scale;
            }
            rx=r;tx=t;stamp=now;
        }catch(NetworkInformationException){stamp=0;}
        return a;
    }
}
public class NetPilotChart:Control {
    public Color Accent;
    public string Caption,Unit;
    public bool Bytes;
    string Display(double v){
        if(!Processor && Bytes){
            if(v<8)return (v*125).ToString("N1")+" KB/s";
            return (v/8).ToString("N2")+" MB/s";
        }
        return v.ToString("N1")+" "+Unit;
    }
    public bool Processor, Dial=true; public double Capacity=2500;
    double[] data=new double[120];
    int count;
    // Each prefix covers an integer number of degrees. Avoid degenerate
    // GDI+ arc sweeps when a fast link has just a few bytes of traffic.
    static readonly PointF[][] tracks=BuildTracks();
    static PointF[][] BuildTracks(){
        var result=new PointF[181][];
        var points=new PointF[181];
        for(int i=0;i<=180;i++){
            double a=Math.PI*(1+i/180.0);
            points[i]=new PointF((float)(155+98*Math.Cos(a)),(float)(113+98*Math.Sin(a)));
            if(i==0)continue;
            result[i]=new PointF[i+1];
            Array.Copy(points,result[i],i+1);
        }
        return result;
    }
    public NetPilotChart(){DoubleBuffered=true;}
    public void ClearSeries(){count=0;Invalidate();}
    public void Push(double v){
        if(double.IsInfinity(v) || v<0 || v>1e9)v=double.NaN;
        if(Processor && v>100)v=100;
        bool same=count>0 && Math.Round(data[119],Bytes?4:1).Equals(Math.Round(v,Bytes?4:1));
        Array.Copy(data,1,data,0,119);data[119]=v;count=Math.Min(120,count+1);
        if(!Dial || !same)Invalidate();
    }
    protected override void OnPaint(PaintEventArgs ev){
        Graphics g=ev.Graphics;
        g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        double max=Processor?100:10;
        for(int i=120-count;i<120;i++)if(data[i]>max)max=Math.Ceiling(data[i]/100)*100;
        using(var brush=new SolidBrush(Accent))
        using(var line=new Pen(Accent,2))
        using(var grid=new Pen(Color.FromArgb(48,72,97)))
        using(var font=new Font("Segoe UI",15,FontStyle.Bold)){
            if(Dial){
                double limit=Processor?100:((Capacity>=1 && Capacity<=1e9)?Capacity:2500);
                bool valid=count>0 && !double.IsNaN(data[119]);
                double fraction=valid?Math.Max(0,Math.Min(1,data[119]/limit)):0;
                using(var fmt=new StringFormat()){
                    fmt.Alignment=StringAlignment.Center;
                    grid.Width=8;line.Width=8;
                    grid.LineJoin=line.LineJoin=System.Drawing.Drawing2D.LineJoin.Round;
                    g.DrawLines(grid,tracks[180]);
                    int degrees=(int)Math.Round(fraction*180);
                    if(degrees>0)g.DrawLines(line,tracks[degrees]);
                    if(valid){
                        double a=Math.PI*(1+fraction);
                        line.Width=3;
                        g.DrawLine(line,155,113,(int)(155+84*Math.Cos(a)),(int)(113+84*Math.Sin(a)));
                        g.FillEllipse(brush,150,108,10,10);
                    }
                    string label=valid?Display(data[119]):"—";
                    using(var bg=new SolidBrush(BackColor))g.FillRectangle(bg,75,63,160,29);
                    g.DrawString(label,font,Brushes.White,155f,64f,fmt);
                    g.DrawString(Caption,Font,brush,155f,130f,fmt);
                    g.DrawString("0",Font,Brushes.LightGray,35f,102f,fmt);
                    g.DrawString((Bytes && !Processor?limit/8:limit).ToString("N0"),Font,Brushes.LightGray,275f,102f,fmt);
                }
                return;
            }
            g.DrawString(Caption,Font,brush,10,7);
            string value=count==0||double.IsNaN(data[119])?"—":Display(data[119]);
            g.DrawString(value,font,Brushes.White,8,26);
            for(int i=0;i<5;i++)g.DrawLine(grid,12,60+i*18,298,60+i*18);
            for(int i=0;i<=6;i++)g.DrawLine(grid,12+i*47.66f,60,12+i*47.66f,132);
            for(int i=121-count;i<120;i++){
                if(double.IsNaN(data[i])||double.IsNaN(data[i-1]))continue;
                g.DrawLine(line,12+(i-1)*286f/119,(float)(132-72*data[i-1]/max),12+i*286f/119,(float)(132-72*data[i]/max));
            }
            g.DrawString("120 amostras",Font,Brushes.LightGray,10,134);
            var legend="0 – "+Display(max);
            g.DrawString(legend,Font,Brushes.LightGray,299-g.MeasureString(legend,Font).Width,134);
        }
    }
}
'@
$meter=[NetPilotMeter]::new()
$charts=@()
foreach($i in 0..2){
    $g=[NetPilotChart]::new()
    $g.SetBounds((26+320*$i),129,310,158)
    $g.BackColor='#192D44'
    $g.Caption=@('DOWNLOAD','UPLOAD','CPU TOTAL')[$i]
    $g.Accent=[Drawing.ColorTranslator]::FromHtml(@('#58E4C0','#67B5FF','#F9BC74')[$i])
    $g.Processor=($i -eq 2)
    $g.Unit=if($i -eq 2){'%'}else{'Mbps'}
    $form.Controls.Add($g)
    $charts+=$g
}
function Select-Meter {
    foreach($chart in $charts){$chart.ClearSeries()}
    if($ad.SelectedIndex -ge 0){
        $card=$cards[$ad.SelectedIndex]
        $meter.SelectCard([string]$card.InterfaceGuid)
        if($card.ReceiveLinkSpeed -gt 0){$charts[0].Capacity=$card.ReceiveLinkSpeed/1e6}
        if($card.TransmitLinkSpeed -gt 0){$charts[1].Capacity=$card.TransmitLinkSpeed/1e6}
    }
}
Select-Meter
$ad.add_SelectedIndexChanged({Select-Meter})
$plotTimer=[Windows.Forms.Timer]::new()
$plotTimer.Interval=250
$interval.add_SelectedIndexChanged({
    if($interval.SelectedIndex -eq 3){$plotTimer.Stop();return}
    $plotTimer.Interval=@(125,250,1000)[$interval.SelectedIndex]
    Select-Meter
    [void]$meter.Read()
    if(!$script:wide){$plotTimer.Start()}
})
$unit.add_SelectedIndexChanged({
    foreach($panel in $charts){$panel.Bytes=($unit.SelectedIndex -eq 1);$panel.Invalidate()}
})
$form.add_Resize({
    if($form.WindowState -eq 'Minimized'){$plotTimer.Stop()}
    elseif(!$script:wide -and $interval.SelectedIndex -ne 3 -and !$plotTimer.Enabled -and $form.Visible){$plotTimer.Start()}
})
$plotTimer.add_Tick({
    try{
        $sample=$meter.Read()
        for($i=0;$i -lt 3;$i++){$charts[$i].Push($sample[$i])}
    }catch{$plotTimer.Stop();$hint.Text="Monitorização interrompida · $($_.Exception.Message)"}
})
$line=UI Label 26 298 948 22 'Último teste   /   Ping —    Jitter em repouso —    Download —    Upload —'
$line.ForeColor='#58E4C0'
$hint=UI Label 26 321 375 26 'Jitter mede a variação do atraso.'
$cost=UI Label 404 321 425 26 'CPU · NetPilot —   /   Speedtest —'
$detail=UI CheckBox 840 319 135 26 'DPC e IRQ'
$detail.Checked=$false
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
$info=UI Label 26 617 370 26 'Windows  /  Auto-Tuning TCP global'
$nicInfo=UI Label 404 617 572 26 'Controlador  /  Moderação de interrupções'
$off=UI Button 26 644 125 32 'Disabled'
$normal=UI Button 158 644 105 32 'Normal'
$ookla=UI Button 270 644 120 32 'Preparar CLI'
$driverList=UI ComboBox 404 647 282 32
$applyNic=UI Button 696 644 125 32 'Aplicar à placa'
$undoNic=UI Button 831 644 145 32 'Repor placa'
$pathBtn=UI Button 818 693 158 32 'Ver servidores'
$pathBtn.add_Click({if(Test-Path "$root/Servidores.csv"){Start-Process notepad.exe -ArgumentList "`"$root/Servidores.csv`""}else{Note 'Faz primeiro uma pesquisa automática.'}})
$foot=UI Label 26 688 782 52 'Alterações manuais mantêm-se ao fechar. Os testes repõem o estado anterior. Alterar a placa interrompe a ligação durante alguns segundos.'
$foot.ForeColor='#ADC3DD'
$form.MinimumSize=[Drawing.Size]::new(1000,655)
$grid.Anchor='Top,Bottom,Left,Right'
$grid.ColumnHeadersHeightSizeMode='DisableResizing'
$grid.ColumnHeadersHeight=30
$grid.RowTemplate.Height=24
$grid.AllowUserToResizeRows=$false
$grid.Columns[0].FillWeight=345
$grid.Columns[0].MinimumWidth=265
foreach($footer in $info,$nicInfo,$off,$normal,$ookla,$driverList,$applyNic,$undoNic,$pathBtn,$foot){$footer.Anchor='Bottom,Left'}
$expand=UI Button 817 394 159 32 'Ampliar tabela'
$state.Width=780
$script:wide=$false
function Fit-Rows([int]$num){
    if($form.WindowState -ne 'Normal'){return}
    $area=[Windows.Forms.Screen]::FromControl($form).WorkingArea
    $desired=$form.Height-$grid.Height+$grid.ColumnHeadersHeight+5+$num*$grid.RowTemplate.Height
    if($form.Height -lt $desired){
        $form.Height=[math]::Min([int]$desired,[int]$area.Height)
        $form.Top=[math]::Max($area.Top,[math]::Min($form.Top,($area.Bottom-$form.Height)))
    }
}
function Toggle-Table {
    $script:wide=!$script:wide
    if($script:wide){$plotTimer.Stop()}elseif($interval.SelectedIndex -ne 3){$plotTimer.Start()}
    $form.SuspendLayout()
    foreach($part in ($charts+@($line,$hint,$cost,$detail))){$part.Visible=!$script:wide}
    $delta=if($script:wide){-220}else{220}
    foreach($item in $sel,$go,$stop,$restore,$state,$expand){$item.Top+=$delta}
    $grid.SetBounds($grid.Left,($grid.Top+$delta),$grid.Width,($grid.Height-$delta))
    $expand.Text=if($script:wide){'Mostrar medidores'}else{'Ampliar tabela'}
    $form.ResumeLayout()
}
$expand.add_Click({Toggle-Table})
function Fill-Table($items){
    $top=$grid.FirstDisplayedScrollingRowIndex
    $grid.SuspendLayout()
    try{
        $grid.Rows.Clear()
        foreach($r in $items){
            [void]$grid.Rows.Add([object[]]@($r.Perfil,$r.N,$r.Down,$r.Up,$r.Extra,$r.JitterMax,$r.CPUDL,$r.CPUUL,$r.Perdas,$r.Pontos))
        }
        if($top -gt 0 -and $top -lt $grid.Rows.Count){$grid.FirstDisplayedScrollingRowIndex=$top}
    }finally{$grid.ResumeLayout()}
}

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
    return @{Variants=$sets;Current=$cfg;Count=$sets.Count;Details=$infoTxt;TCP=$tcp;IP=($ipv4.Count -eq 1)}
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
function Update-Driver {
    $driverList.Items.Clear()
    $choice=-1
    $info.Text="Windows  /  TCP atual · $($script:cap.TCP)"
    foreach($v in $script:cap.Variants){
        $ix=$driverList.Items.Add($v.Name)
        if($v.On -eq $script:cap.Current.On -and $v.Rate -eq $script:cap.Current.Rate){$choice=$ix}
    }
    if($choice -ge 0){$driverList.SelectedIndex=$choice;$nicInfo.Text="Controlador  /  Atual · $($driverList.Text)"}
    else{$nicInfo.Text='Sem moderação compatível · apenas TCP'}
    $applyNic.Enabled=$driverList.Enabled=($choice -ge 0)
    $undoNic.Enabled=($choice -ge 0 -and (Test-Path "$root/Placa-$($cards[$ad.SelectedIndex].InterfaceGuid).json"))
}
function Refresh-Plans {
    $dest.Items.Clear()
    if($ad.SelectedIndex -lt 0){return}
    $script:cap=Inspect-Card $cards[$ad.SelectedIndex]
    Update-Driver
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
    foreach($b in $detail,$ad,$find,$dest,$sel,$go,$restore,$off,$normal,$ookla,$manual){$b.Enabled=!$busy}
    $stop.Enabled=$busy
    if($busy){$applyNic.Enabled=$undoNic.Enabled=$driverList.Enabled=$false}
    elseif($script:cap){Update-Driver}else{$applyNic.Enabled=$undoNic.Enabled=$driverList.Enabled=$false}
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
        if($script:worker){$state.Text='Já existe uma operação em curso.';return}
        if($ad.SelectedIndex -lt 0){Note 'Liga uma placa física e volta a abrir a aplicação.';return}
        $card=$cards[$ad.SelectedIndex]
        $idx=$card.ifIndex
        $sid=0
        $expected=0
        $driverArgs=if($detail.Checked){' -detailed'}else{''}
        $requested=$m
        $m=Next-Step $requested (Test-Path "$root/Pendente.json") ($dest.SelectedIndex -ge 0)
        if($m -eq 'restore' -and $requested -ne 'restore'){
            if(!(Ask 'Há uma reposição pendente. Recuperar agora e continuar depois de verificar as definições?')){return}
        }
        if($m -eq 'restore' -and !(Test-Path "$root/Pendente.json")){Note 'Sem recuperação pendente.';return}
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
            $sv=$script:servers[$dest.SelectedIndex]
            $source=if($sv.Local -eq 'ID fixo'){'ID manual'}elseif($dest.SelectedIndex -ne 0){'escolha manual na lista'}elseif($null -eq $sv.TCPms){'primeiro da lista, sem sondagem'}else{'primeiro na ordenação TCP'}
            $script:serverReport="Servidor #$sid · $source · $($script:servers.Count) candidatos listados"
            if($null -ne $sv.TCPms){$script:serverReport+=" · TCP $($sv.TCPms) ms · MAD $($sv.MAD) ms"}
            $quality=if($null -eq $script:servers[$dest.SelectedIndex].TCPms){'Sem medição de estabilidade. Podes cancelar e escolher outro ID.'}else{$source}
            if(!(Ask "Servidor $sid. $quality`n$expected testes. Estimativa de $gb GB, variável com a ligação. Os testes saturam a rede e geram resultados na Ookla. Os testes da placa interrompem a ligação. Não uses durante uma transmissão ou sessão remota.`n`nIniciar e repor as definições no fim?")){return}
            $grid.Rows.Clear();$chat.Enabled=$false
            $groups=if($m -in '3','4'){$expected/3}else{$expected}
            Fit-Rows $groups
            $script:seen=0
        }elseif($m -in 'driver','undo'){
            $desc='repor a configuração guardada antes da primeira alteração manual'
            if($m -eq 'driver'){
                if($driverList.SelectedIndex -lt 0){return}
                $v=$script:cap.Variants[$driverList.SelectedIndex]
                $desc=$v.Name
                $driverArgs=" -driverOn $($v.On)"
                if($v.Rate -ne ''){$driverArgs+=" -driverRate $($v.Rate)"}
            }
            if(!(Ask "Placa $($card.Name) · $desc.`nA ligação será interrompida e a alteração mantém-se ao fechar. Não uses numa sessão remota. Continuar?")){return}
        }elseif($m -ne 'restore'){
            if(!(Ask "Definir o Auto-Tuning global como $m? O valor mantém-se após fechar a aplicação e afeta as transferências TCP.")){return}
        }
        foreach($file in 'ookpid','done','stop','live','ping','status','rank'){Remove-Item "$root/$file" -Force -ErrorAction SilentlyContinue}
        $script:resume=if($requested -ne $m){$requested}else{''}
        $script:task=$m
        $script:last=''
        $script:changes=@{}
        $script:elapsed=[Diagnostics.Stopwatch]::StartNew()
        $script:last='A iniciar o motor de testes...'
        $state.Text=$script:last
        $state.Refresh()
        $script:failure=''
        $go.Text='A iniciar…'
        $arguments="-NoProfile -ExecutionPolicy Bypass -File `"$engine`" -root `"$root`" -mode $m -index $idx -exe `"$script:exe`" -serverId $sid -expected $expected -cardGuid $($card.InterfaceGuid)$driverArgs"
        $script:worker=Start-Process $psbin -ArgumentList $arguments -WindowStyle Hidden -PassThru -RedirectStandardError "$root/engine.err"
        Busy $true
    }catch{
        $go.Text='Iniciar testes'
        $state.Text=$_.Exception.Message
        Note $state.Text
    }
}
$manual.add_Click({Launch 'manual'})
$find.add_Click({Launch 'scan'})
$off.add_Click({Launch 'disabled'})
$applyNic.add_Click({Launch 'driver'})
$undoNic.add_Click({Launch 'undo'})
$normal.add_Click({Launch 'normal'})
$restore.add_Click({Launch 'restore'})
$go.add_Click({Launch ([string]($sel.SelectedIndex+1))})
function Halt {Set-Content "$root/stop" '1';$state.Text='A parar e a repor. Aguarda a confirmação.'}
$stop.add_Click({Halt})
$form.add_FormClosing({param($sender,$e)
    if($script:worker){$e.Cancel=$true;$script:closeAfter=$true;Halt}
})
function Finish {
    if(!$script:worker.HasExited){return}
    $script:worker.WaitForExit()
    $code=$script:worker.ExitCode
    if(Test-Path "$root/done"){$code=0}else{$code=1}
    $script:worker.Dispose()
    $script:worker=$null
    $go.Text='Iniciar testes'
    Busy $false
    if($code -ne 0){
        $errors=@(Get-Content "$root/status" -ErrorAction SilentlyContinue|Where-Object {$_ -like 'ERRO*'})
        $reason=if($errors.Count){$errors[-1]}else{Get-Content "$root/engine.err" -Raw -ErrorAction SilentlyContinue}
        if(!$reason){$reason='O motor terminou sem confirmar a operação.'}
        $state.Text=$reason
        if(!(Test-Path "$root/stop")){
            $script:failure="Operação $script:task · $reason`r`n`r`nÚltima etapa: $script:last"
            Set-Content "$root/diagnostico.txt" $script:failure -Encoding UTF8
            Note "$script:failure`r`n`r`nConsulta Resultados locais → diagnostico.txt."
        }else{$state.Text='Operação cancelada.'}
        if(Test-Path "$root/Pendente.json"){$script:closeAfter=$false;Note 'Reposição por verificar. Seleciona a placa original e usa Recuperar após interrupção.'}
        if($script:task -eq 'scan'){$state.Text+='  |  Podes indicar o servidor em Usar ID.'}
    }elseif($script:task -in 'scan','manual'){
        Show-Servers
    }elseif($script:task -in 'driver','undo'){
        $script:cap=Inspect-Card $cards[$ad.SelectedIndex]
        Update-Driver
        Select-Meter
        $state.Text="Moderação verificada · $($driverList.Text)"
    }elseif($script:task -in 'normal','disabled'){
        $script:cap=Inspect-Card $cards[$ad.SelectedIndex]
        Update-Driver
        $state.Text="Auto-Tuning TCP aplicado e verificado · $script:task"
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
    if($script:task -in '1','2','3','4' -and [IO.File]::Exists("$root/rank")){
        $rank=@(Get-Content "$root/rank" -Raw|ConvertFrom-Json|ForEach-Object {$_})
        Fill-Table $rank
        $need=$script:counts[$sel.SelectedIndex]
        if($script:task -in '3','4'){$need=$need/3}
        $ok=$code -eq 0 -and !(Test-Path "$root/stop") -and $rank.Count -ge $need -and !$rank[0].Perdas -and !$rank[0].SemDados
        if($ok){
            $state.Text="Melhor pontuação de rede nesta série: $($rank[0].Perfil)  ·  $($rank[0].Pontos)/100. Compara também o CPU. Perfil original reposto."
        }elseif(!$code){$state.Text='Resultados parciais ou perdas por verificar. Sem recomendação automática.'}
        $script:report="Analisa estes dados do NetPilot. Compara latência sob carga, jitter, velocidade, perdas, CPU e OBS. Compara estabilidade sob carga, transmissão e velocidade de transferência. $script:serverReport. Explica limitações, sobretudo com N=1. Extra é o maior aumento de latência, em ms. Down/Up em Mbps. Perdas conta testes com perda, SemDados conta medições em falta. Valores CPU em %. Série utilizável para classificação: $ok.`r`n"+(($rank|Select-Object Perfil,N,Down,Up,Idle,PingDL,PingUL,Extra,JitterMax,Perdas,SemDados,CPUBase,CPUDL,CPUUL,OBSUL,DPCUL,IRQUL,Pontos|ConvertTo-Csv -NoTypeInformation) -join "`r`n")
        $chat.Enabled=$true
    }
    if($script:closeAfter){$form.Close()}
    elseif($script:task -eq 'restore' -and !$code){Wizard}
}
$selfProc=[Diagnostics.Process]::GetCurrentProcess()
$script:prevCosts=@{}
$clock=[Diagnostics.Stopwatch]::StartNew()
$script:since=0
function Read-Costs {
    $now=$clock.Elapsed.TotalSeconds
    if($now-$script:since -lt 1.8){return}
    $cpuTime=0.0
    $speed='—'
    $current=@{}
    $cli=$null
    try{
        if([IO.File]::Exists("$root/ookpid")){
            $cli=[Diagnostics.Process]::GetProcessById([int][IO.File]::ReadAllText("$root/ookpid"))
            if($cli.ProcessName -ne 'speedtest'){$cli.Dispose();$cli=$null}
        }
    }catch{}
    foreach($app in @($selfProc,$script:worker,$cli)){
        if(!$app){continue}
        try{
            $key=[string]$app.Id
            $seconds=$app.TotalProcessorTime.TotalSeconds
            $current[$key]=$seconds
            if($script:prevCosts.ContainsKey($key)){
                $pct=100*($seconds-$script:prevCosts[$key])/(($now-$script:since)*[Environment]::ProcessorCount)
                if($app -eq $cli){$speed=('{0:N2}%' -f $pct)}else{$cpuTime+=$pct}
            }
        }catch{}
    }
    if($cli){$cli.Dispose()}
    if($script:since -gt 0){$cost.Text=('CPU · NetPilot {0:N2}%    /    Speedtest {1}' -f $cpuTime,$speed)}
    $script:prevCosts=$current
    $script:since=$now
}
function Read-Changed($file){
    $path=Join-Path $root $file
    if(![IO.File]::Exists($path)){return}
    $ticks=[IO.File]::GetLastWriteTimeUtc($path).Ticks
    if($script:changes[$file] -eq $ticks){return}
    $data=[IO.File]::ReadAllLines($path)
    if($data.Count){$script:changes[$file]=$ticks;return $data[-1]}
}
$script:changes=@{}
$timer=[Windows.Forms.Timer]::new()
$timer.Interval=500
$timer.add_Tick({
    try{Read-Costs}catch{$cost.Text='Leitura do consumo indisponível'}
    if(!$script:worker){return}
    if($script:worker.HasExited){
        try{Finish}catch{$state.Text=$_.Exception.Message;Note $state.Text}
        return
    }
    try{
        $msg=Read-Changed "status"
        if($msg){$script:last=$msg}
        $go.Text=('A executar · {0}s' -f [int]$script:elapsed.Elapsed.TotalSeconds)
        $state.Text=$script:last
        $txt=Read-Changed "ping"
        if($txt){
            $a=$txt -split '\|'
            $line.Text="Último teste   /   Ping $($a[0]) ms     ·     Jitter em repouso $($a[1]) ms     ·     Download $($a[2]) ms     ·     Upload $($a[3]) ms"
        }

        if($script:task -in '1','2','3','4' -and [IO.File]::Exists("$root/rank")){
            $stamp=[IO.File]::GetLastWriteTimeUtc("$root/rank").Ticks
            if($stamp -ne $script:seen){
                try{
                    $progressRows=@(Get-Content "$root/rank" -Raw|ConvertFrom-Json|ForEach-Object {$_})
                    if($progressRows.Count){Fill-Table $progressRows;$script:seen=$stamp}
                }catch{}
            }
        }
    }catch{$state.Text=$_.Exception.Message}
})
if($SmokeTest){
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    [void]$meter.Read()
    Start-Sleep -Milliseconds 300
    $reading=$meter.Read()
    if([double]::IsNaN($reading[2])){throw 'CPU telemetry failed'}
    foreach($chart in $charts){foreach($n in 0..125){$chart.Push($n%90)}}
    Write-Host 'CPU and chart history OK'
    $img=[Drawing.Bitmap]::new($form.Width,$form.Height)
    $form.DrawToBitmap($img,$form.ClientRectangle)
    $view.SelectedIndex=1
    $form.DrawToBitmap($img,$form.ClientRectangle)
    if($charts[0].Dial){throw 'Chart selector failed'}
    $view.SelectedIndex=0
    if(!$charts[0].Dial){throw 'Dial selector failed'}
    $unit.SelectedIndex=1
    $form.DrawToBitmap($img,$form.ClientRectangle)
    $unit.SelectedIndex=0
    Write-Host 'Both views OK'
    foreach($rate in @(0,1,2,3)){
        $interval.SelectedIndex=$rate
        $time0=$selfProc.TotalProcessorTime.TotalMilliseconds
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while($watch.ElapsedMilliseconds -lt 3000){
            [Windows.Forms.Application]::DoEvents()
            [Threading.Thread]::Sleep(12)
        }
        $used=$selfProc.TotalProcessorTime.TotalMilliseconds-$time0
        Write-Host "NetPilot CPU mode $rate = $used ms in 3s"
    }
    $plotTimer.Stop()
    $surface=[Drawing.Bitmap]::new(310,158)
    $probe=$charts[0]
    $savedLimit=$probe.Capacity
    $samples=@(0.0,1e-14,0.000064,0.001,0.004096,0.01,0.25,4,50,1250,2499.99,2500,10000,-1,[double]::NaN,[double]::PositiveInfinity)
    try{
        for($pass=0;$pass -lt 4096;$pass++){
            $probe.Capacity=@(2500,10000,0,[double]::NaN)[([int][math]::Floor($pass/16)%4)]
            $probe.Dial=(($pass%17) -ne 0)
            $probe.Push($samples[$pass%$samples.Count])
            $probe.DrawToBitmap($surface,$probe.ClientRectangle)
            if(($pass%128) -eq 0){[Windows.Forms.Application]::DoEvents()}
        }
        $probe.Capacity=2500
        $probe.Dial=$true
        for($angle=0;$angle -le 180;$angle++){
            $probe.Push(2500.0*$angle/180)
            $probe.DrawToBitmap($surface,$probe.ClientRectangle)
        }
        Write-Host '4277 render passes including near-zero rates and all angles OK'
    }finally{$surface.Dispose();$probe.Capacity=$savedLimit;$probe.ClearSeries()}
    $h0=$grid.Height
    $form.Height+=75
    if($grid.Height -le $h0){throw 'Table resize failed'}
    $h1=$grid.Height
    Toggle-Table
    if($grid.Height -ne ($h1+220)){throw 'Table expansion failed'}
    Toggle-Table
    if($grid.Height -ne $h1){throw 'Table reset failed'}
    $rowTest=[pscustomobject]@{Perfil='test';N=1;Down=1;Up=1;Extra=1;JitterMax=1;CPUDL=1;CPUUL=1;Perdas=0;Pontos=90}
    Fill-Table @($rowTest)
    $rowTest.N=3
    Fill-Table @($rowTest)
    if($grid.Rows.Count -ne 1 -or $grid.Rows[0].Cells[1].Value -ne 3){throw 'Duplicate rows'}
    Write-Host 'Table resize and live update OK'
    Wizard
    Plan-Menu $sel 0
    if($sel.Items.Count -ne 1){throw 'TCP fallback'}
    Plan-Menu $sel 2
    if($sel.Items.Count -ne 4 -or $sel.Items[1] -notlike '*10 testes'){throw 'On off plan'}
    Plan-Menu $sel 7
    if($sel.Items[1] -notlike '*35 testes' -or $sel.Items[2] -notlike '*105 testes'){throw 'Full matrix'}
    Write-Host 'Wizard, TCP fallback and 10/35/105 plans OK'
    if($charts.Count -ne 3 -or $grid.Columns.Count -ne 10 -or $sel.Items.Count -ne 4){throw 'Incomplete form'}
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
    Write-Host 'NetPilot window, controls and chart rendering OK'
    return
}
if(Test-Path "$root/Pendente.json"){
    $form.add_Shown({
        $state.Text='A sessão anterior ficou interrompida. Recupera as definições antes de continuar.'
        if(Ask 'Foi detetada uma sessão interrompida. Repor as definições anteriores agora?'){Launch 'restore'}
    })
 }else{$form.add_Shown({Wizard})}
$plotTimer.Start()
$timer.Start()
try{[void]$form.ShowDialog()}finally{$plotTimer.Stop();$timer.Stop();$guard.ReleaseMutex();$guard.Dispose()}
