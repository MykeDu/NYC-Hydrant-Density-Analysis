-- =============================================================================
-- NYC Hydrant Density Analysis. analysis.sql
--
-- Five progressive PostGIS queries that build up to a normalized density
-- analysis and a 100-meter coverage analysis.
--
-- Assumes:
--   - Database "nyc" with PostGIS extension enabled
--   - Tables loaded:
--       nyc_neighborhoods (polygon, EPSG:4326, geom column called "geom",
--                          attributes including "neighborhood" and "borough")
--       nyc_hydrants      (point,   EPSG:4326, geom column called "geom",
--                          attributes including "hydrant_id")
--   - Spatial indexes on both geom columns (CREATE INDEX ... USING GIST (geom))
--
-- Run all queries:
--   psql -h localhost -U gisuser -d nyc -f analysis.sql
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Query 1: Filter
--
-- Goal: Sanity check that the data loaded. Pull all neighborhoods in Manhattan.
-- Expected output: ~37 rows (Manhattan neighborhoods).
-- -----------------------------------------------------------------------------

SELECT ntaname, boroname
FROM nyc_neighborhoods
WHERE boroname = 'Manhattan'
ORDER BY ntaname;

-- -----------------------------------------------------------------------------
-- Query 2: Spatial join
--
-- Goal: Match each hydrant to the neighborhood that contains it, using
-- ST_Contains.
-- Expected output: one row per hydrant (~109,725) with the neighborhood name.
-- -----------------------------------------------------------------------------

SELECT h.gid, n.ntaname, COUNT(h.gid) AS hydrant_count
FROM nyc_hydrants h 
LEFT JOIN nyc_neighborhoods n
    ON ST_Contains(n.wkb_geometry, h.wkb_geometry)
WHERE n.ntatype = '0'
group by h.gid, n.ntaname

-- result: 108121 rows

-- -----------------------------------------------------------------------------
-- Query 3: Aggregate
--
-- Goal: Count hydrants per neighborhood.
-- Expected output: 262 rows (one per neighborhood) with a hydrant_count.
-- [TODO] Take Query 2 and wrap it in a GROUP BY. Use COUNT(h.*) to count
-- hydrants per neighborhood. ORDER BY hydrant_count DESC.
-- -----------------------------------------------------------------------------

SELECT
    n.ntaname,
    n.boroname,
    COUNT(h.gid) AS hydrant_count
FROM nyc_neighborhoods n
LEFT JOIN nyc_hydrants h
    ON ST_Contains(n.wkb_geometry, h.wkb_geometry)
WHERE n.ntatype = '0'
GROUP BY n.ntaname, n.boroname
ORDER BY hydrant_count DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Query 4: Normalize (this is your headline result)
--
-- Goal: Compute density per square kilometer. Reproject to EPSG:2263
-- (NY State Plane Long Island, feet) before computing area, then convert
-- square feet to square kilometers.
-- Expected output: 262 rows with hydrant_count, area_km2, density_per_km2.
-- [TODO] Extend Query 3 with:
--   - ST_Area(ST_Transform(n.geom, 2263)) / 10763910.42  AS area_km2
--     (10,763,910.42 square feet = 1 square kilometer)
--   - hydrant_count / area_km2  AS density_per_km2
-- ORDER BY density_per_km2 DESC.
-- -----------------------------------------------------------------------------

SELECT
    n.gid,
    n.ntaname,
    n.boroname,
    COUNT(h.gid) AS hydrant_count,
	n.wkb_geometry as shape,
    ROUND(
        (ST_Area(n.wkb_geometry::geography) / 1000000)::numeric,
        2
    ) AS area_km2,
    ROUND(
        COUNT(h.gid) / (ST_Area(ST_Transform(n.wkb_geometry, 2263)) / 1000000)::numeric,
        1
    ) AS hydrants_per_km2
FROM nyc_neighborhoods n
LEFT JOIN nyc_hydrants h
    ON ST_Contains(n.wkb_geometry, h.wkb_geometry)
WHERE n.ntatype = '0'
GROUP BY n.ntaname, n.boroname, n.gid, n.wkb_geometry
HAVING COUNT(h.gid) > 0
ORDER BY hydrants_per_km2 DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Query 5: Buffer + Union + Intersection (coverage analysis)
--
-- Goal: For each neighborhood, what percent of its area is within 100 meters
-- of a hydrant? This is the deeper finding.
-- Expected output: 262 rows with neighborhood, area_km2, covered_pct.
-- [TODO] Build this in two CTEs:
--   1. hydrant_coverage: ST_Union(ST_Buffer(ST_Transform(geom, 2263), 100))
--      across ALL hydrants. (One big multipolygon of 100m buffers.)
--   2. The main SELECT: for each neighborhood, compute
--        ST_Area(ST_Intersection(ST_Transform(n.geom, 2263), hc.coverage_geom))
--        divided by ST_Area(ST_Transform(n.geom, 2263))
--      to get the percent of each neighborhood within 100m of a hydrant.
-- ORDER BY covered_pct DESC.
-- -----------------------------------------------------------------------------

WITH hydrant_coverage AS (
    SELECT
        ST_Union(
            ST_Buffer(
                ST_Transform(wkb_geometry, 2263),
                100 / 0.3048   -- 100 meters -> feet, since 2263 is US survey feet
            )
        ) AS coverage_geom
    FROM nyc_hydrants
)
SELECT
    n.ntaname,
    n.boroname,
    ROUND(
        (ST_Area(n.wkb_geometry::geography) / 1000000)::numeric,
        2
    ) AS area_km2,
    ROUND(
        (
            (
                ST_Area(
                    ST_Intersection(
                        ST_MakeValid(ST_Transform(n.wkb_geometry, 2263)),
                        hc.coverage_geom
                    )
                )
                / NULLIF(ST_Area(ST_Transform(n.wkb_geometry, 2263)), 0)
            ) * 100
        )::numeric,
        1
    ) AS covered_pct
FROM nyc_neighborhoods n
CROSS JOIN hydrant_coverage hc
ORDER BY covered_pct DESC;


-- =============================================================================
-- Notes for your README
--
-- - Query 1 is your sanity check. Don't skip it.
-- - Query 4 is your headline. Identify the top 5 and bottom 5 neighborhoods.
-- - Query 5 is the deeper insight. Look at the median covered_pct. That number
--   is your case-study finding. >> 95.2
-- =============================================================================
