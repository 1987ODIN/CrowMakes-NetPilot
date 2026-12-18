# NetPilot bootstrap. Downloads only the two PowerShell files. No telemetry.
& {
    $ErrorActionPreference='Stop'
    $folder=Join-Path $env:LOCALAPPDATA 'CrowMakes\NetPilot\app-0.1.0'
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $base='https://raw.githubusercontent.com/1987ODIN/CrowMakes-NetPilot/main'
    $files=@{
        'NetPilot.ps1'='d14e736fa57f45cd0a1dc91eb46e46bc2a1ed2d983fe44edd2facd1426832b62'
        'Engine.ps1'='cfb56ab231ba26a993bdd02adb67aae385d688e984935ffccd7edf377d082601'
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
