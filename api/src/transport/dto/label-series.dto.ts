import {
  ArrayMaxSize,
  ArrayNotEmpty,
  IsArray,
  IsString,
} from 'class-validator';

/**
 * A batch of printed codes from the NGO's spreadsheet.
 *
 * Capped at 2,000 per request: the full series is 11,100 labels, and pushing
 * that in one body would mean a multi-megabyte JSON payload parsed in memory on
 * a 1.9 GB box. The admin screen slices the paste and sends it in batches, which
 * also means a network hiccup costs one batch instead of the whole import.
 */
export class ImportLabelsDto {
  @IsArray()
  @ArrayNotEmpty()
  @ArrayMaxSize(2000)
  @IsString({ each: true })
  codes!: string[];
}
