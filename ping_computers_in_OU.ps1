<#
.SYNOPSIS
    Get computer accounts from an AD OU and ping/resolve them.

.DESCRIPTION
    Uses the ActiveDirectory module (Get-ADComputer) to enumerate computer accounts in a specified OU (distinguishedName).
    For each computer it will attempt to resolve IP addresses and perform a Test-Connection (ping).
    Exports results to console and optionally to CSV.

.PARAMETER SearchBase
    The distinguishedName of the OU to search (example: "OU=Workstations,OU=NY,DC=contoso,DC=com").

.PARAMETER PingCount
    Number of echo requests to send (default 1).

.PARAMETER Timeout
    Timeout in seconds per ping attempt (default 1).

.PARAMETER OutCsv
    Path to CSV file to save results.

.EXAMPLE
    .\ping_PCs_in_OU.ps1 -SearchBase "OU=Workstations,DC=contoso,DC=com" -OutCsv results.csv
#>

param(
       # [Parameter(Mandatory = $true)] 
        [string]$SearchBase = 'OU=Workstations,DC=contoso,DC=com',
        [int]$PingCount = 1,
        [int]$TimeoutMs = 1000,
        [string]$OutCsv = 'F:\Temp\querys ps1\ping computers in OU\resultPCs.csv'
)

function Ensure-ADModule {
        if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
                try {
                        Import-Module ActiveDirectory -ErrorAction Stop
                } catch {
                        Write-Error "ActiveDirectory module not available. Install RSAT/AD module and try again."
                        exit 1
                }
        } else {
                Import-Module ActiveDirectory -ErrorAction SilentlyContinue
        }
}

function Resolve-IPs {
        param([string]$Name)
        try {
                [System.Net.Dns]::GetHostAddresses($Name) |
                        Where-Object { $_.AddressFamily -eq 'InterNetwork' } |
                        ForEach-Object { $_.IPAddressToString } -ErrorAction Stop
        } catch {
                @()
        }
}

Ensure-ADModule

$computers = Get-ADComputer -Filter * -SearchBase $SearchBase -Properties DNSHostName | Select-Object Name, DNSHostName

if (-not $computers) {
        Write-Warning "No computer accounts found in '$SearchBase'."
        exit 0
}

$results = foreach ($c in $computers) {
        $target = if ($c.DNSHostName) { $c.DNSHostName } else { $c.Name }

        $ips = Resolve-IPs -Name $target
        $pingReply = $null
        try {
                # Use Test-Connection to get roundtrip time; avoid -Quiet to capture ResponseTime
                $pingReply = Test-Connection -ComputerName $target -Count $PingCount -TimeoutSeconds 1 -ErrorAction Stop
                $status = if ($pingReply) { 'Online' } else { 'Unreachable' }
               # $avgMs = if ($pingReply) { ($pingReply | Measure-Object -Property ResponseTime -Average).Average } else { $null }
        } catch {
                $status = 'Unreachable'
                #$avgMs = $null
        }

        [PSCustomObject]@{
                Name        = $c.Name
                Host        = $target
                IPs         = ($ips -join ', ')
                PingStatus  = $status
                #AvgLatencyMs = if ($avgMs) { [int]$avgMs } else { $null }
        }
}

# Output to console
$results |
        Sort-Object {
                $firstIp = ($_.IPs -split ',\s*' | Select-Object -First 1)
                if ($firstIp) {
                        try {
                                $bytes = [System.Net.IPAddress]::Parse($firstIp).GetAddressBytes()
                                [Array]::Reverse($bytes)
                                [System.BitConverter]::ToUInt32($bytes, 0)
                        } catch { 0 }
                } else { 0 }
        } |
        Format-Table -AutoSize

# Optional CSV export
if ($OutCsv) {
        try {
                $results | Export-Csv -Path $OutCsv -NoTypeInformation -Encoding UTF8
                Write-Host "Results exported to $OutCsv"
        } catch {
                Write-Warning "Failed to export CSV: $_"
        }
}