# NetPilot bootstrap. Downloads only the two PowerShell files. No telemetry.
& {
    $ErrorActionPreference='Stop'
    $folder=Join-Path $env:LOCALAPPDATA 'CrowMakes\NetPilot\app-0.1.1'
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $base='https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main'
    $files=@{
        'NetPilot.ps1'='eb00101cfd646abcf31a7d61d6d4840f383bd436d35c868af185148847f5f522'
        'Engine.ps1'='feddbd0dd0b7702a2078a54120524cae2d11fd09cd7462213f57b421786385dd'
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
    Start-Process powershell.exe -ArgumentList "-NoProfile -STA -ExecutionPolicy Bypass -File `"$entry`""
}
