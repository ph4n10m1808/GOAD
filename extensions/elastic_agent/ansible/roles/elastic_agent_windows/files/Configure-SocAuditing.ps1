$ErrorActionPreference = 'Stop'
$root = 'C:\ProgramData\Elastic'
New-Item -Path $root -ItemType Directory -Force | Out-Null
# Operator requested native audit settings without creating guest backups.
$names = @('Logon', 'Logoff', 'Special Logon', 'Account Lockout',
    'Credential Validation', 'Process Creation', 'Security System Extension',
    'Other Object Access Events', 'File Share', 'Detailed File Share', 'Audit Policy Change',
    'Authentication Policy Change', 'User Account Management',
    'Computer Account Management', 'Security Group Management',
    # 5156/5157: which process opened or was refused a network connection.
    'Filtering Platform Connection', 'Filtering Platform Policy Change', 'Other Policy Change Events',
    # Object access is logged only where a SACL asks for it: LSASS and SAM have one, the registry keys get one below.
    'Kernel Object', 'Handle Manipulation', 'SAM', 'Registry', 'Removable Storage', 'File System',
    # 4703 of the service accounts is frequent: the same ingest pipeline drops it.
    'Token Right Adjusted Events',
    # 4674 is frequent: the SOC ingest pipeline logs-system.security@custom keeps only what the rules use.
    'Sensitive Privilege Use', 'DPAPI Activity', 'Plug and Play Events',
    'Authorization Policy Change', 'Other Logon/Logoff Events')
