---
tags: [homelab, automation, sops]
pending: [HB-165]
---

# LG webOS Developer Mode + Nuvio TV (friend's TV)

Handoff of 2026-12-18, incorporated into the vault the same day. The LG TV at the friend's house runs **Nuvio TV** sideloaded through Developer Mode. Developer Mode expires unless its session is renewed, so the renewal is the only recurring duty.

## State (as delivered 2026-12-18)

| Item | Value |
|---|---|
| TV | LG webOS, kernel `LGwebOSTV 5.4.96-115.30.mole.2 aarch64` |
| LAN IP at setup | `192.168.1.110` (friend's home network; not a fleet host, not on the tailnet) |
| App | Nuvio TV `space.nuvio.webos` **1.6.5**, installed in `/media/developer/apps/usr/palm/applications/space.nuvio.webos/` |
| Source | https://github.com/NuvioMedia/NuvioTVSmart/releases/tag/1.6.5, asset `NuvioTV-webOS-1.6.5.ipk` (17696666 bytes) |
| Launch test | `luna-send-pub launch` → `{"returnValue": true}` |
| Dev Mode timer at delivery | ~999 h (~41 days), renewed through the LG endpoint |
| Renewal endpoint test | `{"result":"success","errorCode":"200","errorMsg":"GNL"}` |

Source: the handoff `handoff-lg-webos-nuvio.txt` (2026-12-18), tested by the previous agent on the TV. Not re-verified from this host: the TV is on another network.

## Secret

The session token lives **only** in the sops store as `LG_WEBOS_DEVMODE_SESSION_TOKEN` (added 2026-12-18; two age recipients confirmed). Read it with:

```fish
/mnt/NVME_PCI/secrets/sops-decrypt.sh LG_WEBOS_DEVMODE_SESSION_TOKEN
```

Its origin on the TV is `/var/luna/preferences/devmode_enabled`. The handoff also carried the Key Server passphrase of the day; it is a one-session value that changes when the Key Server is toggled, so it is **not stored**. A new one is shown on the TV when needed.

## Renewal

```fish
set tok (/mnt/NVME_PCI/secrets/sops-decrypt.sh LG_WEBOS_DEVMODE_SESSION_TOKEN)
xh --check-status --timeout 20 GET "https://developer.lge.com/secure/ResetDevModeSession.dev" sessionToken==$tok
```

- Success prints `{"result":"success","errorCode":"200","errorMsg":"GNL"}`.
- `ERR_005` / "Check user session" means the timer already reached 0, LG invalidated the token and the TV removed sideloaded apps. Recovery is manual: re-enable Developer Mode on the TV, then read a new token from `/var/luna/preferences/devmode_enabled` and update the store.
- The endpoint works from the open internet; it needs neither the TV's network nor the Key Server. Run it at least every 3 days (the timer is ~41 days).
- **Scheduled** since 2026-12-18 (HB-164): `hl-lg-devmode-renew.timer` on psicopompo, `OnCalendar=*-*-1/3 12:00:00`, `Persistent=true`, running `/usr/local/bin/lg-devmode-renew.sh` (source: `mnemocine/scripts/lg-devmode-renew.sh`). It reads the token from sops and passes it to curl on stdin. A failure triggers `notify-backup-failure@`. Why psicopompo and not GitHub Actions: the token stays in the sops store, and the host already runs every `hl-*` timer. Check: `systemctl list-timers hl-lg-devmode-renew.timer`; run now: `sudo systemctl start hl-lg-devmode-renew.service`; success logs `LG Developer Mode session renewed: {"result":"success",...}`.

## Reinstall or update over SSH (only if ever needed)

Nuvio 1.6.2+ on webOS 5+ updates itself from inside the app (`applicationinstall.devmode`), so this is a fallback. It needs to be on the TV's LAN.

1. TV, Developer Mode app: **Key Server ON**.
2. Fetch and unlock the key: `curl -sfL http://<TV_IP>:9991/webos_rsa -o webos_rsa_enc`, then `openssl rsa -in webos_rsa_enc -passin pass:<PASSPHRASE> -out webos_rsa; chmod 600 webos_rsa`.
3. Connect (legacy RSA flags are required): `ssh -i webos_rsa -p 9922 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa prisoner@<TV_IP>`.
4. Upload without `scp` (absent on the TV): `ssh ... prisoner@<TV_IP> "cat > /media/developer/temp/app.ipk" < app.ipk`.
5. Install: `/usr/bin/luna-send-pub -i -f luna://com.webos.appInstallService/dev/install '{"id":"space.nuvio.webos","ipkUrl":"/media/developer/temp/app.ipk","subscribe":true}'`.
6. Open: `/usr/bin/luna-send-pub -n 1 -f luna://com.webos.applicationManager/launch '{"id":"space.nuvio.webos"}'`.
7. Delete the uploaded IPK and the decrypted key; turn **Key Server OFF** again.

## Pitfalls found during setup

- The Developer Mode app accepts only a native LG User ID + password, not Google sign-in. The LG "forgot password" flow for a Google-linked account failed (code accepted by e-mail, then "invalid e-mail"). The fix was a **new LG account created without SSO** at https://webostv.developer.lge.com/ (country Brazil), confirmed by e-mail, logged in once on the portal, then used in the TV app. It need not match the account signed in to the TV settings.
- Port 9922 (SSH) can be open while 9991 (Key Server) refuses: turn Key Server ON first.
- The TV has no `scp`; stream through `ssh ... cat >`.

## Related

- [`secrets-centralizados.md`](secrets-centralizados.md): how the store is edited and re-encrypted.
- [`../automations/README.md`](../automations/README.md): timer registry that HB-164 will extend.
