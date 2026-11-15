# Courier app — UX fix list

Findings from the code review and the on-phone walkthrough of 15 Nov 2026
(Galaxy SM-S931B, "MJK Preview" build `1.0.12-preview.10`, which is `main` at
`45ae2e7` — the stepped collection form, merged but not released).

**Status (15 Nov 2026, late): Parts A–D are fixed in code, and the "How it
works" guide is built.** The phone check on the Galaxy (MJK Preview
preview.11–14, large font) confirmed: A2, A3, A4, A9, B1, B2, B3, B4, B5, B7,
B8, C2, C3, C6, C7, C9, C10, C11, C12, C15, D1–D9 and the guide. It found and
fixed four more: a saved collection came back as an unfinished draft after the
notification shade was pulled down over "Sample saved"; "MJK Ngo" in the
review summary; "scan them again" for one tube; and a fixed box kept its old
error until the next Continue. Not checked on a phone: A1 (needs a sticker
sheet), A5, A6, A7, A8, A10, A11, A12, B6 (needs 2+ samples), B9 (needs a real
city label), C1, C4, C5, C8, C13, C14 — covered by tests or seen in passing.
Line numbers were taken on 15 Nov 2026 and will drift.

How each item was found is marked: **[phone]** seen on the device, **[code]**
read in the source only and still to be confirmed on a device.

The order inside each part is the suggested order of work. Part A is what can
cause a wrong or lost record; do it first.

Rules that still apply: explicit approval before each code change, format only
the files you edit, check layouts at a large font size, bundle app changes into
one release (see `AGENTS.md`).

---

## Part A — can cause a wrong or lost record

- [ ] **A1. Scanner reads codes outside the white frame and adds tubes on its
  own.** [phone] With a whole sticker sheet in view it picked up two other
  patients' rows (9008, 9009), then added four tubes for 9010 in about ten
  seconds without the rider choosing any of them. A rider holding a sheet can
  record tubes they never collected.
  `transport-app/lib/screens/scan_screen.dart:782` — `MobileScanner` has no scan
  window, and `onDetect` takes the first barcode anywhere in the picture.
  Fix direction: restrict detection to the frame (scan window), and ignore a
  frame that contains more than one of our labels.
  **Fixed in code** (branch `app-ux-part-a`): scan window = the white frame;
  two or more of our labels in it are refused with a message. Still to check
  on the phone with a sticker sheet.

- [ ] **A2. Home does not update after a collection is saved.** [phone] After
  saving 9011, home still showed "1" collected and only 9010 under "Still with
  you"; the hand-over list showed both. Home does refresh after a hand-over.
  `home_screen.dart:199` — `_open` reloads when the pushed route completes, but
  the scan screen replaces itself (`pushReplacement`), so the reload runs before
  the save, not after it.
  **Fixed in code** (branch `app-ux-part-a`): home reloads whenever it is
  uncovered (`RouteAware.didPopNext`); test `test/home_reload_test.dart`.
  Still to check on the phone.

- [ ] **A3. "Mark all" on the hand-over list is invisible.** [phone] Teal text
  on the teal header; tapping the blank corner works.
  `submit_line_list_screen.dart:164`.
  **Fixed in code** (branch `app-ux-part-a`): white, bold. Check at large font.

- [ ] **A4. Name fields accept a phone number.** [phone] `9876543210` in
  "Guardian name" was accepted silently.
  `sample_form_screen.dart:1287` (`_ContactPair`), and the child name at `:798`.
  **Fixed in code** (branch `app-ux-part-a`): child, contact and lab
  technician names refuse digits in any script (`core/name_rules.dart`).

