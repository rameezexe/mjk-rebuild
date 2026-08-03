# MJK demo — run sheet

Everything runs on this laptop. No internet needed for the laptop demo; wifi is
only needed if you want the apps on a real phone.

All data is invented — names, phone numbers, Nikshay IDs, facilities. Say that
out loud early so nobody thinks they are looking at their live records.

---

## Before they arrive (10 minutes)

```bash
cd ~/mjk-rebuild && ./demo.sh start
```

It prints the URLs and logins, and `./demo.sh status` should show seven greens.

Open these tabs in Chrome and log in to each, so nothing is typed in the room:

| Tab | URL | Sign in as |
| --- | --- | --- |
| 1. Admin panel | http://localhost:3100 | `priya.desai@demo.mjkngo.in` |
| 2. MJK Field | http://localhost:3200 | `sneha.iyer@demo.mjkngo.in` |
| 3. MJK Transport | http://localhost:3300 | `ananya.mehta.courier@demo.mjkngo.in` |
| 4. QR codes | file → `demo-qr/index.html` | — |

Password for all three: `MjkDemo2026!`

**Set the location in tab 3** (this is the one step people forget):
DevTools `⌥⌘I` → `⋮` → More tools → **Sensors** → Location → Other… →

```
19.031465    72.840622        ASHA NURSING HOME, DADAR   (the collection point)
```

Keep that tab's DevTools open — you will change these numbers once, mid-demo.

If a previous run left the data messy: `./demo.sh reseed`.

---

## Putting the apps on a real phone

Only if you want to show it on actual hardware. Android only.

1. Phone on the **same wifi** as the laptop, and the laptop must stay awake.
2. On the phone's browser open **http://192.168.29.73:3400**
   (if that IP has changed, `./demo.sh start` prints the current one)
3. Tap **Download** under MJK Transport → open the file when it finishes.
4. Android asks to allow installs from the browser — allow it once.
5. Sign in as the courier, and **allow location and camera** when asked.

**Then move the demo sites to you**, or every arrival check will fail — the
seeded sites are in Mumbai and your phone reports where it really is:

open **http://localhost:3401** on the laptop → click the button → allow location.

A real collection point lands exactly where you are standing; the rest sit 1–2 km
away, so the geofence still refuses when it should. Do this *before* the demo —
it clears recorded positions.

A phone browser is not an option for the apps: the camera and GPS need HTTPS, and
the laptop serves plain HTTP over the LAN. Use the installed app.

---

## The demo, in order (about 20 minutes)

### 1. The problem, in one screen — admin panel (tab 1)

Dashboard. **Needs your attention** at the top: accounts awaiting approval, open
tasks, patients whose contact tracing is not updated. Point out that the old
system had a single shared password and no idea who did what.

- **Users** → two accounts sitting unapproved. Nobody gets in until an admin says
  so, and there are proper roles now: administrator, field staff, courier.
- **Regions** → districts mapped to wards. This is what decides who sees whom.

### 2. Patient records — admin panel

- **Patients** → search, open one. The slide-over shows details, follow-up
  status, and documents with thumbnails; click one to open it full size.
- Edit a field inline to show admins can correct data.

### 3. Scoping is real, not cosmetic — MJK Field (tab 2)

Switch to tab 2, already signed in as **Sneha (field staff, Dadar)**.

She sees **22 patients**, all Dadar. The admin sees 177. This is enforced on the
server, so it holds in the app, in the panel, and anywhere else.

Show **Visits** and **Tasks** — tasks are now part of the app, not a Google Sheet.

### 4. A sample run, start to finish — MJK Transport (tab 3)

This is the part worth taking slowly.

1. **Scan a sample** → hold a **green** QR from tab 4 up to the webcam.
   It is a code the system has never seen, so it opens *Add sample details*.
   *(If the light is bad: "Enter code manually" and type e.g. `MJK9001Aug26`.)*
2. Fill it in:
   - Collection point → search **ASHA NURSING HOME, DADAR**
   - Destination lab → search **NOVA DIAGNOSTIC CENTRE, DADAR**
   - Nikshay ID `240000001`, any patient name, specimen, test type
   - **Save and start run** → the four stages appear
3. **Collect from point.** The Position card shows the live fix — coordinates,
   accuracy, distance to the site — and the top says the location is confirmed.
   Enter an odometer reading and a temperature. **Record.**

   > There is no photo of the odometer any more. A photo of a dial proves a
   > number was displayed, not where the courier was.

4. **Submit to lab** — and *do not move the location yet*. The app says
   **"You appear to be 1609 m from this site"** and refuses to record it
   quietly. Show the dialog: you can proceed, but it is flagged for review.
   Choose **Record anyway**.

   **This is the whole point of the rebuild.** The old app took a typed odometer
   reading and believed it.

5. Now change Sensors to the lab, `19.019658, 72.849472`, tap **Check my
   location again** → confirmed. Add the sample-box photo (a file picker on the
   laptop, a real camera on a phone) and have someone sign with the mouse.
6. Walk through **Collect report from lab** and **Deliver report** to finish.

### 5. What the office sees — back to the admin panel

- **Transport** → find your QR. The run shows Completed, the distance measured
  from the GPS track, and a **Check** badge because one stage was overridden.
- Open it: every stage's verdict, metres from the site, accuracy, who signed, the
  photos, and a map link. **"Away from site · Recorded anyway"** is right there.
- **Invoices** → district **Dadar**, kilometre, rate 12 → **Preview**.

  Show the cross-check line: what GPS measured versus **what the old rule would
  have billed**. The old system summed raw odometer readings — thousands of
  kilometres for a day's work. Then **Generate**, open it, **Download CSV** and
  **Print / Save as PDF**.

  > Flag this honestly: it changes what couriers are paid. They need to agree the
  > new basis before it goes live.

### 6. Close

- **Sample options** → they control the specimen and test-type lists themselves.
- **Facilities** → add or edit a single site, or import a spreadsheet.
- **Audit log** → every admin action, with who and when.

---

## If something goes wrong

| Symptom | Fix |
| --- | --- |
| A page will not load | `./demo.sh status`, then `./demo.sh start` |
| Login fails everywhere | The API is down — `./demo.sh start`, check `/tmp/mjk-demo/api.log` |
| Camera shows nothing | Another tab holds it. Close it, reload. Or enter the code manually |
| Every arrival says out of range | Sensors is not set (laptop), or run the locate page (phone) |
| Data got messy mid-demo | `./demo.sh reseed`, then re-open the tabs |
| Phone cannot reach the API | Same wifi? Laptop asleep? IP changed — `./demo.sh start` prints it |

## Questions they will ask

- **Is this our real data?** No. Every name and number is invented. Migration
  happens after you approve.
- **Where does it run?** On this laptop today. AWS next, about $18/month for the
  demo tier, once you are happy.
- **Can couriers cheat the location?** The device only reports; the server
  decides, and it rejects mock locations, stale fixes, poor accuracy and jumps
  that imply impossible speeds. What it cannot prevent, it records and flags.
- **What about the old patient files?** Staying where they are — you confirmed
  they do not need moving. Historical records keep a link to the old URL.
- **When can we use it?** Deployment is ready to go; it needs an AWS account with
  the right permissions and your sign-off on the billing change.
