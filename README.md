# NYC-Hydrant-Density-Analysis

## The question

Where is hydrant coverage densest in NYC, and which neighborhoods
are underserved relative to their area?

## The data

- **NYC Neighborhoods:** 262 polygons (Source: NYC Open Data)
- **NYC Fire Hydrants:** 109,725 points (Source: NYC Open Data)
- License: NYC Open Data Terms of Use
- All data in EPSG:4326

## Methodology

Built the same analysis twice:

- **SQL (PostGIS):** five progressive queries in `analysis.sql`, going
  from simple filter to spatial join to area-normalized density to
  100m-buffer coverage analysis.
- **Python (GeoPandas):** equivalent pipeline in `analysis.ipynb`,
  with a static choropleth and interactive `.explore()` map. Final
  output exported to GeoParquet.

Both pipelines produce the same density values to within rounding.
The Python version is the one that produces the visualization; the SQL
version is the one that runs against a database at scale.

## SQL Queries

-- -----------------------------------------------------------------------------
-- Query 1: Filter
--
-- Goal: Sanity check that the data loaded. Pull all neighborhoods in Manhattan.
-- Expected output: ~37 rows (Manhattan neighborhoods).
-- -----------------------------------------------------------------------------
```

SELECT neighborhood, borough
FROM nyc_neighborhoods
WHERE borough = 'Manhattan'
ORDER BY neighborhood;

```

-- ----------------------------------------------------------------------------------
-- Query 2: Spatial join
--
-- Goal: Match each hydrant to the neighborhood that contains it, using ST_Contains.
-- Expected output: one row per hydrant (~109,725) with the neighborhood name.
-- ----------------------------------------------------------------------------------

```
SELECT n.ntaname, n.boroname, h.gid AS hydrant_id
FROM nyc_neighborhoods n
JOIN nyc_hydrants h
  ON ST_Contains(n.wkb_geometry, h.wkb_geometry)

```

-- ============================================================================
-- QUERY 3 — AGGREGATE
-- Count hydrants per neighborhood. LEFT JOIN (not JOIN) so neighborhoods
-- with zero hydrants still appear in the result with a count of 0, rather
-- than disappearing silently.
-- ============================================================================
```
SELECT n.ntaname, n.boroname,
       COUNT(h.gid) AS hydrant_count
FROM nyc_neighborhoods n
LEFT JOIN nyc_hydrants h
  ON ST_Contains(n.wkb_geometry, h.wkb_geometry)
WHERE n.ntatype = '0'          -- '0' = residential neighborhood, excludes parks/airports/etc.
GROUP BY n.ntaname, n.boroname
ORDER BY hydrant_count DESC;
-- Expected: ~195 residential neighborhoods, sorted by raw hydrant count

```

-- ============================================================================
-- QUERY 4 — NORMALIZE (headline result)
-- Raw counts are misleading — a large, sparse neighborhood and a small,
-- dense one can have the same count but very different real coverage.
-- Cast to ::geography for an accurate area in square metres without a
-- separate ST_Transform step, then convert to km² and compute density.
--
-- ROUND() requires ::numeric — PostGIS math functions return double
-- precision by default, which ROUND() will reject without the cast.
-- ============================================================================
```
SELECT n.ntaname, n.boroname,
       COUNT(h.gid) AS hydrant_count,
       ROUND((ST_Area(n.wkb_geometry::geography) / 1000000)::numeric, 2)
         AS area_km2,
       ROUND(
         (COUNT(h.gid)::numeric /
          (ST_Area(n.wkb_geometry::geography) / 1000000))::numeric, 1
       ) AS hydrants_per_km2
FROM nyc_neighborhoods n
LEFT JOIN nyc_hydrants h
  ON ST_Contains(n.wkb_geometry, h.wkb_geometry)
WHERE n.ntatype = '0'
GROUP BY n.ntaname, n.boroname, n.wkb_geometry
ORDER BY hydrants_per_km2 DESC;
-- This is the headline result — save top 5 / bottom 5 for the README
```

## Findings

### Top 5 neighborhoods by hydrant density (per km²):
                ntaname	                                    boroname	    hydrant_count	   area_km2	 hydrants_per_km2
  1. Gramercy	                                            Manhattan	        269	            0.7	        384.7
  2. SoHo-Little Italy-Hudson Square	                    Manhattan	        432	            1.2	        360.0
  3. Tribeca-Civic Center	                                Manhattan	        433	            1.26	      343.2
  4. West Village	                                        Manhattan	        447	            1.34	      333.7
  5. Financial District-Battery Park City	                Manhattan	        570	            1.79	      319.1

### Bottom 5 neighborhoods (least coverage):
                  ntaname	                                  boroname	    hydrant_count	   area_km2	 hydrants_per_km2
  1. Mariner's Harbor-Arlington-Graniteville	             Staten Island	    683	            8.3	      82.2
  2. Todt Hill-Emerson Hill-Lighthouse Hill-Manor Heights	 Staten Island	    1282	          17.31	    74.1
  3. Co-op City	                                          	Bronx	            181	            2.7	      67.1
  4. Tottenville-Charleston	                              	Staten Island	    745	            11.78	    63.3
  5. New Springville-Willowbrook-Bulls Head-Travis	      	Staten Island	    1111	          19.45	    57.1

- Median neighborhood has X.X hydrants per km².
- Y% of every neighborhood is within 100m of a hydrant.

[Screenshot of the choropleth here]
![Chloropleth Image](images/density_choropleth.png)

## How to run it

Requires Docker (for PostGIS) and Python 3.11+ with GeoPandas.

\`\`\`bash
git clone https://github.com/MykeDu/NYC-Hydrant-Density-Analysis.git
cd nyc-hydrant-analysis

# Start the PostGIS template from R2.4
docker compose -f docker/postgis/docker-compose.yml up -d

# Load the data, run the SQL pipeline, then the notebook
make load
psql -h localhost -U gisuser -d nyc -f analysis.sql
jupyter lab analysis.ipynb
\`\`\`

## What I learned

It's not about SQL vs Python. One is not better than the other.  

The SQL is where the data logic lives.  It's a query Language that you ask direct questions and you get a direct answer back. The power of SQL is you can ask many different questions or you can add really complex logic into one query and make it very efficient.  The other big advantage is that it's portable across many different tools.


Python becomes the thing that executes the process.  It allows you to load data, transform it, visualize it, export it.  It can do a lot of different things.  It's an orchestration language.

Use SQL when you need to retrieve, filter, or aggregate structured data already stored in a relational database, especially for quick, set-based operations like joins and aggregations. Use Python when you need to clean, transform, analyze, visualize, or model data after it's been extracted from a database.


## Stack

- PostGIS 16-3.4 (via Docker)
- GeoPandas + SQLAlchemy + matplotlib
- Jupyter Lab
- GeoParquet