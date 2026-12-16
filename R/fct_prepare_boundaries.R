# Boundary preparation (#15). Replaces the old reproject_project_path(), which
# wrote a "_reprojected.shp" next to the user's source data.
#
# The ERAPs intersect functions (R/fct_intersect_vector_value.py) sum clipped
# features without dissolving, so every boundary must be a single dissolved
# feature, and they loop over a landscape_id field. prepare_boundary() (in that
# .py file) copies the boundary into the run's scratch gdb -- reprojecting it to
# habitat_forest's projection on the way -- dissolves it and adds landscape_id.
# The user's source data is never modified, and the boundary is otherwise used
# exactly as supplied (no clipping to land, no buffering).

# landscape_id values given to the prepared boundaries; used to read results
# back out of intersect_vector_values() with lookup_or_zero()
PROJECT_ID          <- "project"
CUSTOM_LANDSCAPE_ID <- "custom_landscape"

# Loads the arcpy functions once per run. Sourcing the .py also creates the
# run's own scratch gdb, which is removed when the R session ends.
load_arcpy_functions <- function(cfg) {
  arcgis_cfg <- RcppTOML::parseTOML(file.path(CODE_DIR, "arcgis_config.toml"))
  reticulate::use_python(arcgis_cfg$python_path)
  reticulate::source_python(file.path(CODE_DIR, "R/fct_intersect_vector_value.py"), envir = globalenv())
  set_output_projection(cfg$habitat_raster$habitat_forest)
}

# Swaps cfg's project_path (and custom landscape_path, if set) for prepared
# copies in the scratch gdb. The original paths are kept as *_source_path,
# e.g. for building output file names.
prepare_boundaries <- function(cfg) {
  load_arcpy_functions(cfg)

  cfg$project$project_source_path <- cfg$project$project_path
  cfg$project$project_path <- prepare_boundary(cfg$project$project_path, "project_boundary", PROJECT_ID)

  custom <- cfg$custom_landscape
  if (!is.null(custom$landscape_path) && nzchar(custom$landscape_path)) {
    cfg$custom_landscape$landscape_source_path <- custom$landscape_path
    cfg$custom_landscape$landscape_path <- prepare_boundary(custom$landscape_path, "custom_landscape_boundary", CUSTOM_LANDSCAPE_ID)
  }

  cfg
}
