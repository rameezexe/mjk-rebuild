export type Role = "ADMIN" | "STAFF" | "COURIER" | "DEVELOPER" | "VIEWER";

export const ROLE_LABEL: Record<Role, string> = {
  ADMIN: "Administrator",
  STAFF: "Field staff",
  COURIER: "MJK Staff",
  DEVELOPER: "Developer",
  VIEWER: "View only",
};
export interface CurrentUser {
  id: string;
  email: string;
  role: Role;
  isVerified: boolean;
}

export interface Region {
  id: number;
  name: string;
  emails?: { id: number; email: string }[];
  _count?: { users: number };
}

export interface ManagedUser {
  id: string;
  name: string;
  email: string;
  photoUrl: string | null;
  role: Role;
  isVerified: boolean;
  createdAt: string;
  regions: { id: number; name: string }[];
  /** Assigned programme geography (account metadata only). Each district carries its city. */
  tbDistricts: {
    id: number;
    name: string;
    city: { id: number; name: string };
  }[];
  _count?: { samples: number };
}

export interface Facility {
  hfid: number;
  name: string;
  address: string | null;
  contact: string | null;
  type: string | null;
  /**
   * Programme geography, widest first: state › district › TB unit.
   *
   * The API also returns `hub`, MJK's old transport grouping. The NGO stopped
   * using it and it is no longer shown or captured, so it is left off here.
   */
  state: string | null;
  district: string | null;
  tbUnitName: string | null;
  contactPersonName: string | null;
  contactPersonDesignation: string | null;
  staffEmail: string | null;
  /** True when a courier created this by naming a hospital in the app. */
  addedByRider?: boolean;
}

/** One specimen column on the dashboard. */
export interface DashboardSpecimen {
  key: string;
  label: string;
}

/** A city row: totals plus specimen-wise counts. */
export interface CityRow {
  city: string;
  /** Trips collected in range: new participants plus follow-ups. */
  collected: number;
  /** Trips that were the patient's first visit. */
  newParticipants: number;
  /** Trips 2+ for a patient. */
  followUps: number;
  /** Trips that reached the lab. */
  submitted: number;
  /** Tubes per specimen, across the trips in range. */
  specimens: Record<string, number>;
}

/** A city + district row. */
export interface DistrictRow extends CityRow {
  district: string;
}

/** An IRL-lab row: how many samples were routed to each lab. */
export interface LabRow {
  lab: string;
  city: string;
  collected: number;
  newParticipants: number;
  followUps: number;
  submitted: number;
}

/**
 * One scanned tube. A patient with 6 of 9 tubes scanned has 6 rows; each row
 * carries the times and rider of the trip that collected that tube.
 */
export interface PatientRow {
  qrCode: string;
  /** Which trip this row is, 1-based, out of `trips` for this patient. */
  trip: number;
  trips: number;
  patientName: string | null;
  nikshayId: string | null;
  projectId: string | null;
  city: string | null;
  district: string | null;
  sex: string | null;
  ageYears: number | null;
  ageMonths: number | null;
  patientType: string | null;
  testFor: string | null;
  /** The scanned tube code; null for an old MJK-coded sample with no tubes. */
  tube: string | null;
  /** This tube's specimen key, e.g. SWAB_1. */
  specimen: string;
  /** A tube collected again on this trip (admin asked; no new sticker).
   *  Optional so an API that predates repeats still parses. */
  repeat?: boolean;
  specimenOther: string | null;
  status: string;
  collectedOn: string;
  /** Null until this trip reaches the lab. */
  submittedOn: string | null;
  courier: string | null;
  lab: string | null;
  pickup: string | null;
  pickupKind: "HOUSE" | "HOSPITAL" | null;
  /**
   * Where the rider stood to collect. A patient's house has no address on
   * file anywhere, so the sheet turns these coordinates into a map link.
   */
  collectLatitude: number | null;
  collectLongitude: number | null;
  /** Box temperature logged at pickup and at the lab, if the rider gave one. */
  collectTempC: number | null;
  labTempC: number | null;
}

export interface Demographics {
  ageSex: { band: string; male: number; female: number; other: number }[];
  patientType: { PUBLIC: number; PRIVATE: number; unknown: number };
  testFor: { DIAGNOSIS: number; TREATMENT: number; unknown: number };
}

export interface TrendPoint {
  date: string;
  collected: number;
  submitted: number;
}

/** The full dashboard report, all scoped to the same date range. */
export interface DashboardReport {
  specimens: DashboardSpecimen[];
  cityRows: CityRow[];
  districtRows: DistrictRow[];
  labRows: LabRow[];
  patients: PatientRow[];
  demographics: Demographics;
  trend: TrendPoint[];
  /** Today (Indian time), whatever the date filter: tubes per city. */
  today: {
    date: string;
    rows: { city: string; collected: number; submitted: number }[];
  };
  transport: {
    overall: TransportStats;
    cities: (TransportStats & { city: string })[];
    sites: (TransitHours & { city: string; site: string })[];
    /** Trips whose lab time was before collection or over a week after it. */
    excluded: number;
  };
}

/** Collection -> lab hours over the trips that have both legs. */
export interface TransitHours {
  trips: number;
  avgHours: number | null;
  medianHours: number | null;
}

export interface TransportStats extends TransitHours {
  /** Box temperature readings across pickup and lab legs. */
  readings: number;
  avgTempC: number | null;
}

export interface IrlLab {
  id: number;
  name: string;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
}

/** Programme geography the courier app reads: a city, its TB districts and labs. */
export interface ProgrammeCity {
  id: number;
  name: string;
  districts: { id: number; name: string }[];
  labs: IrlLab[];
}

