<h1 align="center">Branch-Office-Infrastructure-Lab</h1>

<p align="center">
  <b>A virtual branch office built from scratch</b><br>
  MikroTik RouterOS dual-WAN edge &nbsp;|&nbsp; Windows Server 2022 Active Directory &nbsp;|&nbsp; Group Policy &nbsp;|&nbsp; Backups &nbsp;|&nbsp; WireGuard VPN
</p>

<p align="center">
  <img alt="RouterOS" src="https://img.shields.io/badge/MikroTik-RouterOS%207.25-293239?style=for-the-badge">
  <img alt="Windows Server" src="https://img.shields.io/badge/Windows%20Server-2022-0078D4?style=for-the-badge">
  <img alt="Active Directory" src="https://img.shields.io/badge/Active%20Directory-branch.local-0078D4?style=for-the-badge">
  <img alt="WireGuard" src="https://img.shields.io/badge/VPN-WireGuard-88171A?style=for-the-badge">
  <img alt="PowerShell" src="https://img.shields.io/badge/Automation-PowerShell-5391FE?style=for-the-badge">
  <img alt="VMware" src="https://img.shields.io/badge/Platform-VMware%20Workstation-607078?style=for-the-badge">
</p>

---

## Overview

This lab recreates the core infrastructure of a small branch office so I could practice the day-to-day work of an **IT Infrastructure & Systems Administrator** hands-on: dual-WAN routing and failover, network segmentation and firewalling, a Windows domain, endpoint policy, backups, asset tracking, and remote administration over a VPN.

