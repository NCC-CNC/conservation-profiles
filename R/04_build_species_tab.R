extract_raster_stack <- function(r_stack, boundary_sf) {

  vals <- exactextractr::exact_extract(
    x = r_stack,
    y = boundary_sf,
    fun = "sum",
    coverage_area = TRUE
  )
  names(vals) <- sub("^sum\\.", "", names(vals))
  vals_pivot <- tidyr::pivot_longer(
    data = round(vals / 10000, 4), # m2 to ha
    cols = colnames(vals),
    names_to = "File",
    values_to = "Project_ha"
  )
  return(vals_pivot)
}

# Pulls the multi-band species raster stack from species_dir. Built once by
# build_species_tab() and passed to both species_intersect() and
# build_landscape_species_tab() so the (1000+ file) stack only loads once per run.
build_species_stack <- function(species_dir) {
  r_paths <- list.files(species_dir, recursive = TRUE, full.names = TRUE, pattern = ".tiff?$")
  r_stack <- terra::rast(r_paths)
  names(r_stack) <- basename(terra::sources(r_stack))
  r_stack
}

# NCC_SAR_AOH rasters store ha of range per 1 km cell rather than a 0/1
# presence, so their extracted values are divided by 100 (as in ERAPs).
SPECIES_HA_PER_CELL_PATTERN <- "NCC_SAR_AOH"

# Species range area (km2) within each feature of boundary_sf, per
# id_col value and species file -- copied from ERAPs
# (erap-deer-code R/fct_build_species_tab.R). Plain exact_extract 'sum' (no
# coverage_area weighting): each 1 km cell already represents 1 km2. Bands are
# extracted in chunks to limit memory. Returns a long data.frame: id_col,
# File, km2.
extract_species_km2_bulk <- function(r_stack, boundary_sf, id_col, chunk_size = 100) {
  n_bands <- terra::nlyr(r_stack)
  chunk_starts <- seq(1, n_bands, by = chunk_size)

  chunks <- lapply(chunk_starts, function(start) {
    end <- min(start + chunk_size - 1, n_bands)
    vals <- exactextractr::exact_extract(r_stack[[start:end]], boundary_sf, fun = "sum")
    names(vals) <- sub("^sum\\.", "", names(vals))
    vals[[id_col]] <- boundary_sf[[id_col]]
    tidyr::pivot_longer(vals, cols = -dplyr::all_of(id_col), names_to = "File", values_to = "km2")
  })
  # boundary_sf can hold several rows per id, so sum per id and species
  df <- dplyr::bind_rows(chunks) |>
    dplyr::group_by(dplyr::across(dplyr::all_of(id_col)), File) |>
    dplyr::summarise(km2 = sum(km2), .groups = "drop")

  is_ha <- grepl(SPECIES_HA_PER_CELL_PATTERN, df$File)
  df$km2[is_ha] <- df$km2[is_ha] / 100
  df
}

# Loads Canada-wide species metadata from an Excel workbook (one sheet per
# source), as in ERAPs (erap-deer-code R/fct_build_species_tab.R). "Canada
# range" is each species' terrestrial range (the _terrestrial columns), to
# match the ERAPs species tables. Needed only for custom landscapes -- the
# ERAPs species tables already include these Canada_ columns.
load_species_meta <- function(species_metadata_path) {
  sheets <- readxl::excel_sheets(species_metadata_path)
  meta <- do.call(rbind, lapply(sheets, function(sheet) {
    readxl::read_excel(species_metadata_path, sheet) |>
      dplyr::select(
        "Source", "File", "Theme", "Sci_Name", "Common_Name", "Threat",
        "Total_Km2_terrestrial", "Protected_Km2_terrestrial",
        "Pct_Protected_terrestrial", "Goal_terrestrial"
      )
  }))

  names(meta)[names(meta) == "Total_Km2_terrestrial"]     <- "Canada_Total_km2"
  names(meta)[names(meta) == "Protected_Km2_terrestrial"] <- "Canada_Protected_km2"
  names(meta)[names(meta) == "Pct_Protected_terrestrial"] <- "Canada_Pct_Protected"
  names(meta)[names(meta) == "Goal_terrestrial"]          <- "Canada_Pct_Goal"

  meta$Canada_Pct_Goal           <- meta$Canada_Pct_Goal * 100
  meta$Canada_km2_Goal           <- meta$Canada_Total_km2 * (meta$Canada_Pct_Goal / 100)
  meta$Canada_Protection_Gap_km2 <- pmax(meta$Canada_km2_Goal - meta$Canada_Protected_km2, 0)

  meta
}

# Species table for a custom landscape, calculated as ERAPs does for each
# ERAP landscape (erap-deer-code R/07_species.R): species range within the
# landscape and within its protected areas, joined to Canada-wide metadata,
# with the landscape protection goal and gap. Same columns as the ERAPs
# species tables, so build_species_tab() treats both the same way.
build_landscape_species_tab <- function(r_stack, custom_landscape, geoms, species_metadata_path) {

  print("building landscape species table")

  df_total <- extract_species_km2_bulk(r_stack, geoms$landscape_sf, "landscape_id") |>
    dplyr::rename(Landscape_Total_km2 = km2)

  df_protected <- if (nrow(geoms$protected_in_landscape_sf) > 0) {
    extract_species_km2_bulk(r_stack, geoms$protected_in_landscape_sf, "landscape_id") |>
      dplyr::rename(Landscape_Protected_km2 = km2)
  } else {
    dplyr::mutate(df_total, Landscape_Protected_km2 = 0) |> dplyr::select(landscape_id, File, Landscape_Protected_km2)
  }

  df <- dplyr::left_join(df_total, df_protected, by = c("landscape_id", "File")) |>
    dplyr::filter(Landscape_Total_km2 > 0) |>
    tidyr::replace_na(list(Landscape_Protected_km2 = 0))

  species_meta <- load_species_meta(species_metadata_path)

  dplyr::inner_join(species_meta, df, by = "File") |>
    dplyr::mutate(
      Landscape_Goal_km2            = Canada_Pct_Goal / 100 * Landscape_Total_km2,
      Landscape_Protection_Gap_km2  = pmax(Landscape_Goal_km2 - Landscape_Protected_km2, 0),
      Pct_Canada_range_in_landscape = pmin(Landscape_Total_km2 / Canada_Total_km2 * 100, 100),
      Landscape                     = custom_landscape$landscape_name
    )
}

