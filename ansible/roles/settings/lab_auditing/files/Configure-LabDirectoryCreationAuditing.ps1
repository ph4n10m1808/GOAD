# Event 5137 (object created) needs an audit entry for CreateChild; the default audit list of a domain has none.
$ErrorActionPreference = 'Stop'
$Ansible.Changed = $false
$root = New-Object System.DirectoryServices.DirectoryEntry('LDAP://' + $env:COMPUTERNAME + '/RootDSE')
$domainDN = [string]$root.Properties['defaultNamingContext'][0]
$forestDN = [string]$root.Properties['rootDomainNamingContext'][0]
$contexts = @($root.Properties['namingContexts'] | ForEach-Object { [string]$_ })
$targets = @($domainDN)
foreach ($zone in "DC=DomainDnsZones,$domainDN", "DC=ForestDnsZones,$forestDN") {
    if ($contexts -contains $zone) { $targets += "CN=MicrosoftDNS,$zone" }
}
$everyone = [System.Security.Principal.SecurityIdentifier]'S-1-1-0'
$right = [System.DirectoryServices.ActiveDirectoryRights]::CreateChild
$success = [System.Security.AccessControl.AuditFlags]::Success
$all = [System.DirectoryServices.ActiveDirectorySecurityInheritance]::All
function Get-CreateRule($Acl) {
    @($Acl.GetAuditRules($true, $false, [System.Security.Principal.SecurityIdentifier]) | Where-Object {
        $_.IdentityReference -eq $everyone -and ($_.ActiveDirectoryRights -band $right) -eq $right -and
        ($_.AuditFlags -band $success) -eq $success -and $_.ObjectType -eq [Guid]::Empty -and $_.InheritanceType -eq $all })
}
foreach ($dn in $targets) {
    $path = 'LDAP://' + $env:COMPUTERNAME + '/' + $dn
    $entry = New-Object System.DirectoryServices.DirectoryEntry($path)
    try {
        $entry.psbase.Options.SecurityMasks = [System.DirectoryServices.SecurityMasks]::Sacl
        $acl = $entry.psbase.ObjectSecurity
        if ((Get-CreateRule $acl).Count -eq 0) {
            $acl.AddAuditRule((New-Object System.DirectoryServices.ActiveDirectoryAuditRule($everyone, $right, $success, $all)))
            # The mask limits the write to the audit list; access rights stay as the lab made them.
            $entry.psbase.ObjectSecurity = $acl
            $entry.psbase.CommitChanges()
            $Ansible.Changed = $true
        }
    } finally { $entry.psbase.Dispose() }
    $readback = New-Object System.DirectoryServices.DirectoryEntry($path)
    try {
        $readback.psbase.Options.SecurityMasks = [System.DirectoryServices.SecurityMasks]::Sacl
        if ((Get-CreateRule $readback.psbase.ObjectSecurity).Count -eq 0) { throw "Creation audit entry readback differs: $dn" }
    } finally { $readback.psbase.Dispose() }
}
$Ansible.Result = @{audited=$targets}
