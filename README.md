# Branch-Office-Infrastructure-Lab

A small branch-office infrastructure built from scratch in VMware Workstation: a **MikroTik RouterOS** edge router with dual-WAN failover, a **Windows Server 2022** domain controller (AD, DNS, DHCP, GPO, Backup), a domain-joined Windows 10 client, and a **WireGuard** management VPN.

I built this lab to practice the day-to-day work of an IT Infrastructure & Systems Administrator hands-on, rather than only reading about it. It is a lab, not production experience, and the [Limitations](#limitations) section says exactly what was and was not tested.

## Architecture

| VM | Role | OS | Network |
|---|---|---|---|
| CHR-Router | Edge router, firewall, NAT, VPN | MikroTik RouterOS 7.25.2 (CHR) | WAN1 (NAT), WAN2 (Bridged), LAN-Servers (VMnet13), LAN-Users (VMnet14) |
| DC02 | Domain controller, DNS, DHCP, Backup | Windows Server 2022 (Evaluation) | VMnet13 |
| PC01 | Domain-joined client | Windows 10 Education | VMnet14 |

| Segment | Subnet | Gateway |
|---|---|---|
| Servers | 10.20.10.0/24 | 10.20.10.1 (DC02 = 10.20.10.10) |
| Users | 10.20.20.0/24 (DHCP 100-200) | 10.20.20.1 |
| WireGuard | 10.99.99.0/24 | 10.99.99.1 |

Domain: `branch.local`. The lab is fully isolated from my other labs (separate VMnets and address space).

![CHR-Router VM](docs/screenshots/architecture/vm-chr-router.png)
![WinBox interfaces](docs/screenshots/architecture/winbox-interfaces.png)
![WinBox routes](docs/screenshots/architecture/winbox-routes.png)

## What was implemented

### 1. Dual-WAN routing and failover (MikroTik)
- Two uplinks (WAN1 via VMware NAT, WAN2 bridged to the host Wi-Fi), both masqueraded.
- Two default routes with equal distance (ECMP) and `check-gateway=ping`.
- **Failover tested in both directions:** disconnecting either WAN adapter left the other route active, and an internal host kept reaching the internet.

| Step | Evidence |
|---|---|
| WAN1 adapter connected | ![](docs/screenshots/failover/01-wan1-adapter-connected.png) |
| WAN1 adapter disconnected | ![](docs/screenshots/failover/02-wan1-adapter-disconnected.png) |
| Routes with WAN1 down (WAN1 inactive, WAN2 active) | ![](docs/screenshots/failover/03-routes-wan1-down.png) |
| WAN2 adapter disconnected | ![](docs/screenshots/failover/04-wan2-adapter-disconnected.png) |
| Routes with WAN2 down (WAN2 inactive, WAN1 active) | ![](docs/screenshots/failover/05-routes-wan2-down.png) |
| Both restored (both active, ECMP) | ![](docs/screenshots/failover/06-routes-restored-both-active.png) |
| DC02 reaching the internet during the tests | ![](docs/screenshots/failover/07-internal-client-internet-check.png) |

### 2. Segmentation and firewall
- Users and Servers are separate Layer-3 segments behind the router.
- Users can reach the domain controller only on the ports AD needs (DNS, Kerberos, LDAP/LDAPS, SMB, RPC, Global Catalog, NTP); other Users-to-Servers traffic is dropped.
- DHCP Relay on the router serves the Users segment from DC02 (lease visible in the DHCP console below).

![DHCP address leases](docs/screenshots/dhcp/dhcp-address-leases.png)

![WinBox firewall filter rules with counters](docs/screenshots/firewall/winbox-filter-rules.png)

The rule list above shows the counters: established traffic and the AD-port accept rules are matching, and the final `Drop other Users->Servers` rule has matched traffic (1 packet, 936 B).

Results from PC01 (Users segment) to DC02:

```text
Test-NetConnection 10.20.10.10 -Port 445   -> TcpTestSucceeded : True
Test-NetConnection 10.20.10.10 -Port 389   -> TcpTestSucceeded : True
Test-NetConnection 10.20.10.10 -Port 3389  -> TcpTestSucceeded : False   (ping succeeds)
gpupdate /force                            -> Computer and User policy updated successfully
```

DHCP relay result on PC01:

```text
IPv4 Address . . . : 10.20.20.100
Default Gateway  . : 10.20.20.1
DNS Suffix . . . . : branch.local
```

Note: RDP was also not enabled on DC02, so the 3389 result alone does not prove the firewall rule. The drop-rule counter above is the better evidence, and the AD ports working while the rest of Users-to-Servers is restricted is the intended behavior.

### 3. Active Directory, DNS, DHCP
- Forest `branch.local`, DNS forwarder, DHCP scope for the Users network.
- OUs `Branch-Users` and `Branch-Computers`; a test user, and PC01 joined to the domain.

![Computers OU](docs/screenshots/active-directory/aduc-branch-computers.png)
![Users OU](docs/screenshots/active-directory/aduc-branch-users.png)
![Domain user login on PC01](docs/screenshots/active-directory/pc01-domain-user-login.png)

### 4. Group Policy and endpoint security
GPO `Endpoint-Security-Baseline`, linked to the `Branch-Computers` OU:
- USB mass-storage disabled (`USBSTOR Start = 4`)
- Machine inactivity lock after 600 seconds

Domain password policy: minimum length 10, complexity on, 90-day maximum age, lockout after 5 attempts.

![GPMC scope: linked to Branch-Computers](docs/screenshots/gpo/gpmc-scope.png)
![GPMC details](docs/screenshots/gpo/gpmc-details.png)
![gpresult](docs/screenshots/gpo/gpresult-applied.png)
![Registry values](docs/screenshots/gpo/registry-values.png)
![Password policy](docs/screenshots/gpo/password-policy.png)

### 5. Backups
- Windows Server Backup (System State), scheduled daily at 02:00 to a dedicated disk; one backup completed successfully.
- MikroTik: binary backup and a text export were taken. They are not stored in this repository because they can contain secrets.

![Backup summary](docs/screenshots/backup/backup-summary.png)

### 6. Asset tracking
A PowerShell script exports every domain computer (name, OS, IP, last logon) to CSV: [`scripts/asset-inventory.ps1`](scripts/asset-inventory.ps1).

![Inventory](docs/screenshots/inventory/asset-inventory.png)

### 7. Management VPN (WireGuard)
- WireGuard interface on the router with one peer for the admin machine.
- Through the tunnel, ping and TCP/445 to DC02 succeed.

![WireGuard client](docs/screenshots/vpn/wireguard-client-handshake.png)
![Router peers](docs/screenshots/vpn/router-peers.png)
![Ping through tunnel](docs/screenshots/vpn/ping-through-tunnel.png)

## Key commands

```routeros
# Dual WAN (ECMP + gateway health check)
/ip route add dst-address=0.0.0.0/0 gateway=192.168.180.2 distance=1 check-gateway=ping
/ip route add dst-address=0.0.0.0/0 gateway=192.168.100.1 distance=1 check-gateway=ping

# DHCP relay for the Users segment
/ip dhcp-relay add name=relay-users interface=LAN-Users dhcp-server=10.20.10.10 local-address=10.20.20.1
```

```powershell
# GPO baseline
$gpo = New-GPO -Name "Endpoint-Security-Baseline"
Set-GPRegistryValue -Name $gpo.DisplayName -Key "HKLM\SYSTEM\CurrentControlSet\Services\USBSTOR" -ValueName "Start" -Type DWord -Value 4
Set-GPRegistryValue -Name $gpo.DisplayName -Key "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -ValueName "InactivityTimeoutSecs" -Type DWord -Value 600
New-GPLink -Name $gpo.DisplayName -Target "OU=Branch-Computers,DC=branch,DC=local"
```

## Coverage of typical sysadmin requirements

| Area | Covered in this lab |
|---|---|
| MikroTik RouterOS, failover, firewall, VPN | Yes |
| Windows Server: AD, GPO, DNS, DHCP | Yes |
| Backups | Yes (System State, scheduled) |
| Endpoint security | Yes (GPO baseline) |
| Asset tracking | Basic (AD inventory to CSV) |
| ERP support, Google Workspace administration | **No** (studying separately) |

## Limitations

Stated plainly, so nothing here is oversold:

- **Load balancing is configured, not measured.** Both routes are active (ECMP), but I did not capture a clean per-connection distribution test. Weighted balancing (PCC with mangle) is a next step.
- **No 802.1Q VLAN tagging.** Segments are separate virtual networks in VMware; in production they would be VLANs on a trunk to a managed switch.
- **WAN2 is a bridged Wi-Fi adapter**, so it simulates a second ISP rather than being a real second line.
- **Single domain controller**, and no restore test of the System State backup.
- **The VPN was tested from the host over the lab network**, not from the public internet.
- Windows evaluation licenses; lab credentials only.

## Security notes

No passwords, private keys, or router backups are stored in this repository (see `.gitignore`).
