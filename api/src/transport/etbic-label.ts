/**
 * The NGO's pre-printed label series: `0001-ETBIC-MUM/TS1/2026`.
 *
 * Replaces MJK-minted codes for new collections. The two formats differ in a way
 * that matters more than it looks:
 *
 * **An MJK code proves itself.** Its last character is a checksum, so the app can
 * reject a food packet's QR offline, with no database and no signal.
 *
 * **An ETBIC code cannot.** There is no checksum in the printed format, so the
 * only question that can be asked is "was this code issued?", and only the
 * `SampleLabel` inventory can answer it. That is why the rider's device caches
 * its city's label pool: without it, a wrong label is rejected at submit, after
 * the rider has already left the patient.
 *
 * **Nine labels, one patient.** The serial — `0001-ETBIC-MUM/2026` — is the
 * patient-level identity and is what `Sample.qrCode` stores. The middle segment
 * says which tube of the set it is.
 */

/** The printed suffixes, mapped onto the vocabulary the app already uses. */
const SPECIMEN_BY_SUFFIX: Record<string, string> = {
  // Four stool tubes per patient since CHG-1, written with a hyphen unlike TS1.
  'ST-1': 'STOOL_1',
  'ST-2': 'STOOL_2',
  'ST-3': 'STOOL_3',
  'ST-4': 'STOOL_4',
  // The single stool label the NGO's sheet first carried. Retired: only the
  // ones already claimed are still in the inventory, so this mapping now serves
  // history -- and the import, which expands it, see `expandLegacyStool`.
  ST: 'STOOL',
  TS1: 'SWAB_1',
  TS2: 'SWAB_2',
  TS3: 'SWAB_3',
  TS4: 'SWAB_4',
  // One printed label covers sputum, gastric aspiration and gastric lavage --
  // the NGO's own legend groups them. Which of the three actually arrived is not
  // recoverable from the code; if the lab needs it, the app has to ask.
  'SPUTUM-GA-GL': 'SPUTUM',
};

/** `0001-ETBIC-MUM/TS1/2026` — four digits, city, tube, year. */
export const ETBIC_PATTERN =
  /^(\d{4})-ETBIC-([A-Z]{3})\/(ST-[1-4]|ST|TS[1-4]|SPUTUM-GA-GL)\/(\d{4})$/;

/**
 * The legacy stool kind counts as Stool 1. A patient whose single `ST` tube was
 * claimed before CHG-1 has `ST-2`..`ST-4` left and no `ST-1`, so reading it as
 * the first stool keeps counts and lists honest without rewriting history.
 */
export const normaliseSpecimenKind = (kind: string): string =>
  kind === 'STOOL' ? 'STOOL_1' : kind;

/**
 * Normalised form to store and compare against. Upper-cased because scanners
 * disagree about case and the printed suffix `Sputum-GA-GL` is mixed to begin
 * with; the slashes and hyphens are left alone.
 */
export const normaliseEtbic = (code: string): string =>
  code.trim().toUpperCase();

export interface EtbicLabel {
  /** Normalised full code, as printed. */
  code: string;
  /** The patient-level serial the tubes share. */
  serial: string;
  cityCode: string;
  /** STOOL_1..STOOL_4 | SWAB_1..SWAB_4 | SPUTUM, or legacy STOOL */
  specimenKind: string;
  year: number;
}

/**
 * Parses a printed code, or returns null if it is not one of this series.
 *
 * Shape only. A code can parse perfectly and still never have been issued --
 * callers must check it against `SampleLabel` before trusting it.
 */
export const parseEtbic = (code: string): EtbicLabel | null => {
  const v = normaliseEtbic(code);
  const m = ETBIC_PATTERN.exec(v);
  if (!m) return null;

  const [, serialNo, cityCode, suffix, year] = m;
  return {
    code: v,
    serial: `${serialNo}-ETBIC-${cityCode}/${year}`,
    cityCode,
    specimenKind: SPECIMEN_BY_SUFFIX[suffix],
    year: Number(year),
  };
};

/** True when this string looks like a label from the NGO's series. */
export const isEtbicLabel = (code: string): boolean =>
  ETBIC_PATTERN.test(normaliseEtbic(code));

/**
 * City segment to the programme city name the app sends in `city`.
 *
 * Only these three cities have an issued series. An unknown segment is not an
 * error here — it means the NGO extended the series and the map has not caught
 * up, which must not stop a rider collecting a sample.
 */
const CITY_NAMES: Record<string, string> = {
  MUM: 'Mumbai',
  DEL: 'Delhi',
  CHN: 'Chennai',
};

export const cityNameFor = (cityCode: string): string | null =>
  CITY_NAMES[cityCode] ?? null;

/** `0001-ETBIC-MUM/2026` — the serial form, as stored on `Sample.qrCode`. */
export const SERIAL_PATTERN = /^\d{4}-ETBIC-[A-Z]{3}\/\d{4}$/;

export const isEtbicSerial = (code: string): boolean =>
  SERIAL_PATTERN.test(normaliseEtbic(code));

/**
 * Every scanned tube must belong to the same patient. Mixing two patients' label
 * sets would attach one child's results to another's record, so this is checked
 * on the device as well as here.
 */
export const sameSerial = (labels: EtbicLabel[]): boolean =>
  labels.length > 0 && labels.every((l) => l.serial === labels[0].serial);
