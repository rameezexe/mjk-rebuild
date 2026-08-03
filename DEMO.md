# MJK demo — run sheet

**Live: https://52-66-64-79.nip.io** — works from anywhere, nothing to start.

| | |
| --- | --- |
| Admin panel | https://52-66-64-79.nip.io |
| Install the courier app | https://52-66-64-79.nip.io/app/ |
| QR codes to scan | https://52-66-64-79.nip.io/app/qr.html |

| Account | Sign in as |
| --- | --- |
| Administrator | `akbar.ali.sayyed@demo.mjkngo.in` |
| Courier | `rameez.shaikh.courier@demo.mjkngo.in` |
| Field staff (Dadar only) | `sneha.iyer@demo.mjkngo.in` |

Password for all: `MjkDemo2026!`

All data is invented — names, phone numbers, Nikshay IDs, facilities. Say that
out loud early so nobody thinks they are looking at their live records.

---

## Demoing from anywhere (do this first, once)

The seeded collection points and labs sit in Mumbai. A phone reports where it
really is, so somewhere else every arrival check would fail as "out of range".

**Fix it in ten seconds:** sign into the panel as the administrator →
**Transport** → **Move demo sites to me** → allow location.

A real collection point lands exactly where you are standing, and the lab stays
a few kilometres away — so arriving at the first site is confirmed, and the next
one is correctly refused. That contrast is the demo.

Anyone presenting can do this from their own location; it only needs redoing
when you move. It clears positions recorded on earlier runs, so do it **before**
you start, not in the middle.

*(No button? You are signed in as staff, not the administrator.)*

---

## The old laptop-only setup

Still works and needs no internet: `cd ~/mjk-rebuild && ./demo.sh start`, then
localhost:3100 / :3200 / :3300, with Chrome DevTools → Sensors for the location.
Everything below applies to both.

---

## Putting the app on a phone

Android only. No shared wifi needed — it talks to the live server.

1. On the phone's browser open **https://52-66-64-79.nip.io/app/**
2. Tap **Download** → open the file when it finishes.
3. Android asks to allow installs from the browser — allow it once.
4. Sign in as the courier, and **allow location and camera** when asked.

Send that link to anyone who needs it. A phone *browser* is not an option for
the app itself — use the installed one; the browser build is for the laptop.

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
