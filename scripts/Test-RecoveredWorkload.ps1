[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^ASR-LAB-\d{8}-\d{6}$')]
    [string]$ExpectedMarker,

    [Parameter(Mandatory = $true)]
    [ValidateSet('10.10.1.', '10.20.1.', '10.30.1.')]
    [string]$ExpectedIPv4Prefix
)

$ErrorActionPreference = 'Stop'

$service = Get-Service -Name W3SVC
$savedMarker = (Get-Content 'C:\ASR-Lab\ProductionData.txt' -Raw).Trim()
$response = Invoke-WebRequest 'http://localhost' -UseBasicParsing -TimeoutSec 15
$addresses = @(Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress.StartsWith($ExpectedIPv4Prefix) } |
    Select-Object -ExpandProperty IPAddress)

$checks = [ordered]@{
    ComputerName = $env:COMPUTERNAME
    IisStatus = [string]$service.Status
    HttpStatus = [int]$response.StatusCode
    SavedMarker = $savedMarker
    FileMarkerMatches = $savedMarker -ceq $ExpectedMarker
    PageContainsMarker = $response.Content.Contains($ExpectedMarker)
    MatchingPrivateIPv4 = $addresses -join ', '
    ExpectedSubnetFound = $addresses.Count -gt 0
}

[pscustomobject]$checks

if ($service.Status -ne 'Running' -or
    [int]$response.StatusCode -ne 200 -or
    -not $checks.FileMarkerMatches -or
    -not $checks.PageContainsMarker -or
    -not $checks.ExpectedSubnetFound) {
    throw 'A local recovery check failed. Review the reported values before proceeding.'
}
