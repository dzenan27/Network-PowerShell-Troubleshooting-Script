<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=gradient&customColorList=6,11,20&height=200&section=header&text=NetWatch&fontSize=42&fontColor=ffffff&animation=fadeIn&desc=Network%20Troubleshooting%20%7C%20Outage%20Isolation%20%2B%20Incident%20Response&descAlignY=68&descSize=18" alt="NetWatch banner" />

**PowerShell monitor that pinpoints *where* intermittent internet drops happen: Wi-Fi, LAN, WAN, or DNS.**

![Status](https://img.shields.io/badge/Active-2ea44f?style=for-the-badge)
![Type](https://img.shields.io/badge/Portfolio_Project-7b2cbf?style=for-the-badge)
[![Author](https://img.shields.io/badge/Built_by-Dzenan_Muratovic-00b4d8?style=for-the-badge)](https://github.com/dzenan27)

<br/>

![PowerShell](https://img.shields.io/badge/PowerShell-5391FE?style=flat-square&logo=powershell&logoColor=white)
![.NET](https://img.shields.io/badge/.NET-512BD4?style=flat-square&logo=dotnet&logoColor=white)
![Windows](https://img.shields.io/badge/Windows_10%2F11-0078D4?style=flat-square&logo=windows&logoColor=white)
![Wireshark](https://img.shields.io/badge/Wireshark-1679A7?style=flat-square&logo=wireshark&logoColor=white)
![Nmap](https://img.shields.io/badge/Nmap-4682B4?style=flat-square)

<br/>

**Jump to:**
[Overview](#overview) • [Demo](#demo) • [Architecture](#architecture) • [Methodology](#methodology) • [Verdicts](#verdicts) • [Coverage](#coverage) • [Findings](#findings) • [Limitations](#limitations) • [Setup](#setup) • [Files](#files)

</div>

---

<a id="overview"></a>
## 🔍 What This Does

NetWatch tests every hop between your PC and the internet once per second, logs the results to CSV, and labels each outage with the layer where the connection broke. It turns "my internet keeps dropping" into timestamped evidence you can act on or hand to an ISP.

- 📶 **Wi-Fi link:** association state, SSID, BSSID, signal, channel, band
- 🏠 **LAN:** ping to the default gateway (router)
- 🌐 **WAN:** parallel pings to Cloudflare (`1.1.1.1`) and Google (`8.8.8.8`)
- 🔤 **DNS:** live lookup sent straight to the configured DNS server, bypassing the local cache
- 🚨 **Event detection:** outage start/end, roaming (BSSID change), channel changes (DFS radar events)
- 📊 **Summary on exit:** outage count, average duration per verdict, and a timestamp list to correlate with other logs

---

<a id="demo"></a>
## 🎬 Demo

A real capture of WAN flapping: the gateway stays at 0 ms while both internet targets drop and recover repeatedly.

<img width="807" height="476" alt="image" src="https://github.com/user-attachments/assets/053c5d27-9713-425c-a371-f19775910326" />

---

<a id="architecture"></a>
## 🏗️ How It Works

```mermaid
flowchart TD
    START["Every 1 second"] --> PROBE

    subgraph PROBE["Probes (run in parallel, 1s timeout)"]
        WIFI["netsh wlan<br/>link state · signal · channel"]
        GW["Ping default gateway"]
        CF["Ping 1.1.1.1"]
        GG["Ping 8.8.8.8"]
        DNS["Resolve-DnsName<br/>direct to DNS server"]
    end

    PROBE --> Q1{"Wi-Fi<br/>disconnected?"}
    Q1 -- yes --> V1["WIFI_DISCONNECTED"]
    Q1 -- no --> Q2{"Gateway<br/>unreachable?"}
    Q2 -- yes --> V2["LAN_DOWN"]
    Q2 -- no --> Q3{"Both internet<br/>targets down?"}
    Q3 -- yes --> V3["WAN_DOWN"]
    Q3 -- no --> Q4{"DNS<br/>failed?"}
    Q4 -- yes --> V4["DNS_FAIL"]
    Q4 -- no --> Q5{"One internet<br/>target down?"}
    Q5 -- yes --> V5["PARTIAL_LOSS"]
    Q5 -- no --> V6["OK"]

    V1 & V2 & V3 & V4 & V5 & V6 --> LOG["CSV row + console line<br/>outage start/end events"]
```

<details>
<summary><b>Text version</b></summary>

<br/>

```
EVERY SECOND
├── Probes (parallel, 1s timeout)
│   ├── Wi-Fi state       — netsh wlan show interfaces
│   ├── Default gateway   — ICMP ping
│   ├── 1.1.1.1 / 8.8.8.8 — ICMP ping (two providers)
│   └── DNS               — Resolve-DnsName -Server <configured DNS> -DnsOnly
│
├── Verdict (first failing layer wins)
│   ├── WIFI_DISCONNECTED → laptop lost association
│   ├── LAN_DOWN          → router unreachable
│   ├── WAN_DOWN          → router up, internet down
│   ├── DNS_FAIL          → internet up, names not resolving
│   ├── PARTIAL_LOSS      → one internet target down
│   └── OK
│
└── Output
    ├── netwatch_<timestamp>.csv         — one row per second
    ├── netwatch_events_<timestamp>.log  — outage, roaming, channel events
    └── Summary on Ctrl+C                — counts, averages, timestamps
```

</details>

---

<a id="methodology"></a>
## 🧠 Troubleshooting Methodology

NetWatch follows a bottom-up, layer-by-layer approach. The first layer that fails is the layer that broke.

| Hop tested | Method | If it fails… | OSI layer |
|---|---|---|---|
| Wi-Fi link | `netsh wlan show interfaces` | RF interference, weak signal, deauth, AP reboot, driver | L1 / L2 |
| Default gateway | ICMP to router | Router or local network problem | L2 / L3 |
| `1.1.1.1` + `8.8.8.8` | Parallel ICMP, two providers | Modem, ISP line, or ISP network | L3 (WAN) |
| DNS lookup | Direct query to configured server | DNS server outage or DNS hijack | L7 |

**Why two internet targets?** If only one fails, that provider has a problem. If both fail at the same moment, the shared path (your WAN link) is down.

**Why query DNS directly?** Windows caches lookups. Sending the query straight to the configured server with `-DnsOnly` tests the server, not the cache.

---

<a id="verdicts"></a>
## 🚦 Verdicts

| Verdict | Meaning | Where to look next |
|---|---|---|
| ![OK](https://img.shields.io/badge/OK-2ea44f?style=flat-square) | Every hop responding | Nothing |
| ![PARTIAL_LOSS](https://img.shields.io/badge/PARTIAL__LOSS-f0ad4e?style=flat-square) | One internet target unreachable | Provider-specific issue or routing |
| ![DNS_FAIL](https://img.shields.io/badge/DNS__FAIL-f0ad4e?style=flat-square) | Internet up, lookups failing | DNS server settings, router DNS, hijack check |
| ![WAN_DOWN](https://img.shields.io/badge/WAN__DOWN-d73a49?style=flat-square) | Router up, internet down | Modem logs (T3/T4 timeouts, signal levels), ISP |
| ![LAN_DOWN](https://img.shields.io/badge/LAN__DOWN-d73a49?style=flat-square) | Router unreachable | Router health, cabling, ARP table |
| ![WIFI_DISCONNECTED](https://img.shields.io/badge/WIFI__DISCONNECTED-d73a49?style=flat-square) | Laptop lost Wi-Fi association | `netsh wlan show wlanreport`, channel/DFS, deauth capture |

---

<a id="coverage"></a>
## 🗺️ Fault & Threat Coverage Matrix

| Cause | NetWatch signal | Confirm with |
|---|---|---|
| ISP line / modem instability | `WAN_DOWN` with latency spikes before drops | Modem event log, signal levels |
| Router failure or overheating | `LAN_DOWN` | Router system log |
| DFS radar channel change | `CHANNEL CHANGED` then `WIFI_DISCONNECTED` | Router log, wlanreport |
| Mesh / AP roaming issues | `BSSID CHANGED` near outages | Wi-Fi controller logs |
| Deauthentication attack | Repeated `WIFI_DISCONNECTED` | Wireshark in monitor mode: `wlan.fc.type_subtype == 0x0c` |
| ARP spoofing | Gateway latency anomalies / `LAN_DOWN` | `arp -a`, Wireshark: `arp.duplicate-address-detected` |
| Rogue DHCP server | Gateway or DNS server changes mid-run | Wireshark: `dhcp.option.dhcp == 2` |
| DNS hijack | `DNS_FAIL` or unexpected DNS server | `nslookup` against router vs `1.1.1.1` |

---

<a id="findings"></a>
## 📋 Real-World Findings

NetWatch was built to diagnose a home connection that dropped for short periods at random times.

**Run:** 2026-12-15, 21:24–21:30 (about 6 minutes, 1-second samples)

| Time | Observation | Duration |
|---|---|---|
| 21:27:25 | Both internet targets unreachable, gateway at 0 ms | ~10–14 s |
| 21:28:05 | Same pattern, followed by a 3 s DNS stall | ~4 s |
| 21:29:12 | Latency rose from 16 ms to 534 ms, then flapped down/up about 5 times | ~25 s |

**Conclusion:** the gateway answered in 0–1 ms on every sample, including during outages, which rules out the PC, Wi-Fi, and the local network. Cloudflare and Google failed together, which isolates the fault to the WAN side (modem, line, or ISP). Latency spikes before each drop point to an unstable line rather than a clean outage.

**Next steps:** modem event log review (T3/T4 timeouts), signal-level check, and a direct-to-modem test to clear the router.

---

**🛡️ Mitigation:** correlate NetWatch timestamps with a rolling Wireshark capture, the Windows WLAN event log, and the modem/router logs. One source rarely proves a cause by itself.

---

<a id="setup"></a>
## ⚙️ Setup

<details open>
<summary><b>▶️ Run NetWatch</b></summary>

<br/>

1. Clone this repo or download `NetWatch.ps1`
2. If Windows blocks the downloaded file, run `Unblock-File .\NetWatch.ps1`
3. Run it:

```powershell
powershell -ExecutionPolicy Bypass -File .\NetWatch.ps1
```

4. Leave it running until a few drops happen, then press **Ctrl+C** for the summary

</details>

<details>
<summary><b>🔧 Parameters</b></summary>

<br/>

| Parameter | Default | Description |
|---|---|---|
| `-LogDir` | `%USERPROFILE%\NetWatch` | Where the CSV and event log are saved |
| `-DnsTestName` | `example.com` | Hostname used for the DNS test |
| `-IntervalMs` | `1000` | Time between samples, in milliseconds |

```powershell
powershell -ExecutionPolicy Bypass -File .\NetWatch.ps1 -LogDir C:\NetWatch -DnsTestName example.com
```

</details>

<details>
<summary><b>🦈 Pair with Wireshark</b></summary>

<br/>

Run a rolling capture next to NetWatch so each outage is recorded:

```powershell
& "C:\Program Files\Wireshark\dumpcap.exe" -i "Wi-Fi" -b filesize:100000 -b files:20 -w C:\NetWatch\cap.pcapng
```

Open the capture file that covers an outage timestamp and set **View → Time Display Format → Time of Day**.

</details>

<details>
<summary><b>🧰 Companion commands</b></summary>

<br/>

```powershell
netsh wlan show wlanreport                     # Wi-Fi disconnect history + reason codes
tracert -d 8.8.8.8                             # find the ISP's first hop
pathping -n 8.8.8.8                            # per-hop packet loss
arp -a                                         # duplicate MACs = possible ARP spoofing
Get-NetTCPConnection -State Established        # active connections by process
```

</details>

---

<a id="output"></a>
## 📊 CSV Output

| Column | Description |
|---|---|
| `Timestamp` | Sample time (`yyyy-MM-dd HH:mm:ss`) |
| `Gateway` | Default gateway IP in use |
| `GW_ms` / `Cloudflare_ms` / `Google_ms` | Round-trip time; blank = timeout |
| `DNS_ms` | Lookup time; blank = failed |
| `WiFiState` / `SSID` / `BSSID` | Wi-Fi association details |
| `Signal` / `Channel` / `Band` | Radio details |
| `Verdict` | `OK`, `PARTIAL_LOSS`, `DNS_FAIL`, `WAN_DOWN`, `LAN_DOWN`, `WIFI_DISCONNECTED` |

---

<a id="files"></a>
## 📁 Project Files

```
Network-Troubleshooting-Scripting/
├── NetWatch.ps1                   # Connectivity monitor + outage classifier
├── README.md                      # This file
└── assets/
    └── netwatch-outage.png        # Console screenshot used in the demo
```

---

<div align="center">

*NetWatch is a portfolio and educational project demonstrating layered network troubleshooting and incident-response evidence gathering. Only monitor or capture traffic on networks you own or are authorized to test.*

[![GitHub](https://img.shields.io/badge/More_projects-dzenan27-181717?style=for-the-badge&logo=github)](https://github.com/dzenan27)
[![LinkedIn](https://img.shields.io/badge/Connect_on_LinkedIn-0A66C2?style=for-the-badge)](https://www.linkedin.com/in/dzenanm)

<img src="https://capsule-render.vercel.app/api?type=waving&color=gradient&customColorList=6,11,20&height=100&section=footer" alt="footer" />

</div>