species_intersect <- function(r_stack, project_path) {

  # load project — dissolve to single feature so multi-polygon boundaries don't duplicate extraction rows
  project_sf <- read_feature(project_path) |>
    sf::st_union() |>
    sf::st_as_sf()

  # Note that these extractions are slow and require a lot of memory
  # We don't need to run the extract on all species, only the species intersecting
  # the ecoregion. We could do some pre-calculations (e.g. listing ecoregions that each
  # species intersects) that would allow us to filter down the number of extracts.
  # For now I'm just running the extract on all species.
  sp_df <- extract_raster_stack(r_stack, project_sf)

  # filter for species that intersect project
  sp_df <- sp_df[sp_df$Project_ha > 0,]

  # see SPECIES_HA_PER_CELL_PATTERN
  is_ha <- grepl(SPECIES_HA_PER_CELL_PATTERN, sp_df$File)
  sp_df$Project_ha[is_ha] <- sp_df$Project_ha[is_ha] / 100

  # add source theme
  sp_df$Source <-
    sapply(sub("T_NAT_", "", sp_df$File), function(x){
      y <- strsplit(x, "_")
      return(paste0(y[[1]][1], "_", y[[1]][2]))
    })

  return(sp_df)
}

# landscape_species_path is the ERAPs species table for the landscape type
# (one row per species per landscape_id); landscape_ids selects the
# landscape(s) being compared against. Not used for custom landscapes, which
# instead need custom_landscape, geoms and species_metadata_path.
build_species_tab <- function(species_dir, project_path, landscape_species_path = NULL, landscape_ids = NULL, custom_landscape = NULL, geoms = NULL, species_metadata_path = NULL){

  # built once and shared below -- loading the (1000+ file) species stack
  # twice per run would double an already-slow step
  r_stack <- build_species_stack(species_dir)

  # get species extractions for project
  species_df <- species_intersect(r_stack, project_path)

  if (!is.null(custom_landscape)) {

    landscape_df <- build_landscape_species_tab(r_stack, custom_landscape, geoms, species_metadata_path)

  } else {

    # the ERAPs species rows for the landscape(s) being compared against
    landscape_df <- readr::read_csv(landscape_species_path, show_col_types = FALSE) |>
      dplyr::filter(landscape_id %in% landscape_ids)

    # combine duplicate species (same File across multiple ecoregions)
    if (length(landscape_ids) > 1) {
      landscape_df <- landscape_df |>
        dplyr::group_by(File) |>
        dplyr::summarise(
          landscape_id              = paste(unique(landscape_id), collapse = " / "),
          Source                    = dplyr::first(Source),
          Theme                     = dplyr::first(Theme),
          Sci_Name                  = dplyr::first(Sci_Name),
          Common_Name               = dplyr::first(Common_Name),
          Threat                    = dplyr::first(Threat),
          Canada_Total_km2          = dplyr::first(Canada_Total_km2),
          Canada_Protected_km2      = dplyr::first(Canada_Protected_km2),
          Canada_Pct_Protected      = dplyr::first(Canada_Pct_Protected),
          Canada_Pct_Goal           = dplyr::first(Canada_Pct_Goal),
          Canada_km2_Goal           = dplyr::first(Canada_km2_Goal),
          Canada_Protection_Gap_km2 = dplyr::first(Canada_Protection_Gap_km2),
          Landscape_Total_km2       = sum(Landscape_Total_km2),
          Landscape_Protected_km2   = sum(Landscape_Protected_km2),
          .groups = "drop"
        ) |>
        dplyr::mutate(
          Landscape_Goal_km2            = Landscape_Total_km2 * (Canada_Pct_Goal / 100),
          Landscape_Protection_Gap_km2  = pmax(Landscape_Goal_km2 - Landscape_Protected_km2, 0),
          Pct_Canada_range_in_landscape = pmin(Landscape_Total_km2 / Canada_Total_km2 * 100, 100)
        )
    }
  }

  # join project species data — explicit key prevents many-to-many match on shared columns (e.g. Source)
  landscape_df <- dplyr::left_join(
    landscape_df,
    dplyr::select(species_df, File, Project_ha),
    by = "File"
  ) |>
    tidyr::replace_na(list(Project_ha = 0))

  return(landscape_df)
}

summarise_species_tab <- function(species_tab){

  summary_df <-
    species_tab |>
      dplyr::group_by(Source) |>
      dplyr::summarise(
        Landscape_count = dplyr::n(),
        Project_count = sum(Project_ha > 0, na.rm = TRUE),
        National_or_landscape_protection_shortfall = sum(Canada_Protection_Gap_km2 > 0 | Landscape_Protection_Gap_km2 > 0),
        Project_reduces_shortfall = sum((Canada_Protection_Gap_km2 > 0 | Landscape_Protection_Gap_km2 > 0) & Project_ha > 0))

  return(summary_df)
}
