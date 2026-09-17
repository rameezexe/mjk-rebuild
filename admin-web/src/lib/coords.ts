/**
 * Pulls a latitude/longitude out of whatever an admin pastes: a full Google
 * Maps link, a "lat, lng" pair, or a bare coordinate. Short `maps.app.goo.gl`
 * links redirect and carry no coordinates, so those cannot be resolved here —
 * the caller should tell the user to paste the full link or the numbers.
 */
export function mapsLink(lat: number, lng: number): string {
  return `https://www.google.com/maps/search/?api=1&query=${lat},${lng}`;
}

export function parseCoords(
  input: string,
): { lat: number; lng: number } | null {
  const text = input.trim();
  if (!text) return null;

  const num = "(-?\\d{1,3}(?:\\.\\d+)?)";
  const patterns = [
    new RegExp(`@${num},${num}`), //  /maps/place/…/@19.04,72.84
    new RegExp(`!3d${num}!4d${num}`), //  embedded place data
    new RegExp(`[?&](?:q|ll|sll|query|center)=${num},${num}`), //  ?q=19.04,72.84
    new RegExp(`^\\s*${num}\\s*[, ]\\s*${num}\\s*$`), //  plain "19.04, 72.84"
  ];

  for (const re of patterns) {
    const m = text.match(re);
    if (m) {
      const lat = Number(m[1]);
      const lng = Number(m[2]);
      if (Math.abs(lat) <= 90 && Math.abs(lng) <= 180) return { lat, lng };
    }
  }
  return null;
}
