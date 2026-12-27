# https://www.thehacker.recipes/ad/movement/kerberos/delegations/constrained#with-protocol-transition
# The service SPN must not name the DC: CIFS/winterfell belongs to WINTERFELL$ through its HOST SPN.
$wrong = 'CIFS/winterfell.north.sevenkingdoms.local'
if ((Get-ADUser -Identity "jon.snow" -Properties servicePrincipalName).servicePrincipalName -contains $wrong) {
    Set-ADUser -Identity "jon.snow" -ServicePrincipalNames @{Remove=$wrong}
}
Set-ADUser -Identity "jon.snow" -ServicePrincipalNames @{Add='CIFS/thewall.north.sevenkingdoms.local'}
Get-ADUser -Identity "jon.snow" | Set-ADAccountControl -TrustedToAuthForDelegation $true
Set-ADUser -Identity "jon.snow" -Add @{'msDS-AllowedToDelegateTo'=@('CIFS/winterfell.north.sevenkingdoms.local','CIFS/winterfell')}