- [ ] **A5. The form jumps when the keyboard opens or closes, and the next field
  hides behind the keyboard.** [phone] The next tap can land one field off;
  after typing the father's name only a sliver of "Father mobile" is visible.
  The number and text keyboards show "Done", not "Next". Add `textInputAction`
  / focus order through the form, and keep the focused field in view.
  **Fixed in code** (branch `app-ux-part-a`): Next walks Years → Project ID and
  the six contact boxes; every form text box keeps 160 px clear below it
  (`fieldScrollPadding`); the form is its own focus group so Next cannot land
  on Back. Content still shifts when the keyboard opens/closes (the screen
  really gets shorter). Check on the phone at large font: that the Samsung
  number/phone keyboards show Next, and that 160 px is enough.

- [ ] **A6. A swipe over the signature pad draws a line instead of scrolling.**
  [phone] On the repeat-visit last step the pad fills the screen, so a scroll
  left a stray stroke in the signature and the page did not move.
  `repeat_collect_screen.dart` (signature block, ~`:445`); the same pad is at
  `sample_form_screen.dart:1317` and `submit_ack_screen.dart:301`.
  (Signing itself is fine: vertical strokes draw and do not scroll the page.)
  **Mitigated in code** (branch `app-ux-part-a`): shared
  `widgets/signature_board.dart` on all three screens, with a "Sign here" hint
  and an **Undo** button that removes only the last stroke (Clear used to be the
  only way out). Owner ruled out a tap-to-unlock step (15 Nov 2026), so a swipe
  that *starts on the pad* still draws rather than scrolls — Undo is the
  remedy. Test `test/signature_board_test.dart`. The re-sign screen
  (`signature_capture_screen.dart`) keeps its own pad. Check on the phone.

- [ ] **A7. Consent form can be replaced by one stray tap.** [code] On the
  sample record, tapping the tile opens the camera and overwrites with no
  confirmation. `sample_detail_screen.dart:673` (`_DocumentTile`).
  **Corrected 15 Nov:** nothing is overwritten — the server only ever appends
  form pages. The tile shows only on samples with no pages; on an older sample
  with a single image, a stray tap added a page and the app then hid the old
  image. **Fixed in code** (branch `app-ux-part-a`): an attached form opens to
  view; only a missing one opens the camera.

- [ ] **A8. After "Collect it", the tube just scanned is not in the list.**
  [phone] It has to be scanned a second time.
  `scan_screen.dart:344` — the repeat scanner is opened empty.
  **Fixed in code** (branch `app-ux-part-a`): the tube is carried into the
  repeat scanner's list (`ScanScreen.firstTube`); test `test/scan_screen_test.dart`.

- [ ] **A9. Leaving the scanner with tubes scanned gives no warning.** [phone]
  Four scanned tubes were dropped silently on Back, and the scanner's last
  error message then appeared on the home screen.
  **Fixed in code** (branch `app-ux-part-a`): Back with tubes in the list asks
  ("Keep scanning" / "Leave"); leaving clears the scanner's messages.

- [ ] **A10. Going back loses work on a repeat visit.** [phone] From step 2 a
  popup says the annexure and signature will be lost; the first-visit form
  keeps everything. `repeat_collect_screen.dart:229`.
  **Fixed in code** (branch `app-ux-part-a`): the pickup screen keeps the
  annexure, signer and signature (`RepeatVisitWork`), so Back loses nothing and
  the popup is gone. In memory only — killing the app still loses them.

- [ ] **A11. The discard popup understates the loss.** [phone] From step 1 it
  says "everything on this screen will be lost" but deletes all six steps.
  `collect_screen.dart:421`.
  **Fixed in code** (branch `app-ux-part-a`): "The scanned tubes, photos and
  everything typed for <serial> will be deleted. This cannot be undone."

- [ ] **A12. Manual code entry hides the start of the code.** [phone] The box
  shows `11-ETBIC-TST/ST-1/2026`; the rider cannot check the serial. Same in
  the reset-password popup with a long email.
  `scan_screen.dart:659`, `auth_screens.dart:44`.
  **Fixed in code** (branch `app-ux-part-a`): both boxes wrap up to three
  lines; Done submits the code. Check on the phone at large font.

