<h1 align="center">Branch-Office-Infrastructure-Lab</h1>

<p align="center">
  A virtual branch office built from scratch: <b>MikroTik RouterOS</b> dual-WAN edge, <b>Windows Server 2022</b> Active Directory, Group Policy, backups, and a <b>WireGuard</b> management VPN.
</p>

<p align="center">
  <img alt="RouterOS" src="https://img.shields.io/badge/MikroTik-RouterOS%207.25-293239">
  <img alt="Windows Server" src="https://img.shields.io/badge/Windows%20Server-2022-0078D4">
  <img alt="Windows 10" src="https://img.shields.io/badge/Client-Windows%2010-0078D4">
  <img alt="WireGuard" src="https://img.shields.io/badge/VPN-WireGuard-88171A">
  <img alt="VMware" src="https://img.shields.io/badge/Platform-VMware%20Workstation%2016-607078">
  <img alt="PowerShell" src="https://img.shields.io/badge/Automation-PowerShell-5391FE">
</p>

---

## Overview

I built this lab to practice the day-to-day work of an **IT Infrastructure & Systems Administrator** hands-on: routing and failover, network segmentation, a Windows domain, endpoint policy, backups, asset tracking, and remote administration over VPN.

It is a lab, not production experience. Everything shown below was built and tested by me, and the [Limitations](#limitations) section states exactly what was and was not verified.

## Contents

1. [Topology](#topology)
2. [Environment and addressing](#environment-and-addressing)
3. [Summary of what was built](#summary-of-what-was-built)
4. [Implementation details](#implementation-details)
   - [Dual-WAN routing and failover](#1-dual-wan-routing-and-failover)
   - [Segmentation and firewall](#2-segmentation-and-firewall)
   - [Active Directory, DNS and DHCP](#3-active-directory-dns-and-dhcp)
   - [Group Policy and endpoint security](#4-group-policy-and-endpoint-security)
   - [Backups](#5-backups)
   - [Asset tracking](#6-asset-tracking)
   - [Management VPN](#7-management-vpn-wireguard)
5. [Key configuration](#key-configuration)
6. [Coverage of typical sysadmin requirements](#coverage-of-typical-sysadmin-requirements)
7. [Limitations](#limitations)
8. [Repository structure](#repository-structure)
9. [Security notes](#security-notes)

---

## Topology

```text
                          Internet
                             |
              +--------------+--------------+
              |                             |
        WAN1 (VMware NAT)          WAN2 (Bridged, host Wi-Fi)
              |                             |
              +--------------+--------------+
                             |
                    +--------+---------+
                    |    CHR-Router    |
                    | MikroTik RouterOS|---- wg-branch 10.99.99.1/24 ---- Admin machine (10.99.99.2)
                    +----+--------+----+
                         |        |
              LAN-Servers|        |LAN-Users
              10.20.10.0/24      10.20.20.0/24
                         |        |
                  +------+--+  +--+------+
                  |  DC02   |  |  PC01   |
                  | AD, DNS |  | Win 10  |
                  | DHCP    |  | (domain)|
                  +---------+  +---------+
```

<p align="center">
  <img src="docs/screenshots/architecture/winbox-interfaces.png" alt="WinBox interface list" width="820"><br>
  <sub><i>Router interfaces in WinBox: WAN1, WAN2, LAN-Servers, LAN-Users and the WireGuard interface.</i></sub>
</p>

## Environment and addressing

| VM | Role | OS | Attached network |
|---|---|---|---|
| **CHR-Router** | Edge router, firewall, NAT, VPN | MikroTik RouterOS 7.25.2 (CHR) | WAN1 (NAT), WAN2 (Bridged), LAN-Servers (VMnet13), LAN-Users (VMnet14) |
| **DC02** | Domain controller, DNS, DHCP, backup | Windows Server 2022 Standard (Evaluation) | VMnet13 |
| **PC01** | Domain-joined client | Windows 10 Education | VMnet14 |

| Segment | Subnet | Gateway | Notes |
|---|---|---|---|
| Servers | `10.20.10.0/24` | `10.20.10.1` | DC02 = `10.20.10.10` (static) |
| Users | `10.20.20.0/24` | `10.20.20.1` | DHCP pool `.100` to `.200`, served by DC02 through DHCP relay |
| WireGuard | `10.99.99.0/24` | `10.99.99.1` | Admin machine = `10.99.99.2` |

Active Directory domain: **`branch.local`**. The lab is isolated from my other labs (separate virtual networks and address space).

## Summary of what was built

| Area | What was done | How it was verified |
|---|---|---|
| Dual-WAN failover | Two uplinks, ECMP default routes with gateway health check | Disconnected each WAN in turn; the other route stayed active |
| Segmentation and firewall | Users and Servers as separate segments; Users reach the DC only on AD ports | Port tests from PC01; firewall rule counters |
| Active Directory | Forest, OUs, domain-joined client, DNS forwarder | ADUC console, domain user login |
| DHCP | Scope for Users, relayed through the router | Lease visible in the DHCP console |
| Group Policy | USB storage block, inactivity lock, password policy | `gpresult`, registry values, `Get-ADDefaultDomainPasswordPolicy` |
| Backups | Scheduled System State backup; router backup and export | `Get-WBSummary` |
| Asset tracking | PowerShell inventory of domain computers to CSV | Script output |
| Management VPN | WireGuard tunnel from admin machine to the lab | Handshake, ping and TCP/445 through the tunnel |

---

## Implementation details

### 1. Dual-WAN routing and failover

- Two uplinks: **WAN1** through VMware NAT and **WAN2** bridged to the host Wi-Fi adapter, both masqueraded.
- Two default routes with **equal distance (ECMP)** and `check-gateway=ping`.
- **Failover was tested in both directions.** Disconnecting either WAN adapter left the other route active, and DC02 kept reaching the internet.

<table>
  <tr>
    <th align="center" width="50%">Action</th>
    <th align="center" width="50%">Result</th>
  </tr>
  <tr>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/02-wan1-adapter-disconnected.png" alt="WAN1 adapter disconnected" width="300"><br>
      <sub><b>WAN1 adapter disconnected</b></sub>
    </td>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/03-routes-wan1-down.png" alt="Routes with WAN1 down" width="420"><br>
      <sub><b>WAN1 route inactive, WAN2 route active</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/04-wan2-adapter-disconnected.png" alt="WAN2 adapter disconnected" width="300"><br>
      <sub><b>WAN2 adapter disconnected</b></sub>
    </td>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/05-routes-wan2-down.png" alt="Routes with WAN2 down" width="420"><br>
      <sub><b>WAN2 route inactive, WAN1 route active</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/06-routes-restored-both-active.png" alt="Both routes restored" width="340"><br>
      <sub><b>Both adapters restored: both routes active (ECMP)</b></sub>
    </td>
    <td align="center" valign="top">
      <img src="docs/screenshots/failover/07-internal-client-internet-check.png" alt="Internet check from DC02" width="420"><br>
      <sub><b>DC02 reaching the internet (TCP/443 checks)</b></sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/architecture/winbox-routes.png" alt="WinBox routes" width="820"><br>
  <sub><i>Routing table in WinBox.</i></sub>
</p>

### 2. Segmentation and firewall

Users and Servers are separate Layer-3 segments behind the router. Users can reach the domain controller **only on the ports Active Directory needs**; all other Users-to-Servers traffic is dropped. Rules are evaluated top to bottom:

| # | Rule | Match | Action |
|---|---|---|---|
| 0 | allow established | `established, related, untracked` | accept |
| 1 | drop invalid | `invalid` | drop |
| 2 | Users to Servers ICMP | `LAN-Users` to `LAN-Servers`, ICMP | accept |
| 3 | Users to DC, AD TCP | to `10.20.10.10`, TCP `53, 88, 135, 389, 445, 464, 636, 3268, 3269` | accept |
| 4 | Users to DC, AD UDP | to `10.20.10.10`, UDP `53, 88, 123, 389, 464` | accept |
| 5 | Users to DC, RPC dynamic | to `10.20.10.10`, TCP `49152-65535` | accept |
| 6 | Drop other Users to Servers | `LAN-Users` to `LAN-Servers` | drop |

<p align="center">
  <img src="docs/screenshots/firewall/winbox-filter-rules.png" alt="WinBox firewall filter rules" width="820"><br>
  <sub><i>Filter rules with live counters. The final drop rule has matched traffic (1 packet, 936 B).</i></sub>
</p>

Test results from PC01 (Users segment) to DC02:

```text
Test-NetConnection 10.20.10.10 -Port 445    ->  TcpTestSucceeded : True
Test-NetConnection 10.20.10.10 -Port 389    ->  TcpTestSucceeded : True
Test-NetConnection 10.20.10.10 -Port 3389   ->  TcpTestSucceeded : False   (ping succeeds)
gpupdate /force                             ->  Computer and User policy updated successfully
```

> RDP was also not enabled on DC02, so the 3389 result alone does not prove the firewall rule. The drop-rule counter above is the better evidence.

### 3. Active Directory, DNS and DHCP

- Forest `branch.local` with DNS and a forwarder for internet name resolution.
- OUs `Branch-Users` and `Branch-Computers`, a test user, and PC01 joined to the domain.
- DHCP scope for the Users network, served from DC02 through **DHCP Relay** on the router.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/active-directory/aduc-branch-computers.png" alt="Branch-Computers OU" width="400"><br>
      <sub><b>Branch-Computers OU contains PC01</b></sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/active-directory/aduc-branch-users.png" alt="Branch-Users OU" width="400"><br>
      <sub><b>Branch-Users OU contains the test user</b></sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/dhcp/dhcp-address-leases.png" alt="DHCP address leases" width="820"><br>
  <sub><i>DHCP console: PC01 received 10.20.20.100 through the relay.</i></sub>
</p>

<p align="center">
  <img src="docs/screenshots/active-directory/pc01-domain-user-login.png" alt="Domain user session on PC01" width="820"><br>
  <sub><i>PC01 session signed in with a domain account.</i></sub>
</p>

### 4. Group Policy and endpoint security

GPO **`Endpoint-Security-Baseline`**, linked to the `Branch-Computers` OU (servers are not affected):

- USB mass-storage disabled (`USBSTOR\Start = 4`)
- Machine inactivity lock after 600 seconds

Domain password policy: minimum length 10, complexity enabled, 90-day maximum age, lockout after 5 failed attempts.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/gpo/gpmc-scope.png" alt="GPMC scope" width="400"><br>
      <sub><b>GPO linked to Branch-Computers</b></sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/gpo/gpmc-details.png" alt="GPMC details" width="400"><br>
      <sub><b>GPO details: enabled, owned by Domain Admins</b></sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/gpo/gpresult-applied.png" alt="gpresult on PC01" width="400"><br>
      <sub><b><code>gpresult</code> on PC01: policy applied from DC02</b></sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/gpo/registry-values.png" alt="Registry values on PC01" width="400"><br>
      <sub><b>Registry confirms <code>Start = 4</code> and <code>InactivityTimeoutSecs = 600</code></b></sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/gpo/password-policy.png" alt="Default domain password policy" width="720"><br>
  <sub><i>Default domain password policy.</i></sub>
</p>

### 5. Backups

- **Windows Server Backup (System State)**, scheduled daily at 02:00 to a dedicated disk. One backup completed successfully.
- **MikroTik**: a binary backup and a text export were taken. They are not stored in this repository because they can contain secrets.

<p align="center">
  <img src="docs/screenshots/backup/backup-summary.png" alt="Get-WBSummary output" width="720"><br>
  <sub><i><code>Get-WBSummary</code>: last backup successful, next run scheduled.</i></sub>
</p>

### 6. Asset tracking

A PowerShell script exports every domain computer (name, OS, IP, last logon) to CSV: [`scripts/asset-inventory.ps1`](scripts/asset-inventory.ps1).

<p align="center">
  <img src="docs/screenshots/inventory/asset-inventory.png" alt="Asset inventory output" width="720"><br>
  <sub><i>Inventory output for DC02 and PC01.</i></sub>
</p>

### 7. Management VPN (WireGuard)

- WireGuard interface on the router with one peer for the admin machine.
- Through the tunnel, ping and TCP/445 to DC02 succeed.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/vpn/wireguard-client-handshake.png" alt="WireGuard client" width="380"><br>
      <sub><b>Client active, handshake completed</b></sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="docs/screenshots/vpn/router-peers.png" alt="Router peers" width="400"><br>
      <sub><b>Peer configured on the router</b></sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/vpn/ping-through-tunnel.png" alt="Ping through the tunnel" width="720"><br>
  <sub><i>Ping and TCP/445 to DC02 through the tunnel (interface <code>branch-lab</code>, source <code>10.99.99.2</code>).</i></sub>
</p>

---

## Key configuration

**RouterOS**

```routeros
# Dual WAN: ECMP routes with gateway health check
/ip route add dst-address=0.0.0.0/0 gateway=192.168.180.2 distance=1 check-gateway=ping
/ip route add dst-address=0.0.0.0/0 gateway=192.168.100.1 distance=1 check-gateway=ping

# DHCP relay for the Users segment
/ip dhcp-relay add name=relay-users interface=LAN-Users dhcp-server=10.20.10.10 local-address=10.20.20.1

# WireGuard management VPN
/interface wireguard add name=wg-branch listen-port=13231
/ip address add address=10.99.99.1/24 interface=wg-branch
/interface wireguard peers add interface=wg-branch public-key="<admin-public-key>" allowed-address=10.99.99.2/32
```

**PowerShell**

```powershell
# GPO baseline linked to the computers OU
$gpo = New-GPO -Name "Endpoint-Security-Baseline"
Set-GPRegistryValue -Name $gpo.DisplayName -Key "HKLM\SYSTEM\CurrentControlSet\Services\USBSTOR" -ValueName "Start" -Type DWord -Value 4
Set-GPRegistryValue -Name $gpo.DisplayName -Key "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -ValueName "InactivityTimeoutSecs" -Type DWord -Value 600
New-GPLink -Name $gpo.DisplayName -Target "OU=Branch-Computers,DC=branch,DC=local"

# Domain password policy
Set-ADDefaultDomainPasswordPolicy -Identity branch.local -MinPasswordLength 10 -ComplexityEnabled $true `
  -MaxPasswordAge 90.00:00:00 -LockoutThreshold 5 -LockoutDuration 00:15:00 -LockoutObservationWindow 00:15:00
```

## Coverage of typical sysadmin requirements

| Area | Covered in this lab |
|---|---|
| MikroTik RouterOS: routing, failover, firewall, VPN | Yes |
| Windows Server: AD, GPO, DNS, DHCP | Yes |
| Backups | Yes (scheduled System State, router backup) |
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
- Windows evaluation licenses and lab-only credentials.

## Repository structure

```text
Branch-Office-Infrastructure-Lab/
|-- README.md
|-- .gitignore
|-- scripts/
|   `-- asset-inventory.ps1
`-- docs/
    `-- screenshots/
        |-- architecture/
        |-- failover/
        |-- firewall/
        |-- active-directory/
        |-- dhcp/
        |-- gpo/
        |-- backup/
        |-- inventory/
        `-- vpn/
```

## Security notes

No passwords, private keys, or router backups are stored in this repository (see `.gitignore`). Screenshots contain only lab addressing and public keys.
