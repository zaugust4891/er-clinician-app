# Hospital network paths (Phase 5 T11, risk R14)

Written 2026-12-09, before the hospital has answered. T11 asks Dr. Joey or hospital IT three
questions:

1. Does the hospital Wi-Fi **inspect TLS**? (A proxy decrypts and re-signs HTTPS traffic with the
   hospital's own root certificate.)
2. Is there a **captive portal**? (A sign-in page that must be accepted before the Wi-Fi carries
   traffic, often again after a timeout.)
3. Is the phone **managed by MDM**? (The hospital's device management controls the phone or a
   work partition of it.)

Each answer is yes or no, so there are eight possible networks. This page plans for all eight
now, so Step 3 does not wait on the answers.

## The short version

One app build works on all eight networks. The answers change the **setup steps on site**, not
the code. Two shared changes make that true:

- **Platform trust (G7 option B).** The phone's Rust network code checks certificates against
  iOS's own trust settings instead of a list of public roots bundled into the app. A hospital
  root that iOS trusts, whether installed by MDM or by hand, is then accepted. On a network that
  doesn't inspect TLS, iOS trusts the same public roots as before, so nothing changes there.
- **A distinct "network is blocking" status.** A certificate the phone doesn't trust, a redirect,
  or a web page where the API should answer is reported as its own status, not as "Waiting for a
  connection". The clinician sees that the Wi-Fi is the problem and that their work is saved on
  the phone.

These sit on top of what Step 3 already does on every network: work is saved on the phone first,
resends never duplicate an event, redirects are never followed, and every request has a bounded
wait.

MDM changes who installs certificates and apps, and what the hospital allows between apps. It
doesn't change network code.

## What each answer changes

### TLS inspection

- **Today's build fails.** The app trusts only its bundled public roots, so every request fails
  certificate checks. The screen shows "Waiting for a connection" for the whole shift, even though
  the phone is online. That is R14's silent failure.
- **After the shared changes:** if iOS trusts the hospital's root, sync works. If it doesn't, the
  status says the network is blocking the secure connection.
- **Setup options, best first:**
  1. IT **exempts the app's API and upload hosts** from inspection. This needs nothing on the
     phone, and the hospital proxy never decrypts the clinical traffic. Ask for this first.
  2. On an MDM phone, IT pushes the hospital root. iOS trusts MDM-installed roots automatically.
  3. On a personal phone, Dr. Joey installs the hospital's root profile, then turns it on under
     Settings → General → About → Certificate Trust Settings. Installing the profile alone isn't
     enough; the trust switch is a separate step.
  4. Use cellular for sync.
- **Note:** the app deliberately does **not** pin certificates. Pinning would break every
  inspected network. The tradeoff is that a root the user or IT chooses to trust can read the
  traffic, which is the same trust model as Safari and every `URLSession` app.

### Captive portal

- **Today's build** shows "Waiting for a connection" before sign-in and after the portal session
  expires. The clinician can't tell this apart from having no signal.
- **After the shared changes:** the status says the Wi-Fi is blocking the connection and that
  work is saved. Queued work goes out after sign-in, without duplicates.
- **Setup:** sign in at the start of the shift, and ask IT how long a portal session lasts. A
  session shorter than a shift means signing in again mid-shift. iOS usually shows the sign-in
  sheet when it joins the network.
- **Ask IT:** many hospitals put managed devices on a different network (802.1X, no portal).
  Which network should this phone use?

### MDM

- **Network code:** unchanged.
- **Certificates:** MDM can push the hospital root, which covers the inspection rows below. If the
  phone uses **User Enrollment** (the BYOD mode that manages only a work partition), check with IT
  whether it can install a root that iOS trusts for every app. Don't assume it can.
- **Installing the app:** MDM can block development builds or TestFlight. Ask before the first
  on-site visit. Production may need distribution as a managed app (Step 10).
- **Copy and paste into Epic:** if IT turns on the managed-pasteboard restriction, an unmanaged
  app may not be allowed to paste into a managed app such as Epic. That would block the clipboard
  export in Steps 8–9. Ask IT, and test it on the phone before relying on it.
- **Approvals:** a managed phone and a personal phone are different lines in the T22 tracker
  (hospital IT/compliance approval for the device).

## The eight paths

"Shared changes" means the two changes above. Every row also needs the general T22 approvals
(BAA/DUA, pilot agreement, IT/compliance sign-off for a device holding PHI); the last column
names only the extra item that row adds.

| # | TLS inspected | Captive portal | MDM | What fails today | After the shared changes | Setup on site | Check on that Wi-Fi | Extra T22 item |
|---|---|---|---|---|---|---|---|---|
| 1 | No | No | No | Nothing | Same | None | One sync round and one chunk upload; then the same on cellular | Approval for a personal phone |
| 2 | No | No | Yes | Nothing, if the app can be installed | Same | IT allows the development build or TestFlight | Install, sync round, chunk upload; later, a paste into Epic | Approval for a managed phone; app distribution; pasteboard policy |
| 3 | No | Yes | No | "Waiting for a connection" before sign-in and after expiry | "Network is blocking" status; queued work goes out after sign-in | Sign in at shift start; learn the session length | Join without signing in: the status names the network. Sign in: the queue drains with no duplicates | Approval for a personal phone |
| 4 | No | Yes | Yes | As row 3, plus installation | As row 3 | As rows 2 and 3; ask whether managed phones use a portal-free network | As rows 2 and 3 | As row 2 |
| 5 | Yes | No | No | Every request fails; shows "Waiting for a connection" all shift | Works once iOS trusts the root; until then, "network is blocking" | Ask IT to exempt the app's hosts; otherwise install the root profile **and** turn on full trust; otherwise cellular | Site check below shows the hospital issuer; one sync round and one chunk upload succeed | Approval for a personal phone; the inspection exemption, or acceptance that the hospital proxy decrypts PHI |
| 6 | Yes | No | Yes | As row 5 | Works when MDM has pushed the root | Confirm the MDM profile includes the root (it usually does; Safari needs it too); or the exemption | As row 5 | As row 2, plus the inspection item from row 5 |
| 7 | Yes | Yes | No | Both failures; both show as "Waiting for a connection" | "Network is blocking" until signed in **and** trusted | Rows 3 and 5 together | Rows 3 and 5 together | As row 5 |
| 8 | Yes | Yes | Yes | As row 7, plus installation | As rows 4 and 6 | Rows 4 and 6 together | Rows 4 and 6 together | As row 6 |

## Site check: turn the answers into facts

IT answers are often incomplete. Inspection is frequently decided by site category, and
healthcare or cloud hosts are often already exempt. These checks give the real answer on the
day. Run them from a Mac on the same Wi-Fi the phone will use.

**Captive portal.** Apple's own probe:

```bash
curl -s http://captive.apple.com/hotspot-detect.html
```

A page containing `Success` means no portal stands in the way right now. A redirect, a login page,
or a timeout means a portal.

**TLS inspection.** Ask for a certificate and read who signed it:

```bash
host=<api-host>    # no staging hostname exists yet; until then use an AWS host in the same
                   # Region, for example s3.us-east-2.amazonaws.com
openssl s_client -connect "$host:443" -servername "$host" </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer
```

Run it once on a home network and once on the hospital Wi-Fi. A public issuer (such as an
Amazon or DigiCert name) on both means no inspection for that host. The hospital's or a
security vendor's name on the hospital Wi-Fi means inspection. Repeat with the real API host
once staging exists, because inspection can differ per host.

**MDM.** On the phone: Settings → General → VPN & Device Management. A management profile listed
there means the phone is managed. Certificate Trust Settings (Settings → General → About) lists
any roots already trusted.

## Where this is built and tested

- **Code:** the device network client uses iOS trust, and the sync status gains the
  network-blocking case. See T12–T13 in [phase5-next-tasks.md](../planning/phase5/phase5-next-tasks.md).
- **Simulator rehearsal:** the local development stack serves HTTPS with a development root
  installed into the Simulator's trust store. That is the same path a trusted hospital root takes
  (rows 5–8 once set up). Leaving the root out rehearses the "network is blocking" status.
- **Phone rehearsal (T15):** installing the development root as a profile and turning on full
  trust is the exact procedure for rows 5 and 7. Practising it on the iPhone 13 Pro first means
  the on-site visit only repeats a known procedure.
- **On site:** run the site check, then the "Check on that Wi-Fi" column for the row that
  applies.
