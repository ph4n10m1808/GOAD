param(
    # Only the root domain has soc_siem: it reads the child domain through the trust.
    [Security.SecureString]$SiemPassword,
    [Parameter(Mandatory=$true)][Security.SecureString]$SoarPassword,
    [bool]$SoarEnabled = $false,
    [string]$RecoverCreatedAccountGuid
)
$ErrorActionPreference = 'Stop'
$Ansible.Changed = $false
Import-Module ActiveDirectory
$domain = Get-ADDomain
$names = switch ($domain.DNSRoot) {
    'sevenkingdoms.local' { 'soc_siem', 'soc_soar' }
    'north.sevenkingdoms.local' { 'soc_soar' }
    default { throw 'Expected a GOAD-Light domain; refusing another directory' }
}
if ($names -contains 'soc_siem' -and -not $SiemPassword) { throw 'The root domain needs the soc_siem password' }
$root = 'C:\ProgramData\Elastic\soc-service-accounts'
if (-not (Test-Path -LiteralPath $root)) { [IO.Directory]::CreateDirectory($root) | Out-Null }
$acl = Get-Acl -LiteralPath $root
$acl.SetAccessRuleProtection($true, $false)
foreach ($sid in @('S-1-5-18','S-1-5-32-544')) {
    $rule = New-Object Security.AccessControl.FileSystemAccessRule(
        (New-Object Security.Principal.SecurityIdentifier($sid)),
        'FullControl','ContainerInherit, ObjectInherit','None','Allow')
    $acl.AddAccessRule($rule)
}
Set-Acl -LiteralPath $root -AclObject $acl
function Write-SocAccountReceipt {
    param([string]$Path, [object]$Record)
    $temp = $Path + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    try {
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(($Record | ConvertTo-Json -Compress))
        $stream = [IO.File]::Open($temp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        if (Test-Path -LiteralPath $Path) {
            $previous = $Path + '.' + [Guid]::NewGuid().ToString('N') + '.previous'
            [IO.File]::Replace($temp,$Path,$previous)
            if (Test-Path -LiteralPath $previous) { Remove-Item -LiteralPath $previous }
        }
        else { [IO.File]::Move($temp,$Path) }
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
    }
}
$lock = [IO.File]::Open((Join-Path $root 'accounts.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try {
$rows = @()
foreach ($legacy in @('soc-siem','soc-soar')) {
    if (Get-ADUser -Filter {SamAccountName -eq $legacy}) {
        throw "Legacy account exists; review migration before creating underscore identities: $legacy"
    }
}
foreach ($name in $names) {
    $expectedEnabled = ($name -eq 'soc_siem') -or $SoarEnabled
    $description = if ($name -eq 'soc_siem') {'SOC SIEM read-only directory identity'}
        elseif ($SoarEnabled) {'SOC SOAR response identity; delegated: enable/disable user, force password change at next logon, edit group membership'}
        else {'SOC SOAR standby identity; response delegation not granted'}
    $secure = if ($name -eq 'soc_siem') { $SiemPassword } else { $SoarPassword }
    $plain = (New-Object Management.Automation.PSCredential('unused',$secure)).GetNetworkCredential().Password
    $passwordBytes = [Text.Encoding]::UTF8.GetBytes($plain)
    $plain = $null
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $fingerprint = [Convert]::ToBase64String($sha.ComputeHash($passwordBytes)) }
    finally { [Array]::Clear($passwordBytes,0,$passwordBytes.Length); $sha.Dispose() }
    $recordPath = Join-Path $root ($name + '.json')
    $account = Get-ADUser -Filter {SamAccountName -eq $name} -Properties Description,MemberOf,PrimaryGroupID,Enabled,ObjectGUID,UserPrincipalName
    $record = $null
    if (Test-Path -LiteralPath $recordPath) { $record = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json }
    if ($record -and ($record.domain_sid -ne $domain.DomainSID.Value -or $record.password_fingerprint -ne $fingerprint)) {
        throw "Controller credentials or domain do not match the managed receipt; refusing rotation/adoption: $name"
    }
    if ($account) {
        # An interrupted creation may leave the original private intent without a GUID.
        # Recover only a caller-reviewed exact GUID in this same domain, never by name alone.
        if ($record -and -not $record.object_guid -and $RecoverCreatedAccountGuid -and
            $account.ObjectGUID.ToString() -eq $RecoverCreatedAccountGuid -and
            $record.domain_sid -eq $domain.DomainSID.Value -and $account.Description -eq $description -and
            $account.PrimaryGroupID -eq 513 -and @($account.MemberOf).Count -eq 0) {
            $record.object_guid = $account.ObjectGUID.ToString()
            Write-SocAccountReceipt -Path $recordPath -Record $record
        }
        if (-not $record -or $account.Description -ne $description -or $record.object_guid -ne $account.ObjectGUID.ToString()) {
            throw "Existing account has no matching managed receipt; do not rotate or adopt: $name"
        }
    } else {
        # Controller stores generated passwords privately before this call.
        # The guest receipt proves ownership; it never contains passwords.
        if (-not $record) {
            $record = [pscustomobject]@{sam_account_name=$name; domain_sid=$domain.DomainSID.Value; object_guid=$null; password_fingerprint=$fingerprint}
            Write-SocAccountReceipt -Path $recordPath -Record $record
        } else {
            throw "Account absent but creation intent exists; recover deliberately rather than rotate: $name"
        }
        New-ADUser -Name $name -SamAccountName $name -UserPrincipalName "$name@$($domain.DNSRoot)" `
            -Path "CN=Users,$($domain.DistinguishedName)" -Description $description `
            -AccountPassword $secure -Enabled $expectedEnabled -ChangePasswordAtLogon $false -PasswordNeverExpires $true
        $Ansible.Changed = $true
        $account = Get-ADUser $name -Properties Description,MemberOf,PrimaryGroupID,Enabled,ObjectGUID,UserPrincipalName
        $record.object_guid = $account.ObjectGUID.ToString()
        Write-SocAccountReceipt -Path $recordPath -Record $record
    }
    if ($record.domain_sid -ne $domain.DomainSID.Value -or $account.PrimaryGroupID -ne 513 -or @($account.MemberOf).Count -ne 0) {
        throw "Unexpected domain or additional membership: $name"
    }
    if ($account.Enabled -ne $expectedEnabled) { throw "Unexpected enabled state; no implicit change: $name" }
    $rows += [pscustomobject]@{name=$name; upn=$account.UserPrincipalName; dn=$account.DistinguishedName;
        object_guid=$account.ObjectGUID.ToString(); enabled=$account.Enabled; additional_groups=@($account.MemberOf);
        domain_sid=$domain.DomainSID.Value}
}
if ($SoarEnabled) {
    # The Shuffle AD workflows need these rights. Members of protected groups such as Domain Admins do not inherit them.
    $sid = (Get-ADUser soc_soar).SID
    $user = [Guid]'bf967aba-0de6-11d0-a285-00aa003049e2'
    $group = [Guid]'bf967a9c-0de6-11d0-a285-00aa003049e2'
    $entry = [ADSI]"LDAP://$($domain.DistinguishedName)"
    $entry.psbase.Options.SecurityMasks = 'Dacl'
    $security = $entry.psbase.ObjectSecurity
    $granted = $false
    foreach ($right in @(
        @('WriteProperty', 'bf967a68-0de6-11d0-a285-00aa003049e2', $user),  # userAccountControl
        @('WriteProperty', 'bf967a0a-0de6-11d0-a285-00aa003049e2', $user),  # pwdLastSet
        @('ExtendedRight', '00299570-246d-11d0-a768-00aa006e0529', $user),  # Reset Password
        @('WriteProperty', 'bf9679c0-0de6-11d0-a285-00aa003049e2', $group)  # member
    )) {
        $present = @($security.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object {
            $_.IdentityReference -eq $sid -and $_.AccessControlType -eq 'Allow' -and $_.ActiveDirectoryRights -eq $right[0] -and
            $_.ObjectType -eq $right[1] -and $_.InheritedObjectType -eq $right[2] -and $_.InheritanceType -eq 'Descendents' })
        if ($present.Count -eq 0) {
            $security.AddAccessRule((New-Object DirectoryServices.ActiveDirectoryAccessRule(
                $sid, $right[0], 'Allow', [Guid]$right[1], 'Descendents', $right[2])))
            $granted = $true
        }
    }
    if ($granted) { $entry.psbase.CommitChanges(); $Ansible.Changed = $true }
}
[pscustomobject]@{domain=$domain.DNSRoot; accounts=$rows; response_delegation=$SoarEnabled} | ConvertTo-Json -Depth 5 -Compress
} finally { $lock.Dispose() }
