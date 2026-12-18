#' This codebase is intended to live in one shared, git-synced location.
#' Each project gets its own folder containing just a `run_template.R` copy
#' (renamed `run.R`) and a `setup.toml` -- see run_template.R at the repo root.
#'
#' Installs any missing R packages
#' Reads in `setup.toml` (or the path passed in) and sets paths.
#'
#' @return A list with one element. "data" contains the parsed contents of
#' `setup.toml`.
#'
#' -----------------------------------------------------------------------------

source(file.path(CODE_DIR, "R/fct_get_landscape_id.R"))
source(file.path(CODE_DIR, "R/fct_prepare_boundaries.R"))

setup <- function(toml_path = "setup.toml") {
  required_pkgs <- c(
    "dplyr",
    "tidyr",
    "RcppTOML",
    "readr",
    "readxl",
    "sf",
    "terra",
    "exactextractr",
    "reticulate",
    "stringr",
    "openxlsx",
    "gridExtra",
    "png",
    "pagedown"
  )

  # Install missing packages
  for (pkg in required_pkgs) {
    if (!requireNamespace(pkg, quietly = TRUE)) {
      message(sprintf("Installing %s...", pkg))
      install.packages(pkg, repos = "https://cloud.r-project.org")
    }
  }

  terra::gdalCache(size = 8000) # Set GDAL cache size to 8GB -- after install, terra may not exist yet on a fresh system

  # Read-in toml and return configs
  cfg <- RcppTOML::parseTOML(toml_path)

  # every [project] setting must be filled in
  for (key in c("project_name", "project_dir", "project_path")) {
    value <- cfg$project[[key]]
    if (is.null(value) || !nzchar(value))
      stop(key, " is missing or empty in ", toml_path,
           ". Check that it's filled in under the [project] section header.")
  }

  # the ERAPs section matching landscape_type, e.g. [erap_ecoregion].
  # landscape_type is ignored for a custom landscape (landscape_path set).
  is_custom <- !is.null(cfg$landscape$landscape_path) && nzchar(cfg$landscape$landscape_path)
  if (!is_custom) {
    landscape_type <- cfg$landscape$landscape_type
    if (is.null(landscape_type) || !nzchar(landscape_type))
      stop('landscape_type is missing or empty. Set it to "ecoregion" or "priority_landscape", ',
           "or set landscape_path to use a custom landscape.")
    if (!landscape_type %in% c("ecoregion", "priority_landscape"))
      stop('landscape_type must be "ecoregion" or "priority_landscape", got: "', landscape_type, '"')
    cfg$erap <- cfg[[paste0("erap_", landscape_type)]]
  }

  # dissolve + reproject the project/custom boundaries into the scratch gdb
  cfg <- prepare_boundaries(cfg)

  return(list(data = cfg))
}
