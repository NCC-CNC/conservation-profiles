# Plan: align conservation profiles with ERAPs v2

Tracking issue: [#15](https://github.com/NCC-CNC/conservation-profiles/issues/15)
Source handoff: `erap-deer-code/CONSERVATION_PROFILES_CHANGES.md` (checked against ERAPs v0.2, 2026-12-15)

Update this file as work progresses: tick off tasks and add notes under the phase they belong to.

## Goals

- Use the same input data and calculations as ERAPs v2, so a conservation profile's landscape values match the ERAP report card.
- Let users compare a project against an ecoregion or an ERAPs priority landscape.
- Add the Indigenous territories that overlap the project.
- Link each profile to the full ERAP report card on SharePoint.
- Generate profiles in English, French or both.

## Decisions

| # | Topic | Decision |
|---|---|---|
| 1 | Clipping to land | Don't clip project or custom-landscape boundaries. Every boundary is processed exactly as the user provides it; preparing it is the user's job. |
| 2 | Coastline | Intersect CanCoast directly with the boundary as provided. No buffer, because user boundaries can't be standardized. |
| 3 | Data location | A gather script copies the ERAPs v2 data into a working folder. Marc runs locally from that folder, then copies it to Z: for other users. |
| 4 | Language | Translate both the Excel workbook and the PDF. |
| 5 | Rounding (ERAPs #23) | Excel: 2 decimal places. PDF: whole number for values ≥ 1, 1 decimal place for 0.5 to < 1, 2 decimal places for < 0.5, so small values never display as 0. Same as ERAPs. |
| 6 | SharePoint links | ERAPs builds the links CSVs; the gather script copies them into the data folder. The CSVs hold full URLs, so they must never be committed. A gitignored SharePoint config is needed in ERAPs script 15, not here. |
| 7 | Territories | The project side reports the % of the project in each territory. Test whether the landscape's territories also fit; if it's too messy, report the project side only. |
| 8a | Landscape intactness | Match the ERAP report card: a four-segment donut, ERAPs' two headline sentences, and the Protected / Unprotected / Total table. The project side stays intact vs. modified within the project boundary. |
| 8b | Protected area when combining ecoregions | Use land-only `protected_ha`. |
| 9 | Comparison landscape | New `landscape_type = "ecoregion" \| "priority_landscape"` setting, required unless a custom `landscape_path` is set. Priority landscapes are never combined. |
| 10 | French text | Use the ERAPs translations, including drafts. Collect any new strings from this repo, plus the ERAPs drafts, into one translation request. |

## Phase 0: Gather script

- [x] Write `gather_erap_v2_data.R`, replacing `package_source_data.R`. It copies into one working folder:
  - from `ERAPs_v2/data_prep`:
    - habitat layers, including peatlands, CanCoast coastline and the forest tif;
    - `cpcad_ncc_dslv_2025`;
    - `Canada_wtw_2026`;
    - species tiffs and `WTW_NAT_SPECIES_METADATA_project.xlsx`;
    - `indigenous_territories.gdb/territories`;
    - `ecoregions_ctef_v2_2_all_terrestrial`.
  - from `ERAPs_v2/output`:
    - `ERAP_2026_ecoregions` and `ERAP_2026_priority_landscapes` (gdb and attribute CSVs);
    - `species_table.csv`;
    - the territories CSV;
    - `sharepoint_links_ecoregions.csv` and `sharepoint_links_priority_landscapes.csv`.
  - the human modification pressure rasters, so the folder holds everything needed.
- [x] Write a manifest into the folder: source paths, copy date and ERAPs version.
- [x] Point `setup_template.toml` at the Z: copy of the folder. Done: the template uses `Z:/CPP/Conservation_Profiles/Conservation_Profiles_data_v02` (confirmed); the local `setup.toml` uses `C:/Data/Conservation_Profiles_data_v02`.
- [x] Add `sharepoint_links_*.csv` to `.gitignore`, in case a copy lands in the repo.

Notes:
- The script reads the data paths from erap-deer-code's `setup_ecoregions.toml` and `setup_priority_landscapes.toml`, so it copies exactly what ERAPs ran with.
- It copies named layers, not whole gdbs, because `habitat.gdb` also holds leftover `*_bad_prj` and `*_broken` layers.
- Output layout:
  - `erap_v2_data.gdb`: all vector layers;
  - `rasters/`;
  - `species/`;
  - `tables/`: `species_table.csv` is renamed to `species_table_ecoregions.csv` and `species_table_priority_landscapes.csv`;
  - `manifest.csv`.
- Each copy is checked against its source: feature counts for layers, file sizes for files, file counts for folders.
- The data folder holds only shared reference data. Two copies: `C:/Data/Conservation_Profiles_data_v02` (Marc's local runs) and Z: (shared server where users run the pipeline). Project folders live elsewhere, and their setup.toml data paths point into it.
- First run completed 2026-12-16 from ERAPs `v0.2-1-g04675d9`: 31 items, 25 GB, all copy checks passed.

## Phase 1: Shared intersection code

- [x] Replace `R/fct_intersect_vector_value.py` with the ERAPs v2 version:
  - `intersect_vector_values()` sums areas without dissolving and runs one landscape at a time;
  - `intersect_vector_values_with_overlaps()` handles landscape, protected and WTW overlaps in one call.

  Results come back as a list keyed by `landscape_id`; a missing entry means 0.
- [x] Update the call sites:
  - project habitats in `R/02_extract_vector_data.R`;
  - custom landscapes in `R/fct_build_custom_erap_row.R`, rewriting the chained habitat ∩ landscape ∩ protected/WTW calls.
- [x] Dissolve project and custom-landscape boundaries into a single feature with a `landscape_id` field before intersecting. The new code double-counts overlapping parts.
- [x] Make the raster helper calculate areas the same way as ERAPs: `exact_extract` with cell coverage area, converted to ha and summed per `landscape_id`.
- [x] Smoke test on HG_Rainforests with the v1 data, comparing against its existing Excel. Passed 2026-12-16 in 2.4 min:
  - project area, every vector habitat and forest match the old values to 4 decimal places;
  - the custom-landscape lakes and rivers totals, protected % and WTW % match to the displayed precision;
  - grassland (no overlap) correctly returns 0, which exercises the `lookup_or_zero()` fix.
- [x] Pre-existing bug: the scratch-gdb cleanup doesn't fire when R exits, so a `cp_scratch_*` folder (~2 MB) is left in `%TEMP%` after every run. 16 had built up since October. Fixed in Phase 2: an R exit hook now deletes the folder (tested).
- [x] Apply the `lookup_or_zero()` empty-result fix to erap-deer-code (erap-deer-code#48).

Notes:
- **Python module:** the ERAPs portion of `fct_intersect_vector_value.py` is byte-identical to erap-deer-code v0.2. There are two additions, both marked "conservation-profiles only":
  - the per-run scratch gdb (commit 41d7786);
  - `prepare_boundary()`.
- **Raster helper:** `R/fct_intersect_raster_value.R` is a copy of the ERAPs file. `intersect_raster_value()` in 03 is now a single-boundary wrapper around it.
- **Boundary preparation:** `R/fct_prepare_boundaries.R` replaces `fct_reproject_project_path.R`, which wrote `_reprojected.shp` files next to the user's data.
  - Boundaries are copied into the scratch gdb, which also reprojects them to the forest raster's projection; then dissolved, and given a `landscape_id` of `project` or `custom_landscape`.
  - The original paths are kept as `project_source_path` and `landscape_source_path`.
- **arcpy loading:** the arcpy functions now load once, in 01 setup, rather than in 02.
- **Bug found in the ERAPs `lookup_or_zero()`:** a completely empty result (no overlap with any landscape) returned `numeric(0)` instead of 0. Fixed here.
- **Overlay layers:** `intersect_vector_values_with_overlaps()` requires the protected and WTW overlay layers to be pre-dissolved. The v2 layers set in Phase 2 are; the v1 `wtw_vector_path` may not be, so custom-landscape WTW values aren't trustworthy until Phase 2 lands.

## Phase 2: Read the ERAPs v2 outputs

- [x] Read the landscape values from `ERAP_2026_ecoregions` or `ERAP_2026_priority_landscapes`, depending on `landscape_type`. Both have identical columns.
- [x] Apply the column renames:
  - **Identifiers:** `ECOREGION_ID`, `ECOREGION_NAME_EN/FR`, `ECOZONE_ID`, `ECOZONE_NAME_EN/FR`.
  - **Landscape values:** `landscape_ha`, `protected_pcnt`, `wtw_area_ha`, `wtw_percent`.
  - **Habitat cover:** `pcnt_landscape_*_cover`.

  `landscape_id` is now a name, not a number.
- [x] All areas are now ha; lengths stay km. `project_%_of_ecoregion` becomes `Project_area_ha / landscape_ha * 100`.
- [x] Landscape selection:
  - **Ecoregion:** the largest overlap with the project, or the list in `force_ecoregion`.
  - **Priority landscape:** the largest overlap with the project, or the single name in `force_priority_landscape`. Stop with an error if there's no overlap, or if more than one name is given.
  - **Custom landscape polygon:** overrides both, as now.
- [x] Ecoregion lookups use `ecoregions_ctef_v2_2_all_terrestrial`, which includes the Arctic. This covers both the comparison landscape and the header's list of overlapping ecoregions. If the largest-overlap ecoregion has no ERAP row (an Arctic ecoregion), stop with a message suggesting a custom landscape.
- [x] The header's ecoregion and ecozone rows always describe the project, whatever the comparison landscape.
- [x] Rewrite `combine_erap_rows()` to sum the `_ha` columns and recalculate every percentage exactly:
  - **WTW:** `sum(wtw_area_ha) / sum(landscape_ha) * 100`.
  - **Protected:** from `protected_ha` (land only). The old `protected_km2` no longer exists and would quietly sum to 0.
  - **Pressures and habitats:** sums of areas divided by summed area.
  - **Intactness:** see the next item.
- [x] Intactness when combining ecoregions (ERAPs #29, #41):
  1. Sum `intact_ha`, `modified_ha`, `protected_intact_ha` and `protected_modified_ha` across the ecoregions.
  2. `denom = intact + modified`. The pressure rasters don't always cover the polygon exactly, and this denominator keeps intact + modified at 100%.
  3. `intact_pcnt`, `modified_pcnt`, `protected_intact_pcnt` and `protected_modified_pcnt` = area / `denom` × 100, rounded to 2 decimal places.
  4. `unprotected_intact_pcnt = intact_pcnt − protected_intact_pcnt`, and the same for modified. Calculated from the rounded values, as ERAPs does, so protected + unprotected = total exactly in the table.

  A single ecoregion or priority landscape reads all six straight from its ERAPs row.
- [x] Landscape species: read the ERAPs `species_table.csv` filtered by `landscape_id`, instead of the per-ecoregion CSVs in `erap_species_dir`.
- [ ] Close #1 (WTW % when combining ecoregions), which ERAPs #18 supersedes.

Notes:
- **New config layout:**
  - `[custom_landscape]` is renamed `[landscape]` and gains `landscape_type` and `force_priority_landscape`. 01 stops with a clear message if given an old setup.toml.
  - New sections:
    - `[erap_ecoregion]` / `[erap_priority_landscape]`: the ERAPs table, species table, territories and links for each landscape type; 01 copies the active one to `cfg$erap`;
    - `[protected_data]`: protected areas and WTW, used by both project and custom-landscape code;
    - `[paths]`: `ecoregion_lookup_path` and `species_metadata_path`.
  - Removed:
    - `[prioritization_raster]`;
    - `[other_vector]`;
    - `[custom_landscape_data]`;
    - `erap_species_dir`;
    - `fct_ecozone_lookup.R`.
  - Existing project `setup.toml` files need recreating from the template.
- **Carbon storage** (`[other_raster]`) isn't an ERAPs dataset; the gather script now copies it into `erap_v2_data.gdb` as well, so all reference data is in one folder.
- **Interim columns brought forward to Phase 2:**
  - 05 reads coastline and peatlands columns, because the v2 table has them; labels and template work stay in Phase 4.
  - The landscape intactness table temporarily shows `intact_pcnt`/`modified_pcnt` until the Phase 4 grid.
- **`combine_erap_rows()`** also applies ERAPs' zero-out rule (erap-deer-code#7). Checked against all 149 ecoregions by recombining each with itself: every percentage matches ERAPs within 0.01, except coastline protected % (max 0.07). ERAPs divides unrounded km; its output stores km to 2 decimal places.
- **Lookups** transform the boundary to the national layer's projection. The reverse fails on geographic boundaries, because sf's spherical engine rejects a vertex in the ecoregion layer.
- **Tested on Tay River:**
  - ecoregion → Algonquin-Lake Nipissing;
  - priority landscape → ON - Ontario Central;
  - the force options and their three error messages work;
  - 1,059 species rows are read for the landscape.
- **Not yet runnable end to end:** the custom-landscape builder still writes the old column names until Phase 3.

## Phase 3: Match the ERAPs calculations

Custom landscapes (`R/fct_build_custom_erap_row.R`):

- [x] Intactness: the six percentages, using the same formulas as Phase 2. This needs an extra intersect of protected areas with the modified raster.
- [x] WTW % (ERAPs #18): % of the whole landscape, using the `Canada_wtw_2026` vector, which already has protected areas erased.
- [x] Peatlands as a fifth area habitat.
- [x] Rename shoreline to coastline, using CanCoast.
- [x] Set a habitat's protected and WTW % to 0 when its cover rounds to 0, as ERAPs does.

Project side:

- [x] Project WTW overlap from the `Canada_wtw_2026` vector, replacing `Canada_wtw_2024_noIncludes.tif`. Done in Phase 2: the v2 data has no WTW raster.
- [x] Move peatlands from `[other_vector]` to `[habitat_vector]`, so it's reported once, as a habitat. Done in Phase 2 (`[other_vector]` removed).

Species (`R/04_build_species_tab.R`):

- [x] Use the `*_terrestrial` metadata columns, renamed to `Canada_*` as ERAPs does. The workbook is already deduplicated. Row counts can shrink between ERAPs runs.
- [x] The SAR source is now `NCC_SAR_AOH`; the "SAR" text match in the totals still catches it.
- [x] `species_intersect()` divides ha-per-cell values by 100 only for files matching `"ECCC"`. `NCC_SAR_AOH` files have the same units but won't match, the same bug ERAPs hit. Key the conversion on `NCC_SAR_AOH`, as ERAPs now does.


Notes:

- The custom builder now outputs the same raw `_ha`/`_km` columns as the ERAPs table, and every percentage comes from `derive_erap_percentages()` in `R/fct_erap_percentages.R`. `combine_erap_rows()` uses the same function, so there is one copy of the ERAPs formulas. Checked against all 149 ecoregion rows: within 0.01 of ERAPs (rounding), except coastline protected at 0.07, as in Phase 2.
- Custom protected/WTW geometry uses ERAPs' arcpy `intersect_vector_geoms()` instead of sf `st_intersection`, so the clip matches ERAPs exactly.
- A custom landscape uses one polygon for every metric, coastline included. ERAPs uses a separate marine polygon for coastline.
- The custom species table uses ERAPs' `extract_species_km2_bulk()` (chunked bands). The combined-ecoregion species table now caps `Pct_Canada_range_in_landscape` at 100, as ERAPs does.
- [x] Ran 4 test configs end to end (Darkwoods and KFL; custom and automatic ecoregion and priority landscape). A custom landscape drawn to match an ERAP landscape gives the same values as the ERAPs table.

## Phase 4: Excel and template

- [ ] Add a Peatlands row, and rename Shoreline to Coastline, in the Excel habitat tables and on page 2. Page 2 now has 5 area habitats; check that it fits.
- [ ] Landscape intactness, matching the ERAP report card (`erap-deer-code/erap_template.html`, `donutSvg()` and `intactnessBlock()`):
  - **Donut:** four segments and colours:
    - protected intact `#82CC2E`;
    - unprotected intact `#CBEB9F`;
    - unprotected modified `#A6A6A6`;
    - protected modified `#787878`.

    The centre label shows the total intact %.
  - **Headlines:** port `intactnessHeadlines()`:
    - "{pct}% of landscape is intact";
    - a second sentence describing the unprotected land: none left, all intact, all modified, mostly intact (≥ ⅔), mostly modified (≤ ⅓) or a mix. Values under 0.005 count as zero.
  - **Table:** Intact / Modified rows by Protected / Unprotected / Total columns, with colour swatches.
  - **Excel:** the landscape intactness table uses the same grid, so 06 only reads values.
  - Check the fit on page 3.
- [ ] Project intactness stays intact vs. modified within the project boundary.
- [ ] Neutral comparison-side labels, e.g. "% of landscape" instead of "% of ecoregion". The panel title shows the landscape's name.
- [ ] Revisit the pressures footnote once intactness is updated.
- [ ] Pressure bars on a fixed 0–100% scale, ported from ERAPs (erap-deer-code#49, commit 9c6beb1), so bars compare across profiles. At the moment `pressureRows()` scales bars relative to the largest pressure (×1.05).
  - Bar width follows the displayed (1 dp) value.
  - "0.0%" shows no bar; any other value gets a 2% minimum width so it stays visible.
  - `pressureRows()` is shared by the landscape and project panels. Confirm whether the project's "% of project" bars switch too.
- [ ] Rounding per decision 5. Port the ERAPs PDF number formatter so both repos display numbers identically.
- [ ] Output file names include the landscape name, so one project can be run against several landscapes.
- [ ] Update `README.md` for the new data, setup.toml keys and landscape options.

## Phase 5: Indigenous territories (project)

- [ ] Intersect the project with `indigenous_territories.gdb/territories`, as ERAPs script 12 does.
- [ ] Report each territory's name, native-land.ca link and % of the project. Add it as a new Excel sheet and a PDF section; page 3's empty left panel is the likely spot. Reuse the ERAPs territories layout.
- [ ] Test-fit the landscape's territories, from the ERAPs territories CSV, using the landscape with the most territories:
  - If they don't fit, try names and links without %.
  - If that's still messy, drop them and report the project side only.

## Phase 6: Link to the ERAP report card

- [ ] Join `sharepoint_links_ecoregions.csv` or `sharepoint_links_priority_landscapes.csv` on `landscape_id`. Add the English or French link to the PDF; links stay clickable after Chrome prints the PDF.
- [ ] A `force_ecoregion` landscape gets one link per ecoregion. A custom landscape gets no link.
- [ ] Reminder: add a gitignored SharePoint config to erap-deer-code script 15.

## Phase 7: French

- [ ] Add `[project] language = "en" | "fr" | "both"`. `"both"` renders twice.
- [ ] Follow the ERAPs approach:
  - an R label list with `en`/`fr` entries, plus a `LABELS` block in the template that 06 replaces;
  - names from the `*_NAME_FR` columns;
  - French number formatting: `,` as the decimal separator and a non-breaking space before %;
  - French dates;
  - the French logo;
  - a `_FR` file-name suffix.
- [ ] Translate the Excel workbook: sheet names, column headers and labels.
- [ ] Reuse the ERAPs translations, drafts included. Keep a list of new strings for the combined translation request:
  - project tiles;
  - "Overlapping ecoregion(s)";
  - the "Other" layers;
  - territories;
  - neutral landscape labels.

## Phase 8: Validation

- [ ] A custom landscape that is the same land-clipped polygon ERAPs uses for one ecoregion matches that ecoregion's ERAPs row.
- [ ] One project run against both an ecoregion and a priority landscape.
- [ ] Rerun a few existing projects and explain the value changes. Changes are expected from:
  - the new data;
  - the WTW definition (#18);
  - the intactness definition (#29, #41);
  - moving peatlands to habitats.

## Delivery order

Phases 0–4 ship together, because the ERAPs output format change ties them together. Phases 5, 6 and 7 follow as separate pieces of work.
