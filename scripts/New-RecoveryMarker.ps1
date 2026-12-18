$ErrorActionPreference = 'Stop'

New-Item 'C:\ASR-Lab' -ItemType Directory -Force | Out-Null
$marker = 'ASR-LAB-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$marker | Set-Content 'C:\ASR-Lab\ProductionData.txt' -Encoding UTF8

@"
<!doctype html><html><head><title>Contoso ASR Lab</title></head>
<body><h1>Contoso Corporate Website</h1>
<p>Server: $env:COMPUTERNAME</p><p>Recovery marker: $marker</p>
</body></html>
"@ | Set-Content 'C:\inetpub\wwwroot\iisstart.htm' -Encoding UTF8

Write-Output $marker
(Invoke-WebRequest 'http://localhost' -UseBasicParsing).StatusCode