## Part B — misleading or blocking messages

- [ ] **B1. Lab check-in with no signal gives the wrong reason.** [phone] Shows
  "TimeoutException: No location fix within 25s", then "No IRL labs near you
  have a location set yet. Ask an admin to add them." Continue stays grey with
  no explanation. `submit_checkin_screen.dart:76`, `:246`, `:259`.
  Also `collect_screen.dart:247` prints the raw exception.
  **Fixed in code** (branch `app-ux-part-b`): location errors are plain words
  (`describeLocationError` in `core/location.dart`, used on check-in and
  collect); the lab card tells apart "no location yet", "labs could not load"
  (with Retry) and "server has no located labs"; the reason Continue is grey
  shows above it. Tests in `screen_flows_test.dart` and
  `location_error_test.dart`. Check on the phone in airplane mode / indoors.

- [ ] **B2. Missing technician name or signature shows "That didn't go
  through".** [phone] That title reads as a network failure. Use the
  "One thing missing" popup. `submit_ack_screen.dart:88`, `:92`.
  **Fixed in code** (branch `app-ux-part-b`): name missing, digits in the name
  and signature missing all use "One thing missing". Tests in
  `screen_flows_test.dart` (group B2).

- [ ] **B3. Rejected scans look the same as accepted ones.** [phone] "Already
  collected" and "belongs to a different patient" use the same dark bar as
  "Added", at the bottom of the screen, with no vibration. The bar also covers
  the Continue button. `scan_screen.dart:152` (`_say`).
  **Fixed in code** (branch `app-ux-part-b`): messages show on the camera
  picture, not over Continue. Added = green with a tick and a short tap;
  refused (16 cases) = red with a stop sign and a long buzz, kept 6 s;
  "Already scanned" = neutral, no buzz, since re-sweeping a box is normal.
  Tests in `scan_screen_test.dart`. Check on the phone: that the buzz is
  distinct, and that the bar does not hide the white frame at large font.

- [ ] **B4. "Saving…" keeps spinning behind the "Thank you" popup,** on save
  and on hand-over. [phone] `sample_form_screen.dart:584`,
  `submit_ack_screen.dart:153`.
  **Fixed in code** (branch `app-ux-part-b`): once the save or hand-over has
  gone through, the button shows "✓ Saved" / "✓ Handed over" behind the popup
  (first visit, repeat visit, hand-over). Back stays blocked as before.

- [ ] **B5. "Thank you" does not say what happened.** [phone] Use "Sample
  saved" / "2 samples handed over". Drop "the run has started" and "Save and
  start run" — riders see "run" nowhere else. `common.dart:199`,
  `sample_form_screen.dart:586`, `:704`.
  **Fixed in code** (branch `app-ux-part-b`): titles "Sample saved" (text:
  "The collection for <serial> is recorded."), "Collection saved" (repeat
  visit and rescue), "N samples handed over" ("Handed over to <lab>."). The
  button reads "Save sample". No "run" left in these popups.

- [ ] **B6. Hand-over shows only a spinner.** [phone] No "1 of 2" while several
  samples are submitted.
  **Fixed in code** (branch `app-ux-part-b`): the button reads "Handing over
  2 of 3…"; a failure partway adds "1 of 3 was handed over. Tap Submit to
  finish the rest." and the button becomes "Submit the remaining 2 samples".
  Tests in `screen_flows_test.dart` (group B6).

- [ ] **B7. "Showing cached data" stays after signal returns** until the rider
  pulls down. [phone] Refresh when connectivity comes back, and say "No signal
  — showing saved data". `home_screen.dart:320`, `sample_detail_screen.dart:267`,
  `samples_screen.dart:105`.
  **Fixed in code** (branch `app-ux-part-b`): while saved data is shown, the
  screen retries every 20 s and on returning to the app, and the first success
  clears the banner (`widgets/saved_data.dart`, no new plugin). Banner: "No
  signal — showing saved data. It will update by itself.", or "Server not
  answering — …" when the server answered with an error. Test
  `test/saved_data_test.dart`. Check on the phone: airplane mode on, open
  home, airplane mode off, wait.

