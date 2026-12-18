# Boundary preparation.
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

  # Delete this run's scratch folder when R exits, or when the pipeline is run
  # again in the same session (re-sourcing this file replaces
  # scratch_cleanup_env, and R then cleans up the old one). This has to be done
  # from R: the .py file's own atexit hook never fires, because reticulate
  # doesn't shut Python down when R exits. The folder path is fixed here, so a
  # later run's scratch folder is never deleted by an earlier run's cleanup.
  scratch_dir <- reticulate::py_eval("_scratch_dir")
  reg.finalizer(scratch_cleanup_env, function(e) {
    try(reticulate::py_run_string(sprintf("_remove_scratch(r'%s')", scratch_dir)), silent = TRUE)
  }, onexit = TRUE)
  invisible(NULL)
}
scratch_cleanup_env <- new.env()

# Swaps cfg's project_path (and custom landscape_path, if set) for prepared
# copies in the scratch gdb. The original paths are kept as *_source_path,
# e.g. for building output file names.
prepare_boundaries <- function(cfg) {
  load_arcpy_functions(cfg)

  cfg$project$project_source_path <- cfg$project$project_path
  cfg$project$project_path <- prepare_boundary(cfg$project$project_path, "project_boundary", PROJECT_ID)

  custom <- cfg$landscape
  if (!is.null(custom$landscape_path) && nzchar(custom$landscape_path)) {
    cfg$landscape$landscape_source_path <- custom$landscape_path
    cfg$landscape$landscape_path <- prepare_boundary(custom$landscape_path, "custom_landscape_boundary", CUSTOM_LANDSCAPE_ID)
  }

  cfg
}