> [!NOTE]
> This is a lab, not production experience. Everything shown here was built and tested by me, and the [Limitations](#limitations) section states exactly what was and was not verified.

### Highlights

| | |
|---|---|
| **3** virtual machines | Router, domain controller, domain-joined client |
| **2** internet uplinks | ECMP routes with gateway health checks; failover tested in both directions |
| **2** isolated segments | Servers and Users, separated by a 7-rule stateful firewall |
| **1** Active Directory domain | `branch.local` with OUs, DHCP relay and a GPO endpoint baseline |
| **1** scheduled backup job | Windows Server Backup (System State), daily |
| **1** management VPN | WireGuard tunnel to the lab, verified with handshake, ping and TCP/445 |

## Contents

1. [Architecture](#architecture)
2. [Environment and addressing](#environment-and-addressing)
3. [Validation summary](#validation-summary)
4. [Implementation details](#implementation-details)
5. [Design decisions](#design-decisions)
6. [Lessons learned](#lessons-learned)
7. [Key configuration](#key-configuration)
8. [Coverage of typical sysadmin requirements](#coverage-of-typical-sysadmin-requirements)
9. [Limitations](#limitations)
10. [Roadmap](#roadmap)
11. [Repository structure](#repository-structure)
12. [Security notes](#security-notes)
13. [Author](#author)

---

## Architecture

```mermaid
flowchart TB
    NET((Internet))
    W1["WAN1<br/>VMware NAT"]
    W2["WAN2<br/>Bridged (host Wi-Fi)"]
    R["CHR-Router<br/>MikroTik RouterOS 7.25"]
    S["LAN-Servers<br/>10.20.10.0/24"]
    U["LAN-Users<br/>10.20.20.0/24"]
    DC["DC02<br/>AD, DNS, DHCP<br/>10.20.10.10"]
    PC["PC01<br/>Windows 10<br/>domain-joined"]
    ADM["Admin machine<br/>10.99.99.2"]

    NET --- W1 --- R
    NET --- W2 --- R
    R --- S --- DC
    R --- U --- PC
    ADM -. "WireGuard 10.99.99.0/24" .- R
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

## Validation summary

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | Disconnect WAN1 adapter | Internet stays up through WAN2 | Passed |
| 2 | Disconnect WAN2 adapter | Internet stays up through WAN1 | Passed |
| 3 | Reconnect both adapters | Both routes active again (ECMP) | Passed |
| 4 | PC01 to DC02 on TCP 445 and 389 | Allowed | Passed |
| 5 | PC01 to DC02 on TCP 3389 | Not reachable | Blocked (see note in [firewall section](#2-segmentation-and-firewall)) |
| 6 | PC01 requests an IP address | Lease from DC02 through the relay | Passed (`10.20.20.100`) |
| 7 | GPO applied on PC01 | `Endpoint-Security-Baseline` listed in `gpresult` | Passed |
| 8 | GPO settings in the registry | `USBSTOR Start = 4`, `InactivityTimeoutSecs = 600` | Passed |
| 9 | System State backup | Last backup successful, next run scheduled | Passed |
| 10 | Asset inventory script | Lists DC02 and PC01 | Passed |
| 11 | WireGuard tunnel | Handshake, ping and TCP/445 to DC02 | Passed |
| 12 | Load-balancing distribution | Connections spread across both WANs | **Not measured** |

---

## Implementation details

### 1. Dual-WAN routing and failover

- **WAN1** through VMware NAT and **WAN2** bridged to the host Wi-Fi adapter, both masqueraded.
- Two default routes with **equal distance (ECMP)** and `check-gateway=ping`.
- **Failover was tested in both directions.** Disconnecting either WAN adapter left the other route active, and DC02 kept reaching the internet.

```mermaid
flowchart LR
    A["Gateway health check<br/>(ping, check-gateway)"] --> B{"Gateway<br/>reachable?"}
    B -- Yes --> C["Route stays active"]
    B -- No --> D["Route marked inactive"]
    D --> E["Traffic uses the<br/>remaining route"]
```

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

> [!NOTE]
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

## Design decisions

| Decision | Reasoning |
|---|---|
| ECMP routes with `check-gateway=ping` | Both uplinks stay active, and a dead gateway is removed from the routing table automatically. It is simple and needs no scripting. |
| Firewall allows only AD ports from Users to the DC | Least privilege: clients can authenticate and apply policy but cannot reach other services on the server segment. |
| DHCP served by the domain controller through relay | One DHCP source tied to AD DNS, with the router relaying across segments instead of running a second DHCP server. |
| GPO linked to the computers OU, not the whole domain | Endpoint restrictions such as USB blocking should not apply to servers. |
| Dedicated backup disk | A backup stored on the same disk as the data it protects is not a backup. |
| Separate VMnets and address space | Keeps this lab fully independent from my other lab environments. |

## Lessons learned

Real issues I hit and how I resolved them:

- **Bridged WAN2 on Wi-Fi.** The second uplink first stayed in `searching` for an IP. Binding the bridged network explicitly to the physical Wi-Fi adapter in the Virtual Network Editor fixed it.
- **ICMP results were misleading.** Pings through VMware NAT showed `TTL exceeded` noise and odd packet-loss numbers. I switched to TCP-based checks (`Test-NetConnection`, `fetch`) and the routing table for evidence.
- **Domain join errors.** The join first failed with `Access is denied`, then with a DNS error about locating the domain controller. I verified the client's DNS settings and re-registered the DC's DNS records (`ipconfig /registerdns`, `nltest /dsregdns`) before retrying.
- **Wrong machine, wrong scope.** A domain-join command run on the DC itself failed because it was already in the domain, and `gpresult /scope computer` needed an elevated session. Both were reminders to confirm where a command is running and with what privileges.
- **Backup target.** The first backup attempt failed because no second disk existed yet. I added a dedicated disk, then re-ran the policy.

## Key configuration

<details>
<summary><b>RouterOS</b> (routing, DHCP relay, WireGuard)</summary>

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

</details>

<details>
<summary><b>PowerShell</b> (GPO baseline and password policy)</summary>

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

</details>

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

> [!WARNING]
> Stated plainly, so nothing here is oversold.

- **Load balancing is configured, not measured.** Both routes are active (ECMP), but I did not capture a clean per-connection distribution test.
- **No 802.1Q VLAN tagging.** Segments are separate virtual networks in VMware; in production they would be VLANs on a trunk to a managed switch.
- **WAN2 is a bridged Wi-Fi adapter**, so it simulates a second ISP rather than being a real second line.
- **Single domain controller**, and no restore test of the System State backup.
- **The VPN was tested from the host over the lab network**, not from the public internet.
- Windows evaluation licenses and lab-only credentials.

## Roadmap

Planned improvements (not yet implemented):

- [ ] Weighted load balancing with PCC and mangle rules, plus a measured distribution test
- [ ] Failover that checks a public address rather than only the next hop (recursive routing or Netwatch)
- [ ] 802.1Q VLANs on a managed switch or bridge VLAN filtering
- [ ] Second domain controller and a documented System State restore test
- [ ] Forward router and domain controller logs to Splunk, connecting this lab to my [SOC lab](https://github.com/ahhmedmostafaa/SOC-SIEM-SOAR-HomeLab)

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

## Author

**Ahmed Mostafa Hussein** | SOC Analyst and Cybersecurity Analyst, Cairo

[Portfolio](https://ahhmedmostafaa.github.io/My_Portfolio/) &nbsp;|&nbsp; [LinkedIn](https://www.linkedin.com/in/ahmedmostafahussein) &nbsp;|&nbsp; [GitHub](https://github.com/ahhmedmostafaa)
