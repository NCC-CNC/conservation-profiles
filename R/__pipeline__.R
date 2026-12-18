# Instructions for running this pipeline found here: https://github.com/NCC-CNC/conservation-profiles

# Start timer
start_time <- Sys.time()

# CODE_DIR is set by run.R when this codebase is shared across projects (see
# run_template.R); every source()/file path below is built from it explicitly
# rather than relying on the working directory. Falls back to "." (the
# current directory) for a direct, local run.
if (!exists("CODE_DIR")) CODE_DIR <- "."

# 01 Set up
source(file.path(CODE_DIR, "R/01_setup.R"))
source(file.path(CODE_DIR, "R/fct_landscape_setup.R"))
print("01 Setup ...")
# toml_path is set by run.R when this codebase is shared across projects
# (see run_template.R); falls back to a local setup.toml otherwise.
if (!exists("toml_path")) toml_path <- "setup.toml"
input <- setup(toml_path)
project_name <- gsub(" ", "_", input$data$project$project_name)
project_path <- input$data$project$project_path

# Landscape setup
# Choose the reference landscape as one of (setup.toml's [landscape] section):
#   Default:           The ERAP landscape of landscape_type ("ecoregion" or
#                      "priority_landscape") that most of the project falls in
#   Forced:            force_ecoregion = [69, 71] (ecoregions; several are
#                      combined) or force_priority_landscape = "BC - Interior" (one
#                      priority landscape). Takes priority over the default.
#   Custom landscape:  Any user provided landscape polygon (landscape_path).
#                      If provided, takes priority over other options.
landscape <- landscape_setup(input, project_path)
landscape_cfg    <- landscape$landscape_cfg
is_custom        <- landscape$is_custom
geoms            <- landscape$geoms
landscape_ids    <- landscape$landscape_ids

# Output file stem (used for both the xlsx and pdf). With a custom landscape,
# the landscape name is appended so the same project can be run against
# several landscapes without each run overwriting the last. Falls back to the
# landscape layer's name if landscape_name is blank.
output_name <- project_name
if (is_custom) {
  landscape_label <- landscape_cfg$landscape_name
  if (is.null(landscape_label) || !nzchar(landscape_label))
    landscape_label <- tools::file_path_sans_ext(basename(landscape_cfg$landscape_source_path))
  output_name <- paste0(project_name, "_x_", gsub(" ", "_", landscape_label))
}
output_name <- gsub('[\\\\/:*?"<>|]', "", output_name) # strip characters Windows doesn't allow in filenames

# 02 vector extractions
source(file.path(CODE_DIR, "R/02_extract_vector_data.R"))
print("02 Vector ...")
# "Project" gives the project area; "wtw" the project's overlap with the WTW
# solution (protected areas already erased, ERAPs #18)
vector_names <- c("Project", names(input$data$habitat_vector), "wtw")
vector_paths <- c(project_path, as.vector(unlist(input$data$habitat_vector)), input$data$protected_data$wtw_vector_path)
extracted_df <- vector_intersect(vector_names, vector_paths, project_path)

# 03 raster extractions
source(file.path(CODE_DIR, "R/03_extract_raster_data.R"))
print("03 Raster ...")
raster_data <- c(input$data$habitat_raster, input$data$pressures_raster)
raster_names <- names(raster_data)
raster_paths <- as.vector(unlist(raster_data))
extracted_df <- rbind(
  extracted_df, 
  raster_intersect(raster_names, raster_paths, project_path)
)

# other project layer extractions
print("Other layers ...")
# carbon storage
other_df <- NULL
if (length(input$data$other_raster) > 0) {
  other_df <- raster_cell_sum_intersect(names(input$data$other_raster), as.vector(unlist(input$data$other_raster)), project_path)
  other_df$Unit <- "tonnes"
}

# 04 species extractions using 1km grid data
source(file.path(CODE_DIR, "R/04_build_species_tab.R"))
print("04 Species ...")
species_dir <- input$data$paths$species_dir
species_df <- if (is_custom) {
  build_species_tab(species_dir, project_path, custom_landscape = landscape_cfg, geoms = geoms,
                    species_metadata_path = input$data$paths$species_metadata_path)
} else {
  build_species_tab(species_dir, project_path,
                    landscape_species_path = input$data$erap$species_table_path,
                    landscape_ids = landscape_ids)
}
species_summary_df <- summarise_species_tab(species_df)

# 05 build conservation profile table
source(file.path(CODE_DIR, "R/05_build_profile_excel.R"))
print("05 Excel ...")
cp_tabs <- build_profile_tab(extracted_df, landscape_ids, species_df, species_summary_df, other_df = other_df, geoms = geoms, cfg = input$data)

# 06 build conservation profile pdf
source(file.path(CODE_DIR, "R/06_build_profile_html.R"))
print("06 PDF...")
build_profile_html_pdf(
  cp_tabs,
  file.path(input$data$project$project_dir, paste0(output_name, "_conservation_profile.pdf")),
  prototype = TRUE
)


end_time <- Sys.time()
print(end_time - start_time)
