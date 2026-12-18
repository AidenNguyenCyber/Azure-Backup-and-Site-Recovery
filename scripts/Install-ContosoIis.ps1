$ErrorActionPreference = 'Stop'

Install-WindowsFeature -Name Web-Server -IncludeManagementTools

$page = @"
<!doctype html>
<html><head><title>Contoso ASR Lab</title></head>
<body>
<h1>Contoso Corporate Website</h1>
<p>Server: $env:COMPUTERNAME</p>
<p>Original deployment region: East US</p>
<p>Created (UTC): $([DateTime]::UtcNow.ToString('o'))</p>
</body></html>
"@

$page | Set-Content 'C:\inetpub\wwwroot\iisstart.htm' -Encoding UTF8
Start-Service W3SVC
Get-Service W3SVC
(Invoke-WebRequest 'http://localhost' -UseBasicParsing).StatusCode
