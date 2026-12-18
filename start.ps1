# NetPilot bootstrap. Downloads only the two PowerShell files. No telemetry.
& {
    $ErrorActionPreference='Stop'
    $folder=Join-Path $env:LOCALAPPDATA 'CrowMakes\NetPilot\app-0.3.1'
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $base='https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main'
    $files=@{
        'NetPilot.ps1'='301b14c7cf57c8258bd3b6fc398476f87628b78b77cee9d965cfdea963f0e865'
        'Engine.ps1'='2ec9e4d82586fde8083e96b928400c9074090bc2a298b678182f1f0a09bce40f'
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
