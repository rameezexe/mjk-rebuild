"use client";

import { AppShell, PageHeader } from "@/components/shell";
import { SeriesImport } from "./series-import";
import { SeriesPrint } from "./series-print";

/**
 * The NGO's pre-printed label series: what stock is left, loading a new block,
 * and printing scannable stickers for it.
 *
 * A label here is never minted. The NGO prints the codes on physical tube
 * labels and sends the workbook; importing it is what makes those codes valid,
 * since the format carries no checksum and inventory membership is the only
 * thing distinguishing a real code from a plausible-looking one.
 *
 * The stickers exist because the NGO's labels are text only — there is nothing
 * on the tube for a camera to read, so without them the series can only be
 * entered by hand at the patient's side.
 */
export default function LabelsPage() {
  return (
    <AppShell>
      <div className="print:hidden">
        <PageHeader
          title="QR Labels"
          description="The NGO's pre-printed label series."
        />
      </div>
      <div className="space-y-4">
        <div className="print:hidden">
          <SeriesImport />
        </div>
        <SeriesPrint />
      </div>
    </AppShell>
  );
}