- [ ] **B8. Sign-in errors.** [phone]
  - Create account shows "Enter a valid email" under Full name and "Enter your
    password" under Email after a failed sign-in attempt (stale errors carried
    across the two forms).
  - Errors do not clear when the field is fixed; "Invalid credentials" stays
    while retyping.
  - "Invalid credentials" → "Wrong email or password".
  `auth_screens.dart`.
  **Fixed in code** (branch `app-ux-part-b`): cause of the first was the form
  matching boxes by position, so inserting Full name shifted the errors down.
  Switching forms now starts a fresh form (typed text kept), boxes have fixed
  keys, each box re-checks as you type after a failed attempt, and the server
  message clears on any edit. "Invalid credentials" (exact match, app side
  only) shows as "Wrong email or password." Tests in `screen_flows_test.dart`
  (group B8).

- [ ] **B9. Offline scan of a TST label was refused** ("This label cannot be
  checked offline yet"). [phone] Not shown whether real city labels work
  offline; test with a Mumbai or Chennai label after a sync.
  **Cause found, no code change** (15 Nov): the app keeps offline label lists
  only for the real series (MUM, DEL, CHN — `core/qr_label.dart:178`),
  refreshed whenever home loads with signal. TST is a test series and is
  deliberately not synced, so an offline TST scan is refused as designed.
  Not added: that list also names the form's city, so TST would appear as a
  programme city. Still to check on the phone: a real city label scanned
  offline after home has loaded once with signal.

## Part C — flow and layout

- [ ] **C1. Step header takes about half the first screen on every step.**
  [phone] Slogan titles ("A safe journey starts here.", "Check once. Send with
  confidence.") push the first input down and will not translate. Use short
  plain titles. `widgets/collection_steps.dart`, titles at
  `collect_screen.dart:558`, `sample_form_screen.dart:654`.
  **Fixed in code** (branch `app-ux-part-c`): progress bar first, then "Step 4
  of 6" (13 px, normal case), a 20 px title, the hint; 16 px below instead of
  24. Titles: Pickup and sample box / Consent / Annexure pages / Child details
  / Contacts, specimens and lab / Check and sign; repeat visit: Annexure pages
  / Check and sign. Titles wrap rather than truncate at a large phone font.
  Tests in `collection_steps_header_test.dart`.

- [ ] **C2. Hand-over screens were left behind by the redesign.** [phone] No
  step header on check-in / list / sign-off. Their popups ("Are you at the
  lab?", "Location not confirmed") and "Update available" use the older
  text-button layout [code]. `submit_checkin_screen.dart:199`,
  `submit_ack_screen.dart:234`, `core/update_check.dart:103`.
  ("Reset password" was checked on the phone and lays out fine.)
  **Fixed in code** (branch `app-ux-part-c`): check-in, tube list and
  sign-off carry the step header, 3 steps: Check in at the lab / Tubes to hand
  over / Lab sign-off (on the list it scrolls with the tubes). "Are you at the
  lab?", "Location not confirmed" and "Update available" use full-width
  stacked buttons, main choice filled on top, wording unchanged; "Update
  required" still offers only Update. Shared `showConfirmDialog` and
  `DialogButtons` in `common.dart`. Tests: C2 group in `screen_flows_test.dart`.

- [ ] **C3. Review step is hard to correct.** [phone] Edit links exist for
  child and contacts only; pickup, consent and annexure need four or five Back
  presses. Leaving from Review takes six Back presses with no "finish later".
  `sample_form_screen.dart:1210`.
  **Fixed in code** (branch `app-ux-part-c`), editing: Review lists all five
  steps under "Change something"; while changing one, Continue reads "Back to
  review" and returns straight there once that step's checks pass. Pickup and
  consent hand back to the collection screen underneath (via the draft, opened
  again at Review); offered only when there is a draft. Tests: C3 group in
  `collection_steps_test.dart`.
  Leaving: "Finish later" in the top bar on every first-visit step keeps the
  draft and goes home ("Kept on this phone. Resume it from here."), where the
  Resume card reopens it at the same step. Not on a repeat visit (its pages
  are in memory only, A10) or a rescue (no draft). Tests: "C3: finish later".

- [ ] **C4. Repeat visit differs from the first visit.** [phone] Steps 2–3 have
  no Back button; the "Review" step has nothing to review; it asks "Who handed
  the tube over?" where the first visit says "Signed by"; the scanner does not
  name the patient until a wrong tube is scanned.
  **Fixed in code** (branch `app-ux-part-c`): Back and Continue/Save sit side
  by side on both repeat steps, as on the first visit (Back from the annexure
  step returns to pickup); Review shows a collection summary (tubes, pickup,
  box temperature, annexure pages); the signer box reads "Signed by" and the
  save button "Save sample". The scanner names the patient from the start on a
  repeat visit ("ANOTHER VISIT", name, "Scan this visit's tubes for …") and
  when adding tubes ("ADDING TUBES"; the add-tube wording half of C5). Tests:
  `scan_screen_test.dart`, `collection_steps_test.dart`.

- [ ] **C5. Scanner layout.** [phone] Continue sits at the bottom of a
  scrolling area and drops off screen with four tubes — pin it. Add-tube mode
  keeps the new-patient wording ("ONE PATIENT · EVERY TUBE", "Let's start with
  the labels."). The torch icon never shows whether it is on. The frame hint is
  hard to read over a bright picture.
  **Fixed in code** (branch `app-ux-part-c`): Continue / Add is pinned at the
  bottom under the scrolling list; the torch button shows its state (struck
  through when off, lit on a white disc when on; hidden until the camera
  reports a torch); the frame hint sits on a dark pill. Add-tube wording was
  done with C4. Torch state is not testable without a camera: phone check.
  Tests: `scan_screen_test.dart`.

- [ ] **C6. City is never remembered,** and "Signed by" is not pre-selected
  when there is one contact. [phone] `sample_form_screen.dart:910`, `:1094`.
  **Fixed in code** (branch `app-ux-part-c`): the phone remembers the last
  city chosen (its id only, in secure storage) and preselects it when the
  draft has none; with only one city on file that one is chosen. A city in the
  draft always wins. With exactly one contact named, "Signed by" is set to
  them on reaching Check and sign; if a second contact is added later the
  app's choice is cleared, never a rider's own. Tests: C6 group in
  `collection_steps_test.dart`.

- [ ] **C7. No preview of the box photo** — only a tick; annexure pages do show
  a thumbnail. [phone] `widgets/common.dart:345` (`PhotoTile`).
  **Fixed in code** (branch `app-ux-part-c`): `PhotoTile` shows the photo as
  a thumbnail in place of the tick, at collection and at lab check-in; tap the
  thumbnail to check it full-screen (`showPhotoPreview`), the rest of the row
  or Retake retakes. Tests: `photo_tile_test.dart`.

- [ ] **C8. Location card leads with raw coordinates.** [phone] Lead with
  "Location found · accurate to 24 m". `collect_screen.dart:916`,
  `submit_checkin_screen.dart:407`.
  **Fixed in code** (branch `app-ux-part-c`): both cards read "Location found
  · accurate to N m", with the coordinates small and grey underneath, or
  "Rough — move outside for a better fix" when worse than 100 m. Tests: C8 in
  `screen_flows_test.dart` and `collection_steps_test.dart`.

- [ ] **C9. Lab check-in shows the lab twice** (card, then a "Change lab"
  dropdown with the same name). The box is "Transport box" here and "Sample
  box" at collection. Neither photo nor temperature is marked optional. [phone]
  **Fixed in code** (branch `app-ux-part-c`): the lab is named once, on its
  card, with a "Change" button opening a list of nearby labs (with distance);
  the separate "Change lab" box is gone. The section and photo say "Sample
  box", marked "optional"; the temperature box reads "Box temperature
  (optional)" here and at collection. Test: C9 in `screen_flows_test.dart`.

- [ ] **C10. Hand-over list makes riders tick every tube** although a patient
  is all-or-nothing. One tap on the patient could tick all their tubes. [phone]
  **Fixed in code** (branch `app-ux-part-c`): the patient row is a checkbox:
  one tap ticks every tube, another unticks them all; part-ticked shows
  part-filled. Tube rows stay for checking. A patient with no tubes listed has
  only the patient row (the separate "Hand over" box is gone). Step hint: "Tap
  a patient to tick all their tubes". Test: C10 in `screen_flows_test.dart`.

- [ ] **C11. Sample record page.** [phone]
  - "Consent form — 1 pages" (`sample_detail_screen.dart:410`).
  - Status pill stretches the full width (`:292`).
  - "Submit to lab" is bold and looks tappable but does nothing.
  - "Unverified" appears with no explanation.
  - Specimens listed out of order ("Stool 2, Stool 1, Stool 3, Swab 2…").
  - "Tubes collected" repeats the rider's name on every row.
  - Fixed 130 px label column will clip at large font (`:583`).
  **Fixed in code** (branch `app-ux-part-c`): "1 page"/"2 pages"; the status
  pill keeps its own width; "Submit to lab" is bold only when tapping does
  something, and says "Next step. Done at the lab…"; an unverified leg says
  what that means; specimens and tubes sort stool, swab, sputum, other, by
  number (`sortedSpecimens` in `qr_label.dart`); tubes are grouped under one
  "Collected by"; detail rows put the label above the value. Test: C11 in
  `screen_flows_test.dart`.

- [ ] **C12. Collected / Submitted lists are bare text rows** — no cards, time
  or tube count. [phone] `samples_screen.dart`.
  **Fixed in code** (branch `app-ux-part-c`): each sample is a card: patient
  name (or serial), serial, a time pill (latest step of this trip, local
  time), a tube-count pill, and the pickup place. Test: C12 in
  `screen_flows_test.dart`.

- [ ] **C13. Find a site mixes Mumbai, Delhi and Chennai in one A–Z list;**
  "I have arrived" wraps to two lines and makes the two buttons uneven. [phone]
  `sites_screen.dart`.
  **Fixed in code** (branch `app-ux-part-c`): city chips under the search
  ("All cities", then each city from `/facilities/filter-options`), filtering
  on the server's existing `state` field; the choice is remembered on the
  phone. No API change. The site sheet stacks "I have arrived" over
  "Navigate", both full width. Test: C13 in `screen_flows_test.dart`.

- [ ] **C14. Home screen.** [phone] Two scan entry points; "All Collected
  Sample Details" / "All Submitted Sample Details" are long ("In my bag" /
  "Given to lab"); the logo is a small white square on teal; the "14 h" pill
  was an hour behind.
  **Fixed in code** (branch `app-ux-part-c`): the scan button beside the
  greeting is gone ("Collect Sample" box stays); tiles and their lists are "In
  my bag" and "Given to lab"; the logo shows at its own (landscape) shape on a
  white tile with "MJK Transport" beside it. The hours pill floored (14 h 55
  min read "14 h"); it now rounds, and keeps minutes under three hours — the
  likely cause, but check against a real sample on the phone. Test:
  `held_for_test.dart`; the rest is visual, phone check.

- [ ] **C15. Registration and reset.** [phone] Password rules are hidden behind
  the keyboard while typing the password; the grey "000000" placeholder looks
  like a filled-in code (`otp_screens.dart:380`); "Confirm new password" has no
  show/hide eye; the keyboard covers Sign in and Done does not submit; the
  email is not remembered after sign-out.
  **Fixed in code** (branch `app-ux-part-c`): password boxes keep 220 px clear
  below them, so the rules (and, on the last box, the button) stay above the
  keyboard; Next moves box to box and Done on the last box signs in / creates
  the account / updates the password; both confirm boxes have their own eye;
  the code box is labelled "6-digit code" instead of a grey "000000"; the last
  email signed in with is filled in again (address only, secure storage). The
  keyboard room is a phone check. Tests: C15 group in `screen_flows_test.dart`.

## Part D — polish

- [ ] **D1. Popups are grey-blue while every card is white,** with thin titles
  unlike the bold headings elsewhere. [phone] Add a dialog theme in
  `theme.dart`.
  **Fixed in code** (branch `app-ux-part-d`): popups and bottom sheets are
  white with no tint, rounded, bold Manrope titles. Check on the phone.
- [ ] **D2. Dropdown lists look unfinished** — square corners, wider than the
  field, first row shaded as if chosen. [phone]
  **Fixed in code** (branch `app-ux-part-d`): one `AppDropdown` widget for all
  six dropdowns: menu exactly the field's width (it ran edge to edge), rounded,
  white, and only the current value is shaded. Check on the phone.
- [ ] **D3. Sign-in screen:** placeholder "M" tile instead of the MJK logo;
  status bar clock and icons are white on near-white. [phone]
  **Fixed in code** (branch `app-ux-part-d`): the real logo on a white tile
  (`BrandMark`, shared with home). Dark status-bar icons by default; blue
  headers keep white. Cause: the icons kept the last blue header's setting
  after sign-out. Check on the phone, including after signing out.
- [ ] **D4. Wording:** "MJK Ngo" → "MJK NGO"; "Tongue swab 1" on the scanner vs
  "Swab 1" on the record; "IRL" unexplained; "Re-login" next to "Sign in"; the
  QR-sticker instruction appears twice on step 3; step 5 is called "Sample" but
  opens with parent contacts.
  **Fixed in code** (branch `app-ux-part-d`): "MJK NGO"; scanner says "Swab 1";
  the form's lab field is "IRL lab *" (owner's choice; admin and PDFs keep
  IRL); "Re-login" is "Sign in again" (title and banner button); the QR-sticker
  line shows once, in the step hint; step 5 is "Contacts". Phone check found
  "MJK Ngo" still in the review summary; fixed, with a test.
- [ ] **D5. Required markers are inconsistent** — `*`, "one required", "ok",
  "at least 1", "optional"; box temperature is optional but unmarked.
  **Fixed in code** (branch `app-ux-part-d`): one rule, one `SectionNote`
  widget. Required ends in `*` (now also "Collected from", "Hospital name",
  the collection box photo, "Consent", "Which other specimen?"); optional says
  "(optional)" (Nikshay ID, treatment unit, consent form pages, the hand-over
  box photo and temperature); "at least 1" only for counts (annexure,
  contacts, specimens), and nothing once met — "ok" is gone.
- [ ] **D6. Empty gap at the top of the step 4 and 5 cards;** a signature can
  run over the date stamp; no "sign here" hint on the black pad. [phone]
  **Fixed in code** (branch `app-ux-part-d`): steps 4 and 5 (and the consent
  step) start at the top of the card; the ticking stamp is on the black
  board below the drawing area, so no stroke can cover it. The faint "Sign
  here" was already in since A6. Check on the phone.
- [ ] **D7. Small text** — much of the app is 11–12 px. [phone]
  **Fixed in code** (branch `app-ux-part-d`): 51 places raised to 13 px. Six
  labels stay smaller (nav labels, status pill, section header and note,
  thumbnail page badge, scanner kicker); `test/text_size_test.dart` keeps it
  so. Check on the phone at large font for wrapping.
- [ ] **D8. The signing clock redraws the whole form every second.** [code]
  `sample_form_screen.dart:167`.
  **Fixed in code** (branch `app-ux-part-d`): the stamp on the signature pad
  keeps its own one-second tick; the form, the repeat visit and the lab
  hand-over no longer have a timer, so only the stamp line redraws. Nothing
  else depended on that rebuild (missing-item checks run on tap).
- [ ] **D9. Time formats differ** (`h:mm a` on the Today card, `HH:mm` on the
  resume card and record). [code]
  **Fixed in code** (branch `app-ux-part-d`): owner chose 12-hour, lowercase
  — "3:45 pm". Every date and time goes through `core/time_format.dart`
  (Today card, resume card, lists, sample record, signature pad, photo and
  signature stamps); a test refuses a `DateFormat` anywhere else.
  Phone check (preview.11): right everywhere. "pm" wrapped onto its own line
  on the resume card at large font, so am/pm now joins the time with a
  non-breaking space (plain space only in photo pixels). Same check: the box
  photo hint wrapped to five lines beside Retake, so it now shows only until
  the photo is taken.

## Checked and fine

- Signing: vertical strokes draw and do not scroll the page.
- "Reset password" popup layout.
- Admin approval: a new account reached "Waiting for approval" and could sign
  in only after the owner approved it in the admin panel.
- Draft discard: no resume card after discarding from step 1.
- Add-a-tube rejections ("already collected", "different patient").
- Home, lists and the sample record open from saved data with no signal.
- Camera scan: reads a label in about three seconds.

## Not checked

- The update popup — switched off in the Preview build; check on the real build
  at release.
- Offline collection with a real city label (see B9).
- Session expiry and re-login.

---

## Tutorial

Owner, 15 Nov 2026: the guide ships **in this release**.

- In-app "How it works" guide: 6–8 cards with real screenshots, shown on
  first sign-in and reachable from the menu.
  **Built** (branch `app-ux-part-d`): `screens/tutorial_screen.dart`, 8 cards,
  WebP screenshots in `assets/tutorial/` (~150 KB) taken from the TST 9012
  run (location and notifications cropped out). Opens once per phone, and
  from ⋮ → "How it works". Check on the phone.
- Short screen-recording videos and a one-page PDF for WhatsApp.
- No practice mode for now: the app talks to the live system and training
  entries would pollute real data.

## Release (decided by the owner, 15 Nov 2026)

**Released 15 Nov 2026, ~23:15 IST: 1.0.13+18, forced** (`min` = `1.0.13`).
PR #17 (merge `93cf313`). APK sha256 `a9926fe173bf…74d72ca13`, matching on the
box for `MJK-Transport-1.0.13.apk` and `MJK-Transport.apk`, signer
`4816e429…bbdb` (unchanged). `version.json` published last and read back over
the public URL. App only; no API or database change. Rollback: the 1.0.12
`version.json` is in git history (`min` = `1.0.12`) and
`MJK-Transport-1.0.12.apk` is still on the box.

One bundled release: the stepped form and the fixes above ship together. The
tutorial follows after the release.

Tamil was cancelled by the owner on 15 Nov 2026: the app stays English only,
and the release no longer waits on a translation.

## Test data left on the live system by the walkthrough

Add to the OPS-1 TST cleanup:

- `9010-ETBIC-TST/2026` — handed over to "dev test".
- `9011-ETBIC-TST/2026` — child "TST Walkthrough 9011", saved and handed over to
  "dev test", technician "TST Technician".
- `9012-ETBIC-TST/2026` — child "TST Preview Child", Swab 1 and 2, saved and
  handed over to "dev test" (technician "TST Technician") on 15 Nov 2026
  during the preview.13 phone check, by the owner's go. Its screens are the
  tutorial screenshots.
- Rider account "TST Walkthrough Rider" (`rameez0811@gmail.com`), approved —
  delete or disable.
