# MJK-Transport — recovered schema & rebuild design

Recovered from the old Laravel code on 2026-08-01 **without the MySQL dump**: the
Eloquent models declare `$fillable`, which gives the columns, and the controllers
plus `TRANSPORT-FLOW.md` (from the screen recording) give the semantics.

## Decisions (user, 2026-08-01)
1. **Separate Flutter app** ("MJK Transport") for couriers, sharing patterns + API.
2. **Mumbai sites only — the UP/Mahoba operation is closed.** So Transport does NOT
   get its own site registry: it reuses the existing `Facility` table, which already
   holds 5,638 PVTHF (collection points), 796 PVTLAB (labs) and 2,265 PVTCHEM across
   the same 11 districts. Old UP sites are not migrated.
3. **Invoicing is rebuilt** (per-kilometre and per-sample at a district rate).

## Old schema, as recovered

| Old table | Purpose |
|---|---|
| `add_sample_box_detail` (46 cols) | the master record of one sample's whole journey |
| `add_sample_collected_details` (34) | near-duplicate of the leg fields — parallel/legacy |
| `add_sample_box_item` (13) | scanned sample before dispatch |
| `add_collected_report`, `add_collect_submitted_report`, `add_submitted_hospital_report` | acknowledgements: `lt_name`, `designation`, `digital_signature` |
| `add_collected_sample`, `add_collect_submitted_sample`, `add_submitted_hospital_sample`, `add_sample_box_sample`, `add_sample_selected`, `add_selected_sample` | link tables between samples and legs |
| `add_hospital`, `add_lab`, `add_district` | site masters (name, gps_address, latitude, longitude, image) |
| `add_specimen`, `add_test` | dropdown masters |
| `assign_district`, `assign_hospital`, `assign_lab` | staff → area assignment |
| `add_kilometer_invoice`, `add_sample_invoice` | invoices (from_date, to_date, rate, total, amount, district_id) |
| `add_invoice_sample`, `add_invoice_kilometer_sample` | invoice → sample links |
| `add_staff_activity` (11) | GPS breadcrumbs: address, lat/lng, kilometer, status |
| `distance_status`, `add_url`, `admin` | config |

### The 46-column journey record decoded
`add_sample_box_detail` repeats the same five measurements once per leg, with a
different prefix each time — which is why it is so wide:

| Leg | Prefix | Fields |
|---|---|---|
| 1. Collect from point | *(none)* | `sample_meter_photo`, `sample_date_time`, `kilometer`, `degree`, `sample_box_photo`, `map_area_name`, `from_latitude/longitude` |
| 2. Submit to lab | `to_` | `to_sample_meter_photo`, `to_sample_date_time`, `to_kilometer`, `to_degree`, `to_sample_box_photo`, `to_map_area_name`, `to_latitude/longitude` |
| 3. Collect report from lab | `collect_` | `collect_map_area_name`, `collect_latitude/longitude`, `collect_actual_kilometer`, `collect_lab_kilometer` |
| 4. Submit report to point | `submit_` | `submit_map_area_name`, `submit_latitude/longitude`, `submit_actual_kilometer`, `submit_hospital_kilometer` |

**`degree` is the cold-chain temperature in °C**, not an angle — confirmed by the
video (2.8 °C at pickup, 2.3 °C at the lab).

`status` 1→2→3→4 tracks which legs are done, matching the four home-screen tiles.

### Invoicing rules (from InvoiceController)
- **Sample invoice**: `count(samples WHERE district = ? AND status = 3 AND sample_invoice_status = 0) × rate`
- **Kilometre invoice**: sum of `kilometer + to_kilometer + collect_lab_kilometer + submit_hospital_kilometer`
  per sample, over uninvoiced rows, `× rate`
- Both are per district, over a date range, and mark rows invoiced so they are not billed twice.

## New design

The four prefixed leg groups become **one `SampleLeg` row per stage** — same data,
a quarter of the columns, and adding a stage later doesn't mean another schema change.

- `Sample` — qrCode (the scanned `MJK0009Jul23`), **nikshayId (links to the existing
  `Patient` table — Transport shares patient identity with PPSA)**, patient name,
  private/public, diagnosis/treatment, sample count, specimen, test type,
  collection point + lab (both `Facility`), district, status, form photo, courier.
- `SampleLeg` — stage, facility, odometer km + photo, **temperatureC**, box photo,
  GPS lat/lng + address, `geofenceOverridden` (the "Proceed Anyway" case, which must
  be visible to admins), acknowledgement (name, designation, signature image), timestamp.
- `Specimen`, `TestType` — dropdown masters.
- `CourierAssignment` — which districts a courier covers.
- `CourierPing` — GPS breadcrumbs (`add_staff_activity`).
- `TransportInvoice` + `TransportInvoiceItem` — kind KILOMETER|SAMPLE, district, date
  range, rate, total, amount; items link the samples/legs billed so nothing is billed twice.

## GPS verification (user requirement, 2026-08-01)

Arrival and distance are proven by **live, server-verified GPS**, not by typed
odometer readings. The device is treated as untrusted throughout — coordinates
come from an app the courier controls.

`LocationService.verify()` returns one of `VERIFIED / OUT_OF_RANGE / STALE /
INACCURATE / MOCKED / IMPLAUSIBLE / NO_LOCATION`, and the verdict is stored on
the leg (`locationCheck`, `distanceM`, `accuracyM`) — so an admin can see not
just that a stage happened, but on what evidence.

| Rule | Threshold | Why |
|---|---|---|
| Radius | 300 m | counts as "at the site" |
| Freshness | 120 s, **against the server clock** | a device clock can be set to anything, so a phone's "now" proves nothing |
| Accuracy | ≤ 150 m | a 2 km accuracy radius cannot place someone inside a 300 m circle |
| Mock provider | rejected | Android/iOS report simulated locations |
| Speed | ≤ 150 km/h | a jump faster than this was faked or is junk |
| Local movement | ≤ 2 km always allowed | a point and its lab can share a complex; GPS drifts |

A courier can still proceed when a check fails (bad signal is real), but it is
recorded as `geofenceOverridden` with the failing verdict rather than waved
through silently.

**Billing uses the GPS track**, summed over `CourierPing` with mocked and
low-accuracy fixes excluded and impossible hops dropped. The odometer is kept
only as a cross-check and is shown beside the GPS figure in the invoice preview.

### Three bugs found while testing this — all the same root cause
Time and trust boundaries have to be handled consistently:
1. The speed check **skipped fixes less than 5 s apart**, so a spoofed position
   was accepted simply by submitting quickly. Now floored, never skipped.
2. `trackDistanceM` measured elapsed time by **server receipt**, so an app that
   queues fixes offline and flushes them together looked like it teleported
   between every point — and the entire track was discarded. Now uses capture time.
3. `verify()` picked the "previous" fix by **server receipt order** for the same
   reason, comparing against an arbitrary point of the route. Now capture order.

### Open gap: site coordinates
The Mumbai facility data has **addresses (6,424 of 8,703) but no latitude/longitude**,
and the geofence + "Navigate here" both need coordinates. Options, cheapest first:
1. **Capture on first visit** — when a courier is physically at a site and confirms
   arrival, store their GPS as that site's location. Free, accurate, self-healing;
   the geofence simply isn't enforced until a site has coordinates. *(recommended)*
2. Admin enters coordinates manually.
3. Geocode the addresses via a paid API.

Design assumes (1): `Facility.latitude/longitude` are nullable with
`locationSetAt`/`locationSetById` for provenance.
