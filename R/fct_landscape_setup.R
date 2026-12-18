source(file.path(CODE_DIR, "R/fct_get_landscape_id.R"))
source(file.path(CODE_DIR, "R/fct_custom_landscape_geoms.R"))

# Resolves what "landscape" the project is compared against:
#   - a custom user-supplied polygon ([landscape] landscape_path), if set;
#   - otherwise one or more ERAP landscapes of landscape_type ("ecoregion" or
#     "priority_landscape"), found by largest overlap with the project or set
#     with force_ecoregion / force_priority_landscape -- see get_landscape_ids().
# landscape_ids are landscape_id values in the ERAPs table (cfg$erap$erap_path);
# NA for a custom landscape.
landscape_setup <- function(input, project_path) {
  cfg <- input$data
  landscape_cfg <- cfg$landscape
  is_custom <- !is.null(landscape_cfg$landscape_path) && nzchar(landscape_cfg$landscape_path)

  if (is_custom) {
    geoms <- get_custom_landscape_geoms(cfg)
    landscape_ids <- NA
  } else {
    geoms <- NULL
    landscape_ids <- get_landscape_ids(
      project_path,
      landscape_type           = landscape_cfg$landscape_type,
      erap_path                = cfg$erap$erap_path,
      ecoregion_lookup_path    = cfg$paths$ecoregion_lookup_path,
      force_ecoregion          = landscape_cfg$force_ecoregion,
      force_priority_landscape = landscape_cfg$force_priority_landscape
    )
    cat("Comparing against", landscape_cfg$landscape_type, ":", paste(landscape_ids, collapse = " / "), "\n")
  }

  list(
    landscape_cfg    = landscape_cfg,
    is_custom        = is_custom,
    geoms            = geoms,
    landscape_type   = landscape_cfg$landscape_type,
    landscape_ids    = landscape_ids
  )
}
