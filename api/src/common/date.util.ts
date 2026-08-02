/**
 * Calendar dates (diagnosis date, visit date) must not shift across timezones.
 * Excel/CSV parsers hand back Dates built in server-local time, so 2023-05-05
 * becomes 2023-05-04T18:30Z in IST. Pin the calendar day to UTC midnight instead.
 */
export function toUtcDateOnly(value: unknown): Date | undefined {
  if (value === null || value === undefined || value === '') return undefined;

  if (value instanceof Date) {
    if (Number.isNaN(value.getTime())) return undefined;
    return new Date(
      Date.UTC(value.getFullYear(), value.getMonth(), value.getDate()),
    );
  }

  const str = String(value).trim();

  // Plain YYYY-MM-DD — take the literal calendar day, no parsing surprises.
  const iso = /^(\d{4})-(\d{2})-(\d{2})/.exec(str);
  if (iso) {
    return new Date(Date.UTC(+iso[1], +iso[2] - 1, +iso[3]));
  }

  // DD/MM/YYYY and DD-MM-YYYY — Nikshay exports use day-first.
  const dayFirst = /^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/.exec(str);
  if (dayFirst) {
    return new Date(Date.UTC(+dayFirst[3], +dayFirst[2] - 1, +dayFirst[1]));
  }

  const parsed = new Date(str);
  if (Number.isNaN(parsed.getTime())) return undefined;
  return new Date(
    Date.UTC(
      parsed.getFullYear(),
      parsed.getMonth(),
      parsed.getDate(),
    ),
  );
}
