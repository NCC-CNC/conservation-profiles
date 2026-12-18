# Landscape percentages, calculated exactly as ERAPs calculates them
# (erap-deer-code R/03-06), from raw areas (ha) and lengths (km). Used for both
# a custom landscape (fct_build_custom_erap_row.R) and several ERAP ecoregions
# combined into one landscape (combine_erap_rows() in 05), so every landscape
# in a profile is calculated the same way as an ERAP report card.

area_habitats   <- c("forest", "grassland", "wetland", "lakes", "peatlands")
linear_habitats <- c("rivers", "coastline")
pressures       <- c("forestry", "agriculture", "transport_high", "transport_low", "energy", "builtup")

# part as a % of whole, rounded to 2 decimal places like the ERAPs table (#23);
# 0 when whole is 0
pct <- function(part, whole) if (whole > 0) round(part / whole * 100, 2) else 0

# Adds every percentage column to a one-row data.frame that holds these raw columns:
#   landscape_ha, protected_ha, wtw_area_ha
#   <pressure>_ha                                   for each of `pressures`
#   intact_ha, modified_ha, protected_intact_ha, protected_modified_ha
#   <habitat>_ha, <habitat>_protected_ha, <habitat>_wtw_ha   for each of `area_habitats`
#   <habitat>_km, <habitat>_protected_km, <habitat>_wtw_km   for each of `linear_habitats`
derive_erap_percentages <- function(out) {
  L <- out$landscape_ha

  # protected (land) and WTW as % of the whole landscape (ERAPs #18)
  out$protected_pcnt <- pct(out$protected_ha, L)
  out$wtw_percent    <- pct(out$wtw_area_ha,  L)

  # pressures: % of landscape
  for (p in pressures) out[[paste0(p, "_pcnt")]] <- pct(out[[paste0(p, "_ha")]], L)

  # intactness (ERAPs #29, #41): % of intact + modified area, not landscape_ha
  # -- the pressure rasters don't always cover the polygon exactly, and this
  # keeps intact + modified = 100%. The unprotected values come from the
  # rounded percentages, as in ERAPs, so protected + unprotected = total
  # exactly in the profile's table.
  denom <- out$intact_ha + out$modified_ha
  out$intact_pcnt               <- pct(out$intact_ha,             denom)
  out$modified_pcnt             <- pct(out$modified_ha,           denom)
  out$protected_intact_pcnt     <- pct(out$protected_intact_ha,   denom)
  out$protected_modified_pcnt   <- pct(out$protected_modified_ha, denom)
  out$unprotected_intact_pcnt   <- round(out$intact_pcnt   - out$protected_intact_pcnt,   2)
  out$unprotected_modified_pcnt <- round(out$modified_pcnt - out$protected_modified_pcnt, 2)

  # area habitats: cover = % of landscape; protected/WTW = % of the habitat.
  # Protected/WTW are 0 when cover rounds to 0 (erap-deer-code#7), so a trace
  # of habitat doesn't show e.g. "100% protected".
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
