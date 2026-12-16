# Gathers every dataset conservation profiles needs from an ERAPs v2 run into
# one working folder (issue #15, ERAPS_V2_PLAN.md Phase 0).
#
# Why: profiles must use exactly the same inputs as the ERAP report cards they
# are compared with. Data paths are read from erap-deer-code's own
# setup_ecoregions.toml / setup_priority_landscapes.toml, so whatever ERAPs
# ran with is what gets copied.
#
# Workflow: run locally, point setup.toml at the output folder and test, then
# copy the whole folder to Z: for other users. Re-run after every ERAPs run.
#
# Output layout (setup_template.toml paths assume this):
#   erap_v2_data.gdb/   all vector layers + the carbon raster, original names kept
#   rasters/            forest + human modification (pressure) rasters
#   species/            species tiffs + WTW_NAT_SPECIES_METADATA_project.xlsx
#   tables/             ERAPs attribute, species, territory and SharePoint link CSVs
#   manifest.csv        what was copied, from where, when, and from which ERAPs commit
#
# The SharePoint link CSVs hold internal URLs: never commit them to GitHub.
#
# Run from CODE_DIR (reads arcgis_config.toml here). Takes a while: ~25 GB.

# ---- settings: update as needed --------------------------------------------
erap_repo_dir <- "C:/Users/marc.edwards/Documents/Github/erap-deer-code"
erap_dir      <- "C:/Users/marc.edwards/Documents/PROJECTS/ERAPs_v2"
output_dir    <- "C:/Data/Conservation_Profiles_data_v02"

# Not an ERAPs input, but conservation profiles report it ([other_raster]), so
# it's gathered here too to keep all reference data in one folder
carbon_path   <- "C:/Users/marc.edwards/Documents/gisdata/carbon/carbon.gdb/total_abovebelow_c_aligned_crop_resample100m"

# ---- setup -------------------------------------------------------------------
arcgis_cfg <- RcppTOML::parseTOML("arcgis_config.toml")
reticulate::use_python(arcgis_cfg$python_path)
arcpy <- reticulate::import("arcpy")
arcpy$env$overwriteOutput <- TRUE

erap_cfg <- list(
  ecoregion          = RcppTOML::parseTOML(file.path(erap_repo_dir, "setup_ecoregions.toml")),
  priority_landscape = RcppTOML::parseTOML(file.path(erap_repo_dir, "setup_priority_landscapes.toml"))
)
eco <- erap_cfg$ecoregion # shared data paths are identical in both tomls

for (d in c("rasters", "species", "tables")) {
  dir.create(file.path(output_dir, d), recursive = TRUE, showWarnings = FALSE)
}
out_gdb <- file.path(output_dir, "erap_v2_data.gdb")
if (!arcpy$Exists(out_gdb)) arcpy$management$CreateFileGDB(output_dir, "erap_v2_data")

manifest <- list()
# Records one copied item; <<- appends to the script-level manifest list above, not a local copy.
add_to_manifest <- function(item, type, source, dest, detail) {
  manifest[[length(manifest) + 1]] <<- data.frame(
    item = item, type = type, source = source, destination = dest,
    detail = detail, copied_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  )
}

# ---- copy helpers ---------------------------------------------------------------
# Feature class into the single output gdb, keeping its layer name. Checks the
# feature count matches the source after copying.
copy_layer <- function(item, src) {
  layer <- basename(src)
  dest  <- file.path(out_gdb, layer)
  cat("Copying layer:", layer, "\n")
  arcpy$management$Copy(src, dest)
  n_src  <- as.integer(arcpy$management$GetCount(src)$getOutput(0L))
  n_dest <- as.integer(arcpy$management$GetCount(dest)$getOutput(0L))
  if (n_src != n_dest) stop("Feature count mismatch for ", layer, ": ", n_src, " vs ", n_dest)
  add_to_manifest(item, "feature class", src, dest, paste(n_dest, "features"))
}

# Raster stored inside a gdb, copied into the output gdb under the same name.
# Checks the copy has the same dimensions and cell size as the source.
copy_gdb_raster <- function(item, src) {
  layer <- basename(src)
  dest  <- file.path(out_gdb, layer)
  cat("Copying raster:", layer, "\n")
  arcpy$management$Copy(src, dest)
  shape <- function(p) { d <- arcpy$Describe(p); c(d$width, d$height, d$meanCellWidth, d$meanCellHeight) }
  if (!identical(shape(src), shape(dest))) stop("Raster dimensions mismatch for ", layer)
  s <- shape(dest)
  add_to_manifest(item, "gdb raster", src, dest, paste0(s[1], " x ", s[2], " cells, ", s[3], " m"))
}

# Single file (plus a .tif's sidecar files, e.g. .tif.aux.xml / .ovr) into a
# subfolder. Checks the file size matches the source after copying.
copy_file <- function(item, src, subdir) {
  dest_dir <- file.path(output_dir, subdir)
  cat("Copying file:", basename(src), "\n")
  sidecars <- list.files(dirname(src), pattern = paste0("^", gsub("([.])", "\\\\.", basename(src)), "\\."), full.names = TRUE)
  ok <- file.copy(c(src, sidecars), dest_dir, overwrite = TRUE, copy.date = TRUE)
  if (!all(ok)) stop("Failed to copy ", src)
  dest <- file.path(dest_dir, basename(src))
  if (file.size(src) != file.size(dest)) stop("File size mismatch for ", basename(src))
  add_to_manifest(item, "file", src, dest, paste(round(file.size(dest) / 1e6, 1), "MB"))
}

