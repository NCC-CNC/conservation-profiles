source(file.path(CODE_DIR, "R/fct_read_feature.R"))
source(file.path(CODE_DIR, "R/fct_get_landscape_id.R"))
source(file.path(CODE_DIR, "R/fct_excel_styles.R"))
source(file.path(CODE_DIR, "R/fct_custom_landscape_geoms.R"))
source(file.path(CODE_DIR, "R/fct_build_custom_erap_row.R"))

# Column names in the ERAPs table. Areas are ha, lengths km.
erap_header_cols <- c(
  "landscape_ha",
  "protected_pcnt",
  "wtw_percent",
  "wtw_area_ha"
)
area_habitats <- c("forest", "grassland", "wetland", "lakes", "peatlands")
habitat_area_cols <- as.vector(t(outer(area_habitats, c("cover", "protected", "wtw"), function(h, m)
  ifelse(m == "cover", paste0("pcnt_landscape_", h, "_cover"), paste0("pcnt_", h, "_", m)))))
linear_habitats <- c("rivers", "coastline")
habitat_linear_cols <- as.vector(t(outer(linear_habitats, c("km", "protected", "wtw"), function(h, m)
  ifelse(m == "km", paste0(h, "_km"), paste0("pcnt_", h, "_", m)))))
pressures <- c("forestry", "agriculture", "transport_high", "transport_low", "energy", "builtup")
pressure_cols <- paste0(pressures, "_pcnt")
# landscape intactness (ERAPs #29, #41), all % of intact + modified area
intactness_cols <- c(
  "intact_pcnt", "modified_pcnt",
  "protected_intact_pcnt", "protected_modified_pcnt",
  "unprotected_intact_pcnt", "unprotected_modified_pcnt"
)

# Combines several ERAP ecoregion rows into one landscape (force_ecoregion).
# Every area/length column is summed and every percentage recalculated from
# those sums -- never averaged -- using the same formulas as ERAPs, so a
# combined landscape gives the same numbers ERAPs would for that area. Results
# are rounded to 2 decimal places, like the ERAPs table (#23). Columns not
# recalculated here (e.g. ERAPs' action flags) are dropped. Returns a single
# row unchanged.
combine_erap_rows <- function(rows) {
  if (nrow(rows) == 1) return(rows)
  pct <- function(part, whole) if (whole > 0) round(part / whole * 100, 2) else 0

  # identity: " / "-joined; ecozone fields only if the ecoregions span several
  out <- data.frame(
    landscape_id      = paste(rows$landscape_id,      collapse = " / "),
    ECOREGION_ID      = paste(rows$ECOREGION_ID,      collapse = " / "),
    ECOREGION_NAME_EN = paste(rows$ECOREGION_NAME_EN, collapse = " / "),
    ECOREGION_NAME_FR = paste(rows$ECOREGION_NAME_FR, collapse = " / "),
    ECOZONE_ID        = paste(unique(rows$ECOZONE_ID),      collapse = " / "),
    ECOZONE_NAME_EN   = paste(unique(rows$ECOZONE_NAME_EN), collapse = " / "),
    ECOZONE_NAME_FR   = paste(unique(rows$ECOZONE_NAME_FR), collapse = " / "),
    stringsAsFactors  = FALSE
  )

  # every raw area (_ha) and length (_km) column is a plain sum
  for (col in grep("_(ha|km)$", names(rows), value = TRUE)) out[[col]] <- sum(rows[[col]])
  L <- out$landscape_ha

  # header: % of the whole landscape. WTW follows ERAPs #18,
  # protected uses land-only protected_ha.
  out$protected_pcnt <- pct(out$protected_ha, L)
  out$wtw_percent    <- pct(out$wtw_area_ha,  L)

  # pressures: % of landscape
  for (p in pressures) out[[paste0(p, "_pcnt")]] <- pct(out[[paste0(p, "_ha")]], L)

  # intactness (ERAPs #29, #41): denominator is intact + modified area, not
  # landscape_ha, so intact + modified = 100%. The unprotected values come from
  # the rounded percentages, as in ERAPs, so protected + unprotected = total
  # exactly in the profile's table.
  denom <- out$intact_ha + out$modified_ha
  out$intact_pcnt             <- pct(out$intact_ha,             denom)
  out$modified_pcnt           <- pct(out$modified_ha,           denom)
  out$protected_intact_pcnt   <- pct(out$protected_intact_ha,   denom)
  out$protected_modified_pcnt <- pct(out$protected_modified_ha, denom)
  out$unprotected_intact_pcnt   <- round(out$intact_pcnt   - out$protected_intact_pcnt,   2)
  out$unprotected_modified_pcnt <- round(out$modified_pcnt - out$protected_modified_pcnt, 2)

  # area habitats: cover = % of landscape; protected/WTW = % of the habitat.
  # As in ERAPs (erap-deer-code#7), protected/WTW are 0 when cover rounds to 0,
  # so a trace of habitat doesn't show e.g. "100% protected".
  for (h in area_habitats) {
    H <- out[[paste0(h, "_ha")]]
    cover <- pct(H, L)
    out[[paste0("pcnt_landscape_", h, "_cover")]] <- cover
    out[[paste0("pcnt_", h, "_protected")]]       <- if (cover == 0) 0 else pct(out[[paste0(h, "_protected_ha")]], H)
    out[[paste0("pcnt_", h, "_wtw")]]             <- if (cover == 0) 0 else pct(out[[paste0(h, "_wtw_ha")]],       H)
  }

  # linear habitats: protected/WTW = % of the habitat's length
  for (h in linear_habitats) {
    K <- out[[paste0(h, "_km")]]
    out[[paste0("pcnt_", h, "_protected")]] <- pct(out[[paste0(h, "_protected_km")]], K)
    out[[paste0("pcnt_", h, "_wtw")]]       <- pct(out[[paste0(h, "_wtw_km")]],       K)
  }

  out
}