$isDC = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ProductOptions').ProductType -eq 'LanmanNT'
if ($isDC) {
    $names += @('Directory Service Access', 'Directory Service Changes',
        'Kerberos Authentication Service', 'Kerberos Service Ticket Operations')
}
if (Get-Service CertSvc -ErrorAction SilentlyContinue) { $names += 'Certification Services' }
$before = @(& auditpol.exe /get /category:* /r | ConvertFrom-Csv)
$changed = @()
foreach ($name in $names) {
    $row = @($before | Where-Object { $_.Subcategory -eq $name })
    if ($row.Count -ne 1) { throw "Cannot identify English GOAD audit subcategory: $name" }
    if ($row[0].'Inclusion Setting' -ne 'Success and Failure') {
        & auditpol.exe /set "/subcategory:$name" /success:enable /failure:enable | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Audit policy update failed: $name" }
        $changed += $name
    }
}
$settings = @(
    @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit', 'ProcessCreationIncludeCmdLine_Enabled', 1),
    @('HKLM:\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging', 'EnableScriptBlockLogging', 1),
    @('HKLM:\Software\Policies\Microsoft\Windows\PowerShell\ModuleLogging', 'EnableModuleLogging', 1),
    # Audit only; do not set NTLM deny/block policy or harden deliberate lab conditions.
    @('HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0', 'AuditReceivingNTLMTraffic', 2)
)
if ($isDC) {
    $settings += ,@('HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\Parameters', 'AuditNTLMInDomain', 7)
    # Event 1644 in Directory Service: every LDAP search with client, account and filter (values from Microsoft Defender for Identity).
    $ntds = 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS'
    $settings += ,@("$ntds\Diagnostics", '15 Field Engineering', 5)
    foreach ($name in 'Expensive Search Results Threshold', 'Inefficient Search Results Threshold', 'Search Time Threshold (msecs)') {
        $settings += ,@("$ntds\Parameters", $name, 1)
    }
}
# Outgoing value1 means audit, not deny. Preserve an existing deny value2.
$ntlmPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0'
$outgoingNtlm = (Get-ItemProperty -Path $ntlmPath -Name RestrictSendingNTLMTraffic -ErrorAction SilentlyContinue).RestrictSendingNTLMTraffic
if ($null -eq $outgoingNtlm -or $outgoingNtlm -eq 0) {
    $settings += ,@($ntlmPath, 'RestrictSendingNTLMTraffic', 1)
}
foreach ($item in $settings) {
    if (-not (Test-Path $item[0])) {
        New-Item -Path $item[0] -Force | Out-Null
    }
    $value = (Get-ItemProperty -Path $item[0] -Name $item[1] -ErrorAction SilentlyContinue).($item[1])
    if ($value -ne $item[2]) {
        New-ItemProperty -Path $item[0] -Name $item[1] -Value $item[2] -PropertyType DWord -Force | Out-Null
        $changed += $item[1]
    }
    if ((Get-ItemProperty -Path $item[0] -Name $item[1]).($item[1]) -ne $item[2]) {
        throw "Registry audit setting readback differs: $($item[1])"
    }
}
# Registry keys the detection rules watch through 4656, 4657 and 4663. Only the audit list changes.
$everyone = [Security.Principal.SecurityIdentifier]'S-1-1-0'
$write = [Security.AccessControl.RegistryRights]'SetValue,CreateSubKey,Delete'
$read = [Security.AccessControl.RegistryRights]'QueryValues'
$auditKeys = @(
    # Defender protects its own Exclusions key from this; Sysmon 13 covers it.
    @('SOFTWARE\Microsoft\.NETFramework', $write),
    @('SYSTEM\CurrentControlSet\Control\Lsa', $write),
    @('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $write),
    @('SOFTWARE\Microsoft\Windows\CurrentVersion\WINEVT\Channels\Microsoft-Windows-Sysmon/Operational', $write),
    @('SOFTWARE\Microsoft\Windows\CurrentVersion\WINEVT\Publishers\{5770385f-c22a-43e0-bf4c-06f5698ffbd9}', $write),
    @('SAM', $read),
    @('SYSTEM\CurrentControlSet\Control\Lsa\JD', $read), @('SYSTEM\CurrentControlSet\Control\Lsa\Skew1', $read),
    @('SYSTEM\CurrentControlSet\Control\Lsa\GBG', $read), @('SYSTEM\CurrentControlSet\Control\Lsa\Data', $read)
)
$missingAuditKeys = @()
foreach ($item in $auditKeys) {
    try { $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($item[0], 'ReadWriteSubTree', 'ReadPermissions,ChangePermissions') }
    catch { $key = $null }
    if (-not $key) { $missingAuditKeys += $item[0]; continue }
    try {
        $acl = $key.GetAccessControl('Audit')
        $present = @($acl.GetAuditRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object {
            $_.IdentityReference -eq $everyone -and ($_.RegistryRights -band $item[1]) -eq $item[1] -and $_.AuditFlags -eq 'Success, Failure' })
        if ($present.Count -eq 0) {
            $acl.AddAuditRule((New-Object Security.AccessControl.RegistryAuditRule($everyone, $item[1], 'ContainerInherit', 'None', 'Success,Failure')))
            $key.SetAccessControl($acl)
            $changed += "audit $($item[0])"
        }
    } finally { $key.Dispose() }
}
# Files the rules watch: deletion and renaming in the user profiles (SDelete), reading the data of Signal and Teams.
# Run this script again after one of these applications is installed.
$auditFolders = @(,@('C:\Users', [Security.AccessControl.FileSystemRights]'Delete'))
foreach ($app in 'Signal', 'Microsoft\Teams') {
    Get-Item "C:\Users\*\AppData\Roaming\$app" -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $auditFolders += ,@($_.FullName, [Security.AccessControl.FileSystemRights]'ReadData') }
}
foreach ($item in $auditFolders) {
    $folder = Get-Item -LiteralPath $item[0] -Force
    $acl = $folder.GetAccessControl('Audit')
    $present = @($acl.GetAuditRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object {
        $_.IdentityReference -eq $everyone -and ($_.FileSystemRights -band $item[1]) -eq $item[1] })
    if ($present.Count -eq 0) {
        $acl.AddAuditRule((New-Object Security.AccessControl.FileSystemAuditRule($everyone, $item[1], 'ContainerInherit,ObjectInherit', 'None', 'Success')))
        $folder.SetAccessControl($acl)
        $changed += "audit $($item[0])"
    }
}
# The defaults (20 MB and 15 MB) keep only a few hours of these events while the Agent is stopped.
$logSize = 128MB
$largeLogs = @('Security', 'Microsoft-Windows-PowerShell/Operational')
if ($isDC) { $largeLogs += 'Directory Service' }
foreach ($log in $largeLogs) {
    if ((Get-WinEvent -ListLog $log).MaximumSizeInBytes -ge $logSize) { continue }
    & wevtutil.exe sl $log "/ms:$logSize"
    if ($LASTEXITCODE -ne 0) { throw "Cannot enlarge the $log log" }
    $changed += "$log log size"
}
$modules = 'HKLM:\Software\Policies\Microsoft\Windows\PowerShell\ModuleLogging\ModuleNames'
if (-not (Test-Path $modules)) {
    New-Item -Path $modules -Force | Out-Null
}
if ((Get-ItemProperty -Path $modules -Name '*' -ErrorAction SilentlyContinue).'*' -ne '*') {
    New-ItemProperty -Path $modules -Name '*' -Value '*' -PropertyType String -Force | Out-Null
    $changed += 'PowerShell module wildcard'
}
if ((Get-ItemProperty -Path $modules -Name '*').'*' -ne '*') {
    throw 'PowerShell module wildcard readback differs'
}
$enabledChannels = @()
$missingChannels = @()
$channels = @(
    'Application', 'Security', 'System', 'Windows PowerShell',
    'Microsoft-Windows-PowerShell/Operational', 'Microsoft-Windows-TaskScheduler/Operational',
    'Microsoft-Windows-PrintService/Operational', 'Microsoft-Windows-Bits-Client/Operational',
    'Microsoft-Windows-CodeIntegrity/Operational', 'Microsoft-Windows-GroupPolicy/Operational',
    'Microsoft-Windows-NTLM/Operational', 'Microsoft-Windows-SmbClient/Security',
    'Microsoft-Windows-SMBClient/Connectivity',
    'Microsoft-Windows-SMBServer/Audit', 'Microsoft-Windows-SMBServer/Connectivity',
    'Microsoft-Windows-SMBServer/Operational', 'Microsoft-Windows-SMBServer/Security',
    'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational',
    'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational',
    'Microsoft-Windows-RemoteDesktopServices-RdpCoreTS/Operational',
    'Microsoft-Windows-Security-Netlogon/Operational',
    'Microsoft-Windows-PrintService/Admin',
    'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall',
    'Microsoft-Windows-AppXDeploymentServer/Operational', 'Microsoft-Windows-DNS-Client/Operational',
    'Microsoft-Windows-AppxPackaging/Operational', 'Microsoft-Windows-AppModel-Runtime/Admin',
    'Microsoft-Windows-Shell-Core/Operational', 'Microsoft-Windows-LSA/Operational',
    'Microsoft-Windows-DriverFrameworks-UserMode/Operational', 'Microsoft-Windows-Diagnosis-Scripted/Operational',
    'Microsoft-Windows-Security-Mitigations/KernelMode', 'Microsoft-Windows-Security-Mitigations/UserMode',
    'Microsoft-IIS-Configuration/Operational',
    'Microsoft-Windows-WinRM/Operational', 'Microsoft-Windows-WMI-Activity/Operational',
    'Microsoft-Windows-AppLocker/EXE and DLL', 'Microsoft-Windows-AppLocker/MSI and Script',
    'Microsoft-Windows-AppLocker/Packaged app-Deployment', 'Microsoft-Windows-AppLocker/Packaged app-Execution',
    'Microsoft-Windows-Windows Defender/Operational', 'Microsoft-Windows-WindowsUpdateClient/Operational',
    'Setup',
    'Microsoft-Windows-CertificateServices-Deployment/Operational',
    'Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational',
    'Microsoft-Windows-CertificateServicesClient-Lifecycle-User/Operational',
    'Microsoft-Windows-TerminalServices-RDPClient/Operational', 'Microsoft-Windows-VHDMP-Operational',
    'Microsoft-Windows-Crypto-DPAPI/BackUpKeySvc', 'Microsoft-Windows-CAPI2/Operational',
    'Microsoft-Windows-Kerberos/Operational'
)
if ($isDC) { $channels += @('Active Directory Web Services','DFS Replication','Directory Service','DNS Server','Microsoft-Windows-DNSServer/Audit') }
foreach ($channel in $channels) {
    $currentChannel = Get-WinEvent -ListLog $channel -ErrorAction SilentlyContinue
    if (-not $currentChannel) {
        if ($channel -in @('Application','Security','System','Windows PowerShell','Microsoft-Windows-PowerShell/Operational','Microsoft-Windows-TaskScheduler/Operational')) { throw "Required Windows event channel missing: $channel" }
        $missingChannels += $channel
        continue
    }
    if ([string]$currentChannel.LogType -in @('Analytical','Analytic','Debug')) { throw "Refusing noisy trace channel: $channel" }
    if ($currentChannel.IsEnabled) { continue }
    & wevtutil.exe sl $channel /e:true
    if ($LASTEXITCODE -ne 0) { throw "Cannot enable channel $channel" }
    if (-not (Get-WinEvent -ListLog $channel).IsEnabled) { throw "Channel readback differs: $channel" }
    $enabledChannels += $channel
    $changed += $channel
}
$after = @(& auditpol.exe /get /category:* /r | ConvertFrom-Csv)
foreach ($name in $names) {
    if (($after | Where-Object { $_.Subcategory -eq $name }).'Inclusion Setting' -ne 'Success and Failure') {
        throw "Audit readback differs: $name"
    }
}
[pscustomobject]@{host=$env:COMPUTERNAME; utc=(Get-Date).ToUniversalTime().ToString('o');
    subcategories=$names.Count; changed=$changed; command_line=$true; powershell_scriptblock=$true;
    powershell_module=$true;
    enabled_channels=$enabledChannels; missing_channels=$missingChannels; missing_audit_keys=$missingAuditKeys;
    ntlm_incoming_audit=$true; ntlm_domain_audit=$isDC} | ConvertTo-Json -Compress
