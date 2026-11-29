# Exports all domain computers to CSV (name, OS, IP, last logon).
# Run on the domain controller as Administrator.
New-Item -ItemType Directory -Path C:\Inventory -Force | Out-Null
Get-ADComputer -Filter * -Properties OperatingSystem,IPv4Address,LastLogonDate |
  Select-Object Name,OperatingSystem,IPv4Address,LastLogonDate |
  Export-Csv C:\Inventory\assets.csv -NoTypeInformation
Import-Csv C:\Inventory\assets.csv | Format-Table
