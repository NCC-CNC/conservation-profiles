# Landscape and ecoregion lookups.
source(file.path(CODE_DIR, "R/fct_read_feature.R"))

# Area (ha) of boundary_sf inside each polygon of layer_sf, one row per
# polygon it overlaps, largest first. Overlaps under 0.1% of boundary_sf's own
# area are dropped: st_intersection() can return zero-area slivers where a
# boundary only touches a neighbouring polygon along an edge. (ERAPs found a
# perimeter/area ratio more reliable for slivers; worth trying if this ever
# drops or keeps the wrong polygon -- see the ERAPs handoff, item 4.)
# boundary_sf is transformed to layer_sf's (projected) CRS, not the other way
# round: a geographic boundary would otherwise switch sf to its spherical
# engine, which rejects small geometry quirks in the national layers.
overlap_areas <- function(boundary_sf, layer_sf) {
  boundary_sf <- sf::st_transform(boundary_sf, sf::st_crs(layer_sf))
  overlap_sf <- suppressWarnings(sf::st_intersection(layer_sf, boundary_sf))
  overlap_sf$overlap_ha <- as.numeric(sf::st_area(overlap_sf)) / 10000
  boundary_ha <- sum(as.numeric(sf::st_area(boundary_sf))) / 10000
  overlap_sf <- overlap_sf[overlap_sf$overlap_ha / boundary_ha > 0.001, ]
  overlap_df <- sf::st_drop_geometry(overlap_sf)
  overlap_df[order(overlap_df$overlap_ha, decreasing = TRUE), ]
}

# The ERAP landscape(s) the project is compared against, as landscape_id
# values in the ERAPs table at erap_path.
#
#   ecoregion:          the ecoregion most of the project falls in, looked up
#                       in the full terrestrial ecoregion layer -- so a project
#                       mostly in an Arctic ecoregion (which has no ERAP) stops
#                       with a clear message instead of silently picking the
#                       neighbouring ERAP ecoregion. force_ecoregion (ECOREGION_ID
#                       numbers) overrides the lookup and can combine several.
#   priority_landscape: the priority landscape most of the project falls in.
#                       force_priority_landscape (one name) overrides the lookup.
#                       Never combined: priority landscapes can overlap.
get_landscape_ids <- function(project_path, landscape_type, erap_path, ecoregion_lookup_path,
                              force_ecoregion = NULL, force_priority_landscape = NULL) {
  print("Getting landscape id")
  erap_df <- read_feature(erap_path) |> sf::st_drop_geometry()

  if (landscape_type == "ecoregion") {
    if (length(force_ecoregion) > 0) {
      ids <- as.integer(force_ecoregion)
    } else {
      project_sf <- read_feature(project_path)
      overlap <- overlap_areas(project_sf, read_feature(ecoregion_lookup_path))
      if (nrow(overlap) == 0) stop("The project doesn't overlap any terrestrial ecoregion.")
      ids <- overlap$ECOREGION_ID[1]
    }
    missing <- setdiff(ids, erap_df$ECOREGION_ID)
    if (length(missing) > 0)
      stop("No ERAP exists for ecoregion ", paste(missing, collapse = ", "),
           " (e.g. Arctic ecoregions). Set force_ecoregion to a different ecoregion, ",
           "or use a custom landscape instead.")
    return(erap_df$landscape_id[match(ids, erap_df$ECOREGION_ID)])
  }

  # priority_landscape
  if (length(force_priority_landscape) > 1)
    stop("force_priority_landscape takes one priority landscape name only; priority landscapes are never combined.")
  if (length(force_priority_landscape) == 1 && nzchar(force_priority_landscape)) {
    if (!force_priority_landscape %in% erap_df$landscape_id)
      stop('No priority landscape called "', force_priority_landscape, '". Options: ',
           paste(sort(erap_df$landscape_id), collapse = "; "))
    return(force_priority_landscape)
  }
  overlap <- overlap_areas(read_feature(project_path), read_feature(erap_path))
  if (nrow(overlap) == 0)
    stop('The project isn\'t in any priority landscape. Use landscape_type = "ecoregion", ',
         "or a custom landscape, instead.")
  overlap$landscape_id[1]
}

# Every ecoregion the boundary overlaps, with its ecozone, in ECOREGION_ID
# order -- for the profile header, which always describes the project itself,
# whatever landscape it's compared against. Uses the full terrestrial
# ecoregion layer, so Arctic ecoregions (no ERAP) are still named.
get_overlapping_ecoregions <- function(boundary_sf, ecoregion_lookup_path) {
  cols <- c("ECOREGION_ID", "ECOREGION_NAME_EN", "ECOREGION_NAME_FR",
            "ECOZONE_ID", "ECOZONE_NAME_EN", "ECOZONE_NAME_FR")
  overlap_df <- overlap_areas(boundary_sf, read_feature(ecoregion_lookup_path))
  overlap_df <- unique(overlap_df[cols])
  overlap_df[order(overlap_df$ECOREGION_ID), ]
}
