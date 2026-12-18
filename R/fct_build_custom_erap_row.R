source(file.path(CODE_DIR, "R/fct_read_feature.R"))
source(file.path(CODE_DIR, "R/03_extract_raster_data.R"))
source(file.path(CODE_DIR, "R/fct_erap_percentages.R"))

# A vector habitat's total inside the custom landscape, plus how much of it is
# protected and in WTW. Returns ha for polygons, km for lines; 0 where nothing
# overlaps.
vector_with_overlaps <- function(hab_path, cfg) {
  res <- intersect_vector_values_with_overlaps(
    hab_path, cfg$landscape$landscape_path, "landscape_id",
    list(protected = cfg$protected_data$protected_vector_path, wtw = cfg$protected_data$wtw_vector_path)
  )
  lapply(res, lookup_or_zero, ids = CUSTOM_LANDSCAPE_ID)
}

# Builds a one-row table for a custom landscape with the same columns as a
# row of the ERAPs table, calculated the same way as ERAPs (erap-deer-code
# R/03_protected_intactness.R, 04_habitat.R, 05_pressures.R, 06_wtw.R): raw
# areas (ha) and lengths (km) first, then every percentage from them in
# derive_erap_percentages(). geoms comes from get_custom_landscape_geoms().
#
# A custom landscape is one polygon, used for every metric including
# coastline (ERAPs uses a separate marine polygon for coastline). Ecoregion
# and ecozone columns aren't set here -- the profile reports the project's
# own ecoregion (get_overlapping_ecoregions() in build_profile_tab()).
build_custom_erap_row <- function(cfg, geoms) {

  print("building custom landscape assessment...")

  landscape_sf <- geoms$landscape_sf
  protected_sf <- geoms$protected_in_landscape_sf
  wtw_sf       <- geoms$wtw_in_landscape_sf

  out <- data.frame(
    landscape_id = cfg$landscape$landscape_name,
    landscape_ha = sum(as.numeric(sf::st_area(landscape_sf))) / 1e4,
    stringsAsFactors = FALSE
  )

  print("  protected area and WTW...")
  out$protected_ha <- lookup_or_zero(
    intersect_vector_values(cfg$protected_data$protected_vector_path, cfg$landscape$landscape_path, "landscape_id"),
    CUSTOM_LANDSCAPE_ID
  )
  out$wtw_area_ha <- lookup_or_zero(
    intersect_vector_values(cfg$protected_data$wtw_vector_path, cfg$landscape$landscape_path, "landscape_id"),
    CUSTOM_LANDSCAPE_ID
  )

  print("  pressures...")
  for (p in pressures) {
    out[[paste0(p, "_ha")]] <- intersect_raster_value(cfg$pressures_raster[[paste0("pressure_", p)]], landscape_sf)
  }

  print("  intactness...")
  intact_path   <- cfg$pressures_raster$pressure_intact
  modified_path <- cfg$pressures_raster$pressure_modified
  out$intact_ha             <- intersect_raster_value(intact_path,   landscape_sf)
  out$modified_ha           <- intersect_raster_value(modified_path, landscape_sf)
  out$protected_intact_ha   <- intersect_raster_value(intact_path,   protected_sf)
  out$protected_modified_ha <- intersect_raster_value(modified_path, protected_sf)

  # forest is a raster; the other habitats are vectors
  print("  habitat...")
  forest_path <- cfg$habitat_raster$habitat_forest
  out$forest_ha           <- intersect_raster_value(forest_path, landscape_sf)
  out$forest_protected_ha <- intersect_raster_value(forest_path, protected_sf)
  out$forest_wtw_ha       <- intersect_raster_value(forest_path, wtw_sf)

  for (h in setdiff(area_habitats, "forest")) {
    print(paste0("  ", h, "..."))
    vals <- vector_with_overlaps(cfg$habitat_vector[[paste0("habitat_", h)]], cfg)
    out[[paste0(h, "_ha")]]           <- vals$total
    out[[paste0(h, "_protected_ha")]] <- vals$protected
    out[[paste0(h, "_wtw_ha")]]       <- vals$wtw
  }

  for (h in linear_habitats) {
    print(paste0("  ", h, "..."))
    vals <- vector_with_overlaps(cfg$habitat_vector[[paste0("habitat_", h)]], cfg)
    out[[paste0(h, "_km")]]           <- vals$total
    out[[paste0(h, "_protected_km")]] <- vals$protected
    out[[paste0(h, "_wtw_km")]]       <- vals$wtw
  }

  derive_erap_percentages(out)
}
