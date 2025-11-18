<#
.SYNOPSIS
    Get computer accounts from an CSV file or AD OU and ping/resolve them.

.DESCRIPTION
        Uses the ActiveDirectory module (Get-ADComputer) or a CSV file to enumerate computers.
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
        [string]$SearchBase = 'OU=CU,OU=ESO,OU=1Computers,DC=eso,DC=bg',
        [string]$CsvPath = 'F:\Temp\querys ps1\ping computers in OU\list-PCs.csv',
        [int]$PingCount = 1,
        [int]$TimeoutMs = 1000,
        [string]$OutCsv = 'F:\Temp\querys ps1\ping computers in OU\result-PCs-csv.csv'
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


# Determine timeout (Test-Connection expects seconds)
$TimeoutSeconds = [int]([math]::Max(1, [math]::Ceiling($TimeoutMs / 1000)))

# Source computer list: CSV (if provided) or Active Directory
if ($CsvPath) {
        Write-host "Importing computer list from CSV: $CsvPath"
        if (-not (Test-Path -Path $CsvPath)) {
                Write-Error "CSV file not found: $CsvPath"
                exit 1
        }
        try {
                $raw = Import-Csv -Path $CsvPath -ErrorAction Stop
        } catch {
                Write-Error "Failed to import CSV: $_"
                exit 1
        }

        $computers = foreach ($row in $raw) {
        $dns = if ($row.DNSHostName) { $row.DNSHostName } 
                elseif ($row.ComputerName) { $row.ComputerName } 
                elseif ($row.Name) { $row.Name } 
                elseif ($row.Host) { $row.Host } 
                else { $null }

        if ($dns -or $row.Name) {
                [PSCustomObject]@{
                Name        = if ($row.Name) { $row.Name } else { $dns }
                DNSHostName = $dns
                }
        }
        }
} else {
        Write-Host "Querying Active Directory for computers in OU: $SearchBase"
        Ensure-ADModule
        $computers = Get-ADComputer -Filter * -SearchBase $SearchBase -Properties DNSHostName | Select-Object Name, DNSHostName
}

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
                $pingReply = Test-Connection -ComputerName $target -Count $PingCount -TimeoutSeconds $TimeoutSeconds -ErrorAction Stop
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