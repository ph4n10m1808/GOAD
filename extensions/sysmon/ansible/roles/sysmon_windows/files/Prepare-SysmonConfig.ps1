[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourcePath,
    [Parameter(Mandatory=$true)][string]$DestinationPath,
    [Parameter(Mandatory=$true)][string]$ExpectedSha256,
    [bool]$NetworkConnectAll = $true,
    [bool]$SocDetectionRules = $false
)
$ErrorActionPreference = 'Stop'
$Ansible.Changed = $false
if ([IO.Path]::GetFullPath($SourcePath) -eq [IO.Path]::GetFullPath($DestinationPath)) {
    throw 'Keep the pinned upstream Sysmon configuration separate from the managed output'
}
if ((Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash -ne $ExpectedSha256) {
    throw 'Pinned upstream Sysmon configuration checksum differs; review before modifying it'
}
$source = [IO.File]::ReadAllText($SourcePath)
$wanted = $source
if ($NetworkConnectAll) {
    # These two whole RuleGroups are the only Event ID 3 filters in the pinned
    # source. Preserve every byte outside them, including the vendor attribution.
    $pattern = '(?s)<RuleGroup name="" groupRelation="or">\s*<NetworkConnect onmatch="(?:include|exclude)">.*?</NetworkConnect>\s*</RuleGroup>'
    $groups = [regex]::Matches($source, $pattern)
    $network = @(([xml]$source).SelectNodes('//NetworkConnect'))
    if ($groups.Count -ne 2 -or $network.Count -ne 2) {
        throw 'Pinned Sysmon network filter layout differs; preserve it for review'
    }
    for ($i = $groups.Count - 1; $i -ge 0; $i--) {
        $replacement = if ($i -eq 0) {
            '<RuleGroup name="SOC Event ID 3 - all network connections" groupRelation="or"><NetworkConnect onmatch="exclude" /></RuleGroup>'
        } else { '' }
        $wanted = $wanted.Remove($groups[$i].Index, $groups[$i].Length).Insert($groups[$i].Index, $replacement)
    }
    $effective = @(([xml]$wanted).SelectNodes('//NetworkConnect'))
    if ($effective.Count -ne 1 -or $effective[0].GetAttribute('onmatch') -ne 'exclude' -or
        @($effective[0].ChildNodes | Where-Object { $_.NodeType -eq [Xml.XmlNodeType]::Element }).Count -ne 0) {
        throw 'The managed Sysmon network filter is not collect-all Event ID 3'
    }
}
if ($SocDetectionRules) {
    # The pinned source ships ProcessAccess (10) and ImageLoad (7) as empty include groups, so they log nothing.
    # Replace exactly those two groups, add offensive pipe names, and add FileDeleteDetected (26, logs only, keeps no copy).
    function Set-OnlyOnce([string]$Text, [string]$Pattern, [string]$Replacement) {
        if ([regex]::Matches($Text, $Pattern).Count -ne 1) { throw "Pinned Sysmon layout differs for: $Pattern" }
        return [regex]::Replace($Text, $Pattern, { param($m) $Replacement })
    }
    $processAccess = @'
<RuleGroup name="SOC Event ID 10 - access to LSASS" groupRelation="or"><ProcessAccess onmatch="include"><TargetImage condition="is">C:\Windows\system32\lsass.exe</TargetImage></ProcessAccess></RuleGroup>
	<RuleGroup name="SOC Event ID 10 - expected LSASS readers" groupRelation="or"><ProcessAccess onmatch="exclude">
			<SourceImage condition="end with">\MsMpEng.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\system32\wbem\WmiPrvSE.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\system32\csrss.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\system32\wininit.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\system32\services.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\system32\winlogon.exe</SourceImage>
			<SourceImage condition="is">C:\Windows\Sysmon64.exe</SourceImage>
			<SourceImage condition="is">C:\Program Files\Elastic\Endpoint\elastic-endpoint.exe</SourceImage>
			<Rule name="svchost read-only query" groupRelation="and"><SourceImage condition="is">C:\Windows\system32\svchost.exe</SourceImage><GrantedAccess condition="is">0x1000</GrantedAccess></Rule>
		</ProcessAccess></RuleGroup>
'@
    $imageLoad = @'
<RuleGroup name="SOC Event ID 7 - suspicious image loads" groupRelation="or"><ImageLoad onmatch="include">
			<Rule name="Unsigned library from a user-writable path" groupRelation="and"><Signed condition="is">false</Signed><ImageLoaded condition="contains any">\Users\;\ProgramData\;\Windows\Temp\</ImageLoaded></Rule>
			<Rule name="Minidump library outside system folders" groupRelation="and"><ImageLoaded condition="end with">\dbgcore.dll</ImageLoaded><Image condition="excludes any">\Windows\System32\;\Windows\SysWOW64\;\Program Files\</Image></Rule>
			<Rule name="PowerShell engine in a non-PowerShell process" groupRelation="and"><ImageLoaded condition="contains">System.Management.Automation</ImageLoaded><Image condition="excludes any">\powershell.exe;\powershell_ise.exe;\wsmprovhost.exe;\sdiagnhost.exe</Image></Rule>
		</ImageLoad></RuleGroup>
'@
    $fileDelete = @'
<RuleGroup name="SOC Event ID 26 - deleted scripts, binaries and dumps" groupRelation="or"><FileDeleteDetected onmatch="include">
			<Rule name="Executable content or dump removed from a staging folder" groupRelation="and"><TargetFilename condition="end with any">.exe;.dll;.ps1;.bat;.cmd;.vbs;.js;.hta;.dmp</TargetFilename><TargetFilename condition="contains any">\Temp\;\Users\Public\;\ProgramData\;\Windows\Tasks\</TargetFilename></Rule>
		</FileDeleteDetected></RuleGroup>
	
'@
    $wanted = Set-OnlyOnce $wanted '<RuleGroup name="" groupRelation="or">\s*<ProcessAccess onmatch="include">\s*(?:<!--.*?-->\s*)?</ProcessAccess>\s*</RuleGroup>\s*' $processAccess
    $wanted = Set-OnlyOnce $wanted '<RuleGroup name="" groupRelation="or">\s*<ImageLoad onmatch="include">\s*(?:<!--.*?-->\s*)?</ImageLoad>\s*</RuleGroup>\s*' $imageLoad
    $pipe = '<PipeName condition="contains all">MSSE-;-server</PipeName>'
    $wanted = Set-OnlyOnce $wanted ([regex]::Escape($pipe)) ($pipe + "`n`t`t`t" + '<PipeName condition="contains any">\PSEXESVC;\msagent_;\postex_;\status_</PipeName>')
    $wanted = Set-OnlyOnce $wanted '(?=<RuleGroup name="" groupRelation="or">\s*<ProcessTampering )' $fileDelete
    $wanted = Set-OnlyOnce $wanted '<Sysmon schemaversion="[0-9.]+">' '<Sysmon schemaversion="4.90">'
    [void][xml]$wanted
}
$changed = -not (Test-Path -LiteralPath $DestinationPath)
if (-not $changed) { $changed = [IO.File]::ReadAllText($DestinationPath) -cne $wanted }
if ($changed) {
    $temporary = $DestinationPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temporary, $wanted, [Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $DestinationPath) {
            [IO.File]::Replace($temporary, $DestinationPath, $null)
        } else {
            [IO.File]::Move($temporary, $DestinationPath)
        }
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -ErrorAction Stop }
    }
}
$Ansible.Changed = $changed
$Ansible.Result = @{network_connect_all=$NetworkConnectAll;soc_detection_rules=$SocDetectionRules;configuration_sha256=(Get-FileHash -LiteralPath $DestinationPath -Algorithm SHA256).Hash}
