# https://www.thehacker.recipes/ad/movement/kerberos/delegations/constrained#without-protocol-transition
# Delegation needs no extra SPN here: castelblack$ already has HOST. HTTP/winterfell belongs to WINTERFELL$.
$wrong = 'HTTP/winterfell.north.sevenkingdoms.local'
if ((Get-ADComputer -Identity "castelblack$" -Properties servicePrincipalName).servicePrincipalName -contains $wrong) {
    Set-ADComputer -Identity "castelblack$" -ServicePrincipalNames @{Remove=$wrong}
}
Set-ADComputer -Identity "castelblack$" -Add @{'msDS-AllowedToDelegateTo'=@('HTTP/winterfell.north.sevenkingdoms.local','HTTP/winterfell')}
# Set-ADComputer -Identity "castelblack$" -Add @{'msDS-AllowedToDelegateTo'=@('CIFS/winterfell.north.sevenkingdoms.local','CIFS/winterfell')}