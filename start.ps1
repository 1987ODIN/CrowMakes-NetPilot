# NetPilot bootstrap. Downloads only the two PowerShell files. No telemetry.
& {
    $ErrorActionPreference='Stop'
    $folder=Join-Path $env:LOCALAPPDATA 'CrowMakes\NetPilot\app-0.3.0'
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $base='https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main'
    $files=@{
        'NetPilot.ps1'='8c509e1229a0db08fc43fd5aff76945bf9e803a121aaba4d8885b122a7be4744'
        'Engine.ps1'='88e8c1aa614c800c3c2a36721cf2ec3a28240426533ae529ceffb8851981811d'
    }
    foreach($name in $files.Keys){
        $path=Join-Path $folder $name
        $temp=Join-Path $folder ([guid]::NewGuid().ToString())
        try{
            Invoke-WebRequest -UseBasicParsing -Uri "$base/$name" -OutFile $temp
            if((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $files[$name]){throw "SHA256 mismatch: $name"}
            Move-Item -LiteralPath $temp -Destination $path -Force
        }finally{Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}
    }
    $entry=Join-Path $folder 'NetPilot.ps1'
    $opts=@{WindowStyle='Hidden'}
    if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
        $opts.Verb='RunAs'
    }
    Start-Process powershell.exe @opts -ArgumentList "-WindowStyle Hidden -NoProfile -STA -ExecutionPolicy Bypass -File `"$entry`""
}
