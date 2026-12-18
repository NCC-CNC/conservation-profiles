source(file.path(CODE_DIR, "R/fct_read_feature.R"))

# The part of clip_path that falls inside the prepared landscape boundary, as
# an sf object. Uses the same arcpy intersect + dissolve as ERAPs
# (intersect_vector_geoms() in fct_intersect_vector_value.py), so a custom
# landscape is clipped exactly the way an ERAP landscape is. Zero rows when
# nothing overlaps.
clip_to_landscape <- function(landscape_path, clip_path) {
  clipped_path <- intersect_vector_geoms(landscape_path, clip_path, "landscape_id")
  clipped_sf   <- read_feature(clipped_path)
  delete_fc(clipped_path)
  clipped_sf
}

# Loads the geometries used by the custom landscape calculations (05) and
# species table (04): the landscape boundary, the protected areas within it,
# and the WTW areas within it. Built once per run and passed to both.
# cfg$landscape$landscape_path is the prepared boundary from
# prepare_boundaries(), which has a landscape_id field.
get_custom_landscape_geoms <- function(cfg) {
  landscape_path <- cfg$landscape$landscape_path
  list(
    landscape_sf              = read_feature(landscape_path),
    protected_in_landscape_sf = clip_to_landscape(landscape_path, cfg$protected_data$protected_vector_path),
    wtw_in_landscape_sf       = clip_to_landscape(landscape_path, cfg$protected_data$wtw_vector_path)
  )
}
