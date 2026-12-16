# The arcpy intersect functions (R/fct_intersect_vector_value.py) are loaded
# once in 01_setup.R, which also prepares project_path (dissolved, projected,
# with a landscape_id field) -- see prepare_boundaries().
source(file.path(CODE_DIR, "R/fct_intersect_raster_value.R")) # lookup_or_zero()

# Area (ha) or length (km) of each vector layer inside the project boundary.
# intersect_vector_values() returns {landscape_id: value}; a layer with no
# overlap has no entry, which lookup_or_zero() turns into 0 (#15).
vector_intersect <- function(vector_names, vector_paths, project_path){

  results <- list()
  for (i in 1:length(vector_paths)) {

    cat(sprintf("Processing %s - %s\n", vector_names[i], vector_paths[i]))

    values <- intersect_vector_values(vector_paths[i], project_path, "landscape_id")
    project_value <- lookup_or_zero(values, PROJECT_ID)

    results[[i]] <- data.frame(
      Dataset = vector_names[i],
      Path = vector_paths[i],
      Project_value = project_value,
      check.names = FALSE
    )
  }

  # Stack the per-row data.frames in `results` into a single data.frame
  return(do.call(rbind, results))
}
