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

  # stop early if setup.toml is a copy of an older template, which has
  # different sections and points at different data
  if (!is.null(cfg$custom_landscape) || is.null(cfg$landscape))
    stop(toml_path, " is from an older version of this pipeline. Copy setup_template.toml ",
         "again and re-enter the [project] and [landscape] fields.")

  # the ERAPs section matching landscape_type, e.g. [erap_ecoregion]
  if (is.null(cfg$landscape$landscape_type)) cfg$landscape$landscape_type <- "ecoregion"
  landscape_type <- cfg$landscape$landscape_type
  if (!landscape_type %in% c("ecoregion", "priority_landscape"))
    stop('landscape_type must be "ecoregion" or "priority_landscape", got: "', landscape_type, '"')
  cfg$erap <- cfg[[paste0("erap_", landscape_type)]]

  # dissolve + reproject the project/custom boundaries into the scratch gdb
  cfg <- prepare_boundaries(cfg)

  return(list(data = cfg))
}
