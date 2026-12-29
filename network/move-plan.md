---
tags: [homelab, network, checklist, tutorial, guide]
pending: [HB-171]
---

# 📦 Relocation & Router Adaptation Operating Plan — Mnemocine

Master guide for physically relocating the homelab to a new residence and adapting routers (from the ISP router to the final dedicated router), guaranteeing **100% plug-and-play operation**, **zero reconfiguration on the servers** and **full preservation of Zero Trust isolation**.

---

## 1. The Golden Rule: "Adapt the Router to the Homelab, Never the Homelab to the Router"

In Mnemocine, kernel firewall rules (`ufw`), Wake-on-LAN daemons (`hl-wol-relay`), local streaming discovery (`Punktfunk`) and peer-to-peer synchronisation (`Syncthing`) depend on the physical local subnet **`192.168.3.0/24`** and on specific fixed IPs.

If you try to change the homelab to fit the arbitrary subnet that the ISP modem ships with by default (such as `192.168.1.1` or `192.168.0.1`), you will have to rewrite firewall rules on 4 machines, reconfigure WoL scripts, adjust container configs and re-pair dozens of smart devices.

**The Plug & Play Solution (5 minutes of router configuration):**
Configure the router of the new residence to take the IP **`192.168.3.1`**, register the 4 server DHCP reservations and keep the same Wi-Fi SSID/password. The moment the network cables are plugged into the gigabit switch, **everything will work from the first second, without touching a single line of code on the servers**.

---

## 2. Canonical DHCP Reservation Matrix (MAC Table)

Register these static reservations (DHCP Reservation / Static Leases) in the router management interface:

| Host | Physical Interface | MAC Address | Required LAN IP | Critical LAN Role |
|---|---|---|---|---|
| **`kururu`** | `mlan0` (Wi-Fi) | `00:50:43:02:fe:01` | **`192.168.3.55`** | 24/7 battery-backed WoL sentinel (sends and receives WoL) |
| **`kavure`** | `enp1s0` (Ethernet) | `d0:94:66:ad:f3:c4` | **`192.168.3.41`** | Swarm Leader, Home Assistant, Pi-hole, WoL peer |
| **`psicopompo`** | `eno1` (Ethernet) | `d0:94:66:de:8b:58` | **`192.168.3.100`** | Workstation, central NFS NAS, GPU worker, WoL peer |
| **`kuaray`** | `enp7s0` (Ethernet) | `a4:1f:72:fb:9a:36` | **`192.168.3.200`** | Standby mirror, *arr multimedia suite, P2P |

> [!IMPORTANT]
> **LAN subnet:** `192.168.3.0/24`  
> **Router IP (Gateway):** `192.168.3.1`  
> **Subnet mask:** `255.255.255.0`  
> **Dynamic DHCP pool:** `192.168.3.101` to `192.168.3.199` (leaves ranges 2–99 and 200–254 for static infrastructure IPs).

---

## 3. Phase 1: Arrival at the New House (ISP Router)

When the new internet is installed, the technician will leave a standard ISP Wi-Fi modem/router (Vivo, Claro, Oi, etc.). Follow this checklist immediately:

### Step 1 — Access the ISP Router
1. Connect a laptop or phone to the Wi-Fi/LAN port of the new router.
2. Open the factory default IP (usually `192.168.1.1` or `192.168.0.1`) with the user/password on the device label.

### Step 2 — Change the LAN Addressing
1. Go to **Local Network (LAN / DHCP Server)**.
2. Change the **Router / Gateway IP** to: `192.168.3.1`.
3. Change the **Mask**: `255.255.255.0`.
4. Configure the DHCP server range: start at `192.168.3.101` and end at `192.168.3.199`.
5. Save the changes. (The router will restart DHCP; disconnect and reconnect your device to get a `192.168.3.x` IP).

### Step 3 — Register the 4 Static Reservations
1. Open the new panel at `http://192.168.3.1`.
2. Go to **DHCP Static Lease / IP Address Reservation**.
3. Add the 4 entries from the **MAC Table in Section 2**.

### Step 4 — Wi-Fi Network Configuration (IoT Preservation & Password Strategy)