# Copy a file under a new name -- used where ERAPs keeps two files with the
# same name in different folders (e.g. species_table.csv per landscape type).
copy_file_as <- function(item, src, subdir, new_name) {
  dest <- file.path(output_dir, subdir, new_name)
  cat("Copying file:", basename(src), "->", new_name, "\n")
  if (!file.copy(src, dest, overwrite = TRUE, copy.date = TRUE)) stop("Failed to copy ", src)
  if (file.size(src) != file.size(dest)) stop("File size mismatch for ", new_name)
  add_to_manifest(item, "file", src, dest, paste(round(file.size(dest) / 1e6, 1), "MB"))
}

# Whole folder via robocopy (the species tiffs are ~2,800 files). robocopy exit
# codes 0-7 mean success; 8+ means at least one file failed.
copy_dir <- function(item, src, subdir) {
  dest <- file.path(output_dir, subdir, basename(src))
  cat("Copying folder:", src, "\n")
  status <- system2("robocopy", c(shQuote(src), shQuote(dest), "/E", "/MT:8", "/NFL", "/NDL", "/NJH", "/NJS"))
  if (status >= 8) stop("robocopy failed for ", src, " (exit code ", status, ")")
  n_src  <- length(list.files(src,  recursive = TRUE))
  n_dest <- length(list.files(dest, recursive = TRUE))
  if (n_src != n_dest) stop("File count mismatch for ", src, ": ", n_src, " vs ", n_dest)
  add_to_manifest(item, "folder", src, dest, paste(n_dest, "files"))
}

# ---- vector layers -> erap_v2_data.gdb ---------------------------------------------
# Habitat, protected areas and WTW: the exact layers ERAPs ran with
for (key in names(eco$habitat_vector)) copy_layer(key, eco$habitat_vector[[key]])
copy_layer("protected_vector_path", eco$protected_data$protected_vector_path)
copy_layer("canada_wtw_2026",       eco$protected_data$canada_wtw_2026)

# Indigenous territories (project-level intersect, Phase 5)
copy_layer("territories", file.path(erap_dir, "data_prep/indigenous_territories.gdb/territories"))

# Ecoregion lookup layer -- includes Arctic ecoregions that have no ERAP row,
# so a project's header can still name them (Phase 2)
copy_layer("ecoregion_lookup", file.path(erap_dir, "data_prep/ecoregions.gdb/ecoregions_ctef_v2_2_all_terrestrial"))

# ERAPs outputs: one row (and polygon) per landscape, used for the comparison
# side of the profile and for picking the largest-overlap landscape
for (type in names(erap_cfg)) {
  cfg <- erap_cfg[[type]]
  copy_layer(paste0("erap_", type), file.path(cfg$landscape$output_dir, paste0(cfg$landscape$output_name, ".gdb"), cfg$landscape$output_name))
}

# ---- rasters -----------------------------------------------------------------------
for (key in names(eco$habitat_raster))   copy_file(key, eco$habitat_raster[[key]],   "rasters")
for (key in names(eco$pressures_raster)) copy_file(key, eco$pressures_raster[[key]], "rasters")
copy_gdb_raster("carbon_storage", carbon_path)

# ---- species -----------------------------------------------------------------------
copy_dir("species_dir",            eco$species$species_dir,           "species")
copy_file("species_metadata_path", eco$species$species_metadata_path, "species")

# ---- tables ------------------------------------------------------------------------
# ERAPs attribute tables, landscape species tables, landscape territories and
# SharePoint report-card links -- one set per landscape type. species_table.csv
# has the same name for both types, so it's renamed on copy.
for (type in names(erap_cfg)) {
  cfg     <- erap_cfg[[type]]
  out_dir <- cfg$landscape$output_dir
  name    <- cfg$landscape$output_name
  links   <- sub("^ERAP_2026_", "sharepoint_links_", name) # e.g. sharepoint_links_ecoregions

  copy_file(paste0("erap_attributes_", type), file.path(out_dir, paste0(name, "_attributes.csv")), "tables")
  copy_file(paste0("territories_", type),     cfg$territories$territories_path,                    "tables")
  copy_file(paste0("sharepoint_links_", type), file.path(out_dir, paste0(links, ".csv")),           "tables")
  copy_file_as(paste0("species_table_", type),
               file.path(cfg$landscape$processing_dir, "species_table.csv"),
               "tables", paste0("species_table_", basename(cfg$landscape$processing_dir), ".csv"))
}

# ---- manifest ------------------------------------------------------------------------
# Records which ERAPs commit produced this data, so a profile can be traced
# back to the ERAP report cards it was compared with.
erap_commit <- tryCatch(
  system2("git", c("-C", shQuote(erap_repo_dir), "describe", "--tags", "--always", "--dirty"), stdout = TRUE),
  error = function(e) NA_character_
)
manifest_df <- do.call(rbind, manifest)
manifest_df$erap_commit <- erap_commit
write.csv(manifest_df, file.path(output_dir, "manifest.csv"), row.names = FALSE)

cat("\nDone:", nrow(manifest_df), "items copied to", output_dir, "\n")
cat("ERAPs commit:", erap_commit, "\n")