# landscape_ids: landscape_id value(s) in the ERAPs table cfg$erap$erap_path
# (from landscape_setup()); ignored for a custom landscape.
build_profile_tab <- function(project_data, landscape_ids, species_df, species_summary_df, other_df = NULL, geoms = NULL, cfg = NULL, toml_path = "setup.toml"){

  # cfg should be the pipeline's already-prepared config (input$data from
  # setup()) so landscape$landscape_path points at prepare_boundaries()'s
  # dissolved, reprojected copy -- a fresh parseTOML() here would silently fall
  # back to the original (possibly wrong-CRS, undissolved) path.
  if (is.null(cfg)) cfg <- RcppTOML::parseTOML(toml_path)
  custom <- cfg$landscape

  # load erap table — support single or multiple landscape IDs, or build one
  # on the fly for a user-supplied custom landscape
  print("loading landscape data...")
  erap_row <- if (!is.null(custom$landscape_path) && nzchar(custom$landscape_path)) {
    build_custom_erap_row(cfg, geoms)
  } else {
    read_feature(cfg$erap$erap_path) |>
      sf::st_drop_geometry() |>
      dplyr::filter(landscape_id %in% landscape_ids) |>
      combine_erap_rows()
  }

  # pull header columns
  print("building header table...")
  header_df <-
    data.frame(
      Project_name = gsub("_", " ", project_name),
      Project_area_ha = project_data$Project_value[project_data$Dataset == "Project"],
      Project_wtw_ha = project_data$Project_value[project_data$Dataset == "wtw"]) |>
    cbind(erap_row[erap_header_cols]) |>
    dplyr::mutate(
      `project_%_of_landscape` = round(Project_area_ha / landscape_ha * 100, 2),
      `%_of_project_in_WTW`    = round(Project_wtw_ha / Project_area_ha * 100, 2)
    )

  # The ECOREGION_*/ECOZONE_* columns always describe the ecoregion(s) the
  # *project* itself overlaps, whatever landscape it's compared against --
  # " / "-joined when it spans more than one (matching combine_erap_rows()).
  project_sf <- read_feature(cfg$project$project_path)
  project_overlap <- get_overlapping_ecoregions(project_sf, cfg$paths$ecoregion_lookup_path)
  for (col in names(project_overlap)) {
    header_df[[col]] <- paste(unique(project_overlap[[col]]), collapse = " / ")
  }

  # landscape_name is the comparison landscape's display name: the custom
  # landscape's name, otherwise the ERAP landscape_id(s) actually used (an
  # ecoregion's English name, or a priority landscape's name). This can differ
  # from the project's own ecoregions above, e.g. with force_ecoregion.
  header_df$landscape_type <- if (!is.null(custom$landscape_path) && nzchar(custom$landscape_path))
    "custom" else custom$landscape_type
  header_df$landscape_name <- if (!is.null(custom$landscape_path) && nzchar(custom$landscape_path))
    custom$landscape_name else erap_row$landscape_id

  # pull habitat cols
  print("building habitat table...")
  habitat_area_df <- erap_row[habitat_area_cols] |>
    tidyr::pivot_longer(everything()) |>
    dplyr::mutate(
      habitat = stringr::str_match(name, "_([^_]+)_[^_]+$")[, 2],
      metric  = sub(".*_", "", name)) |>
    dplyr::select(-name) |>
    tidyr::pivot_wider(names_from = metric, values_from = value) |>
    dplyr::rename(
      Habitat = habitat,
      '% cover in ecoregion' = cover,
      '% of habitat protected' = protected,
      '% of habitat overlapping WTW' = wtw) |>
    dplyr::left_join(
      project_data |>
        dplyr::filter(grepl("^habitat_", Dataset), !grepl("rivers|coastline", Dataset)) |>
          dplyr::mutate(Habitat = sub("habitat_", "", Dataset)) |>
        dplyr::select(Habitat, 'Project total (ha)' = Project_value),
      by = "Habitat"
    ) |>
    dplyr::mutate(`% of project` = `Project total (ha)` / header_df$Project_area_ha * 100)
    
  habitat_linear_df <- erap_row[habitat_linear_cols] |>
    tidyr::pivot_longer(everything()) |>
    dplyr::mutate(
      habitat = stringr::str_extract(name, "rivers|coastline"),
      metric  = sub(".*_", "", name)) |>
    dplyr::select(-name) |>
    tidyr::pivot_wider(names_from = metric, values_from = value) |>
    dplyr::rename(
      Habitat = habitat,
      'Total in ecoregion (km)' = km,
      '% of habitat protected' = protected, 
      '% of habitat overlapping WTW' = wtw) |>
    dplyr::left_join(
      project_data |>
        dplyr::filter(grepl("^habitat_", Dataset), grepl("rivers|coastline", Dataset)) |>
          dplyr::mutate(Habitat = sub("habitat_", "", Dataset)) |>
          dplyr::select(Habitat, 'Project total (km)' = Project_value),
        by = "Habitat"
      )
    
  # pull pressures
  print("building pressures table...")
  pressures_df <- erap_row[pressure_cols] |>
    tidyr::pivot_longer(everything()) |>
    dplyr::left_join(
      project_data |>
      dplyr::filter(grepl("^pressure_", Dataset)) |>
      dplyr::mutate(name = paste0(sub("pressure_", "", Dataset), "_pcnt")) |>
      dplyr::select(name, 'Project total (ha)' = Project_value) |>
      dplyr::mutate(`% of project` = `Project total (ha)` / header_df$Project_area_ha *100),
        by = "name"
      ) |>
    dplyr::mutate(name = dplyr::case_match(
      name,
      "forestry_pcnt" ~ "Forestry footprint",
      "agriculture_pcnt" ~ "Agriculture footprint",
      "transport_high_pcnt" ~ "Transport footprint - higher intensity",
      "transport_low_pcnt" ~ "Transport footprint - lower intensity",
      "energy_pcnt" ~ "Energy and mining footprint",
      "builtup_pcnt" ~ "Urban and built up footprint"
    )) |>
    dplyr::rename(
    "Pressure" = name,
    '% of ecoregion' = value
  )
  
  # pull intactness
  print("building intactness table...")
  # INTERIM (#15 Phase 2): landscape intact vs modified across the whole
  # landscape. Phase 4 replaces this with the ERAP report card's
  # protected/unprotected grid, using all of intactness_cols.
  intactness_df <- erap_row[c("intact_pcnt", "modified_pcnt")] |>
    dplyr::rename(
      "intact" = intact_pcnt,
      "modified" = modified_pcnt) |>
    tidyr::pivot_longer(everything()) |>
    dplyr::left_join(
      project_data |>
      dplyr::filter(grepl("^pressure_", Dataset)) |>
      dplyr::mutate(name = sub("pressure_", "", Dataset)) |>
      dplyr::select(name, 'Project total (ha)' = Project_value) |>
      dplyr::filter(name %in% c("intact", "modified")) |>
      dplyr::mutate("% of project" = round(`Project total (ha)` / sum(`Project total (ha)`, na.rm = TRUE) *100, 1)),
        by = "name"
      ) |>
    dplyr::mutate(name = dplyr::case_match(
      name,
      "intact" ~ "Intact",
      "modified" ~ "Modified")) |>
    dplyr::rename(
      "Condition" = name,
      "% of ecoregion" = value)
    
  print("saving xlsx...")
  # combine into formatted excel table and save
  wb <- openxlsx::createWorkbook()

  openxlsx::addWorksheet(wb, "Header")
  openxlsx::writeData(wb, "Header", header_df)
  apply_ncc_table(wb, "Header", header_df)

  openxlsx::addWorksheet(wb, "Habitat")
  openxlsx::writeData(wb, "Habitat", habitat_area_df)
  apply_ncc_table(wb, "Habitat", habitat_area_df)
  openxlsx::writeData(wb, "Habitat", habitat_linear_df, startRow = nrow(habitat_area_df) + 4)
  apply_ncc_table(wb, "Habitat", habitat_linear_df, start_row = nrow(habitat_area_df) + 4)
  
  openxlsx::addWorksheet(wb, "Pressures")
  openxlsx::writeData(wb, "Pressures", intactness_df)
  apply_ncc_table(wb, "Pressures", intactness_df)
  openxlsx::writeData(wb, "Pressures", pressures_df, startRow = nrow(intactness_df) + 4)
  apply_ncc_table(wb, "Pressures", pressures_df, start_row = nrow(intactness_df) + 4)

  # append overall and species-at-risk totals (summed across sources; SAR
  # sources identified by "SAR" in Source) -- read by name in the PDF
  if (!is.null(species_summary_df)) {
    sum_counts <- function(df, label) {
      df |>
        dplyr::ungroup() |>
        dplyr::summarise(dplyr::across(-Source, ~ sum(.x, na.rm = TRUE))) |>
        dplyr::mutate(Source = label, .before = 1)
    }
    species_summary_df <- dplyr::bind_rows(
      species_summary_df,
      sum_counts(species_summary_df, "Total"),
      sum_counts(dplyr::filter(species_summary_df, grepl("SAR", Source)), "SAR total")
    )
  }

  openxlsx::addWorksheet(wb, "Species Summary")
  openxlsx::writeData(wb, "Species Summary", species_summary_df)
  apply_ncc_table(wb, "Species Summary", species_summary_df)

  openxlsx::addWorksheet(wb, "Species")
  openxlsx::writeData(wb, "Species", species_df)
  apply_ncc_table(wb, "Species", species_df)

  other_display_df <- NULL
  if (!is.null(other_df)) {
    other_display_df <- data.frame(
      Layer = tools::toTitleCase(gsub("_", " ", other_df$Dataset)),
      `Project value` = other_df$Project_value,
      Unit = other_df$Unit,
      check.names = FALSE
    )
    # % of project only applies to area (ha) layers; NA otherwise
    other_display_df$`% of project` <- ifelse(
      other_df$Unit == "ha",
      round(other_df$Project_value / header_df$Project_area_ha * 100, 1),
      NA_real_
    )
    openxlsx::addWorksheet(wb, "Other")
    openxlsx::writeData(wb, "Other", other_display_df)
    apply_ncc_table(wb, "Other", other_display_df)
  }

  source_data_df <- do.call(rbind, lapply(names(cfg), function(section) {
    keys <- setdiff(names(cfg[[section]]), "project_dir")
    # paste/collapse each key's value to one string -- keeps one row per key
    # even for zero-length (e.g. force_ecoregion = []) or multi-value
    # (e.g. force_ecoregion = [69, 71]) fields, which unlist() would otherwise
    # mangle into the wrong number of rows
    vals <- vapply(keys, function(k) paste(cfg[[section]][[k]], collapse = ", "), character(1))
    data.frame(Variable = keys, Path = vals, stringsAsFactors = FALSE, row.names = NULL)
  }))
  openxlsx::addWorksheet(wb, "source_data")
  openxlsx::writeData(wb, "source_data", source_data_df)
  apply_ncc_table(wb, "source_data", source_data_df)

  xlsx_path <- file.path(input$data$project$project_dir, paste0(output_name, "_conservation_profile.xlsx"))
  tryCatch(
    openxlsx::saveWorkbook(wb, xlsx_path, overwrite = TRUE),
    error = function(e) stop("Could not save Excel file (is it open?): ", xlsx_path, "\n", conditionMessage(e))
  )

  return(
    list(
      header = header_df,
      habitat_area = habitat_area_df,
      habitat_linear = habitat_linear_df,
      intactness = intactness_df,
      pressures = pressures_df,
      species_summary = species_summary_df,
      species = species_df,
      other = other_display_df
    )
  )
}