> [!WARNING]
> Checked 2026-12-28: do **not** isolate the Tuya lamps as written below without first changing how they are used. Home Assistant controls them over the LAN and the `kururu` power sentinel reads four silent lamps as a power cut ([`kururu-power-sentinel.md`](../services/kururu-power-sentinel.md)). Besides the four servers, reserve the lamps (`.36`–`.39`) and the `kuaray` Wi-Fi: full list in [`topology.md`](topology.md#gateway-configuration).

1. **Instant Initial Preservation:**
   * Set the **SSID (Network Name)** to exactly the **same name** used in the previous house.
   * Set the **Password** to exactly the **same previous** WPA2/WPA3 password (even if it is simple).
   * *Result:* Smart bulbs (Tuya/SmartLife), ESP32 sensors, tablets, consoles and phones will reconnect automatically without anything having to be reset.
2. **Painless Weak Password Mitigation (Two-SSID Strategy):**
   * *The dilemma:* On small farms/rural areas, a weak Wi-Fi password faces no physical proximity threat; in urban areas or gated communities it is a risk vector. However, changing the Wi-Fi password would force you to climb ladders and re-pair dozens of Tuya/Sonoff bulbs one by one.
   * *The solution (Two SSIDs):*
     * **SSID 1 — `MinhaRede-IoT` (2.4 GHz only):** Keeps the old/weak name and password. Exclusively for bulbs, plugs and sensors. With **Client Isolation** enabled on the router, these devices cannot talk to personal computers or to the Homelab (only to the cloud/Home Assistant).
     * **SSID 2 — `MinhaRede` (5 GHz / 6 GHz):** Ultra-strong password (WPA3 / long passphrase). Exclusively for phones, laptops and household computers. Since humans type the password only once (or scan a QR Code), you get maximum security without touching a single bulb.

### Step 5 — Mandatory Security Hardening on the ISP Modem
1. **Disable UPnP (Universal Plug and Play):** Go to *Advanced / Security / UPnP* and select **Disabled**. This prevents applications on the network from requesting WAN port openings without your knowledge.
2. **Disable DMZ:** Make sure the **DMZ** option is **Disabled** (blank field).
3. **Port Forwarding:** Make sure there is **no forwarded port**.

### Step 6 — Connect the Physical Infrastructure
1. Connect a Cat6 network cable from a LAN port of the ISP router to port 1 of your **Gigabit Switch**.
2. Connect `psicopompo`, `kavure` and `kuaray` to the remaining switch ports.
3. Power on the machines. They will receive exactly the same local IPs and the Tailscale mesh will come up automatically.

---

## 4. Phase 2: Moving to Your Own Dedicated Router (Final Phase)

When you acquire the final router to take full control of the edge:

### Target Architecture

```text
               [Fibra Óptica / WAN Externa]
                            │
                            ▼
               [Modem/ONT da Operadora]
                    (Modo Bridge)
                            │ Cabo Ethernet (Porta WAN)
                            ▼
              ┌───────────────────────────┐
              │  Roteador Dedicado Próprio│  ← OPNsense / UniFi / OpenWrt
              │     (Gateway 192.168.3.1) │
              └─────────────┬─────────────┘
                            │
             ┌──────────────┴──────────────┐
             ▼                             ▼
   [Switch Gigabit Homelab]      [Access Point Wi-Fi]
   - psicopompo (192.168.3.100)  - VLAN IoT (Lâmpadas, Tuya)
   - kavure     (192.168.3.41)   - VLAN Principal (Móveis)
   - kuaray     (192.168.3.200)  - VLAN Visitantes
   - kururu     (192.168.3.55)
```

### 1. Router Hardware Recommendations
* **Option A — x86 Mini PC with OPNsense / pfSense (Recommended for Homelabbers):**
  * Intel N100 or N305 Mini PC with 2 to 4 2.5 GbE Ethernet ports (Intel i226-V), 8–16 GB RAM and NVMe.
  * *Advantages:* Enterprise-grade operating system, top-tier stateful firewall, native IDS/IPS (Suricata), native WireGuard/Tailscale, fine-grained DNS control and zero software limitations.
* **Option B — Managed Dedicated Appliance (UniFi Cloud Gateway Ultra / Express):**
  * *Advantages:* Integrated graphical interface, visual client topology, excellent VLAN support and easy management from the phone.
* **Option C — Commercial Router with OpenWrt (e.g. GL.iNet Flint 2 / GL-MT6000 or TP-Link with OpenWrt):**
  * *Advantages:* Cost-benefit, powerful integrated Wi-Fi 6, open Linux kernel.

### 2. ISP Modem Configuration
1. Request or configure the ISP modem in **Bridge Mode**.
2. The modem disables routing and internal Wi-Fi, becoming only a media converter (ONT).
3. Connect the cable from LAN port 1 of the ISP modem to the **WAN** port of your dedicated router.
4. On your own router, configure the WAN connection (via **PPPoE** with the ISP login or **DHCP Client**, depending on the provider).

### 3. Own Router Configuration
1. Configure the LAN interface with IP **`192.168.3.1/24`**.
2. Carry the DHCP reservation table from Section 2 over to the new router.
3. Configure **Local DNS**: point the primary DHCP DNS to the **Pi-hole on Kavure (`100.124.146.77` or `192.168.3.41`)** and the secondary to **AdGuard on Ybytu (`100.115.253.109`)**.
4. Enable **native IPv6** via DHCPv6 Prefix Delegation (`/56` or `/64`).

### 4. VLAN Segmentation (Next Security Level)
With your own router, you can segregate the physical network into zones:

> [!WARNING]
> Checked 2026-12-28: the IoT rule below (only `8123/tcp` to Kavure) would break local lamp control and the `kururu` mains witness. Also allow `kavure` and `kururu` to reach the lamps on TCP `6668`, keep the current Wi-Fi name and password on the IoT network so nothing is paired again, and update the lamp IPs wherever they are hard-coded if the subnet changes (HB-171).

* **VLAN 10 (Homelab / Management):** `192.168.3.0/24` — Wired servers (`psicopompo`, `kavure`, `kuaray`). Full access.
* **VLAN 20 (IoT / Smart Home):** `192.168.20.0/24` — Bulbs, Tuya plugs, sensors.
  * *Firewall rule:* IoT devices may only talk to the internet and to the Home Assistant port on Kavure (`8123/tcp`), but they **cannot scan or access Psicopompo or the other servers**.
* **VLAN 30 (Family & Personal Devices):** `192.168.30.0/24` — Personal computers, phones and consoles.
* **VLAN 40 (Guests):** `192.168.40.0/24` — Full client isolation (internet access only).

---

## 5. Post-Move Verification Checklist

After powering everything on in the new house, run this quick validation battery in the Psicopompo terminal:

```bash
# 1. Validar conectividade física com o novo roteador e nós locais
ping -c 3 192.168.3.1    # Gateway (Roteador)
ping -c 3 192.168.3.41   # Kavure
ping -c 3 192.168.3.200  # Kuaray
ping -c 3 192.168.3.55   # Kururu

# 2. Validar se a malha Tailscale reestabeleceu todos os túneis
tailscale status

# 3. Testar disparo de Wake-on-LAN na LAN local
curl http://127.0.0.1:9096/wake/kavure

# 4. Validar montagem do NAS central (NFS) nos nós clientes
ssh kavure "df -h | grep BACKUP"
ssh kuaray "df -h | grep nas"

# 5. Executar auditoria de superfície de ataque do Stenio Sentinel
stenio --ports
stenio --scope all
```

If all 5 tests succeed, the move was 100% transparent and frictionless.

---

## 6. References & Linked Documents

* [`topology.md`](topology.md) — Physical topology and gigabit cabling
* [`ports.md`](ports.md) — Canonical port and trust zone matrix
* [`../services/wol-relay.md`](../services/wol-relay.md) — Wake-on-LAN architecture and MACs
* [`../guides/ufw-lan-runbook.md`](../guides/ufw-lan-runbook.md) — UFW firewall policies and LAN subnet
* [`../guides/security-baseline.md`](../guides/security-baseline.md) — Zero Trust security baseline