export interface Paginated<T> {
  items: T[];
  total: number;
  page: number;
  limit: number;
  pages: number;
}

export interface LabelCount {
  label: string;
  count: number;
}

/**
 * One city's stock of the NGO's pre-printed series. Counted in serials, not
 * labels: a serial is one patient, so `remaining` answers how many more children
 * can be registered in that city before it runs out.
 */
export interface LabelStock {
  cityCode: string;
  serials: number;
  used: number;
  remaining: number;
}

/**
 * One city's serials, as the rider's device caches them. Serials only: the six
 * tube suffixes are fixed, so every code rebuilds from a serial and the payload
 * stays a sixth of the size.
 */
export interface LabelPool {
  cityCode: string;
  updatedAt: string;
  serials: { serial: string; used: boolean; takenCodes: string[] }[];
}

/** What one import batch did. `added` is 0 when the file was already loaded. */
export interface LabelImportResult {
  seen: number;
  added: number;
  alreadyPresent: number;
}

/* ─────────────────────────────── Transport ─────────────────────────────── */

export type SampleStatus =
  "COLLECTED" | "AT_LAB" | "REPORT_COLLECTED" | "COMPLETED";

export type SampleStage =
  | "COLLECT_FROM_POINT"
  | "SUBMIT_TO_LAB"
  | "COLLECT_REPORT_FROM_LAB"
  | "SUBMIT_REPORT_TO_POINT";

/** Server-side verdict on the position supplied for a stage. */
export type LocationCheck =
  | "VERIFIED"
  | "OUT_OF_RANGE"
  | "STALE"
  | "INACCURATE"
  | "MOCKED"
  | "IMPLAUSIBLE"
  | "NO_LOCATION";

export interface SampleLeg {
  id: string;
  stage: SampleStage;
  /** Which collection trip this leg belongs to; legacy legs are all 1. */
  round: number;
  occurredAt: string;
  temperatureC: string | number | null;
  latitude: number | null;
  longitude: number | null;
  accuracyM: number | null;
  address: string | null;
  locationCheck: LocationCheck;
  distanceM: number | null;
  geofenceOverridden: boolean;
  ackName: string | null;
  ackDesignation: string | null;
  boxPhotoKey: string | null;
  samplePhotoKey: string | null;
  ackSignatureKey: string | null;
  /** The patient's Annexure for this trip, page by page. Only a collect leg
   *  carries any; legs from before Nov 2026 have none. */
  annexurePhotoKeys: string[];
}

export interface TransportSample {
  id: string;
  qrCode: string;
  status: SampleStatus;
  nikshayId: string | null;
  patientName: string | null;
  patientType: string | null;
  testFor: string | null;
  sampleCount: number;
  district: string | null;
  gpsDistanceM: number | null;
  formPhotoKey: string | null;
  formPhotoKeys: string[];
  /** LEGACY — the single annexure of a sample captured before Nov 2026. Newer
   *  ones carry theirs per trip, on `SampleLeg.annexurePhotoKeys`. */
  annexurePhotoKey: string | null;
  invoicedAt: string | null;
  createdAt: string;
  collectionPoint: {
    hfid: number;
    name: string;
    district: string | null;
  } | null;
  lab: { hfid: number; name: string; district: string | null } | null;
  pickupKind: "HOUSE" | "HOSPITAL" | null;
  /** The hospital the rider typed or matched. Never set for a house. */
  pickupName: string | null;
  /** The IRL the sample was submitted to. */
  irlLab: { id: number; name: string } | null;
  specimen: { id: number; name: string } | null;
  testType: { id: number; name: string } | null;
  courier: { id: string; name: string } | null;
  legs: SampleLeg[];
  /** The tubes of this patient's sheet collected so far, and on which trip. */
  labels: SampleTube[];
  /** Tubes an admin asked to be collected again. Optional only so an API
   *  that predates repeats still renders. */
  repeats?: TubeRepeat[];
}

/** A tube collected again: asked for by an admin, collected on a later trip
 *  with no new sticker. `round` null means still waiting for a rider. */
export interface TubeRepeat {
  id: string;
  labelCode: string;
  label: { specimenKind: string };
  note: string | null;
  requestedAt: string;
  requestedBy: { id: string; name: string } | null;
  round: number | null;
  collectedAt: string | null;
  collectedBy: { id: string; name: string } | null;
}

export interface SampleTube {
  code: string;
  specimenKind: string;
  round: number | null;
  claimedAt: string | null;
  claimedBy: { id: string; name: string } | null;
}

export interface InvoicePreview {
  kind: "SAMPLE";
  district: string;
  rate: number;
  total: number;
  amount: number;
  samples: {
    id: string;
    qrCode: string;
    patientName?: string | null;
  }[];
}

export interface TransportInvoice {
  id: string;
  /**
   * KILOMETER still appears on invoices raised before riders moved to a fixed
   * salary in Aug 2026. Nothing generates them now, but old ones must open.
   */
  kind: "KILOMETER" | "SAMPLE";
  district: string;
  fromDate: string;
  toDate: string;
  rate: string;
  total: string;
  amount: string;
  createdAt: string;
  createdBy: { id: string; name: string } | null;
  _count?: { items: number };
}

export interface TransportInvoiceDetail extends TransportInvoice {
  items: {
    id: string;
    kilometers: number | null;
    sample: {
      id: string;
      qrCode: string;
      patientName: string | null;
      district: string | null;
    };
  }[];
}

/** Specimen / test-type dropdown entry, with how many samples reference it. */
export interface TransportMaster {
  id: number;
  name: string;
  _count?: { samples: number };
}
