# BrightMaps — Complete Backend Logic Overhaul & Full-Stack Frontend Integration Prompt
### For use with: `claude-opus-4-5` · Stack: Python/FastAPI backend + Swift/SwiftUI/MapKit iOS frontend

---

## YOUR ROLE & MISSION

You are the principal engineer on BrightMaps — a pedestrian navigation app that routes people through the shadiest, safest, quietest, and most comfortable paths in any city. You are tasked with a ground-up overhaul of the backend data pipeline, scoring engine, and routing system, AND with ensuring every single piece of that data richness is surfaced beautifully and meaningfully throughout the entire iOS frontend. Nothing computed on the backend is allowed to stay hidden. If BrightMaps calculates it, the user sees it, feels it, or benefits from it — somewhere in the app experience.

This is not a feature sprint. This is the definitive version — the one that makes BrightMaps technically superior to every other pedestrian navigation app in existence, because no other app combines real-time solar shadow geometry, live environmental data, pedestrian safety scoring, and comfort routing into a single, unified routing graph. Build it as if this is the system that ships.

Work section by section, in order. For each section, produce complete, production-ready code — not pseudocode, not stubs, not "you would implement this by..." Every function, every endpoint, every SwiftUI view must be fully implemented. State any assumptions you make, and flag anything that requires a third-party API key or external service.

---

## SECTION 1 — THE BRIGHTMAPS COMPOSITE SCORE MODEL

Before writing a single line of code, define and document the BrightMaps Composite Pedestrian Comfort Score (CPCS) — the unified numerical model that every routing decision is built upon. This score is what makes BrightMaps different from Google Maps and Apple Maps.

### 1.1 — Score Architecture

Each walkable segment (edge) in the routing graph carries a `CompositeScore` object. Design this data model fully:

```python
@dataclass
class SegmentCompositeScore:
    segment_id: str
    computed_at: datetime
    
    # Raw layer scores (0.0 = worst, 1.0 = best for pedestrians)
    shade_score: float          # 1.0 = fully shaded, 0.0 = full sun
    safety_score: float         # 1.0 = very safe, 0.0 = high risk
    noise_score: float          # 1.0 = quiet, 0.0 = extremely loud
    air_quality_score: float    # 1.0 = clean air, 0.0 = hazardous
    green_score: float          # 1.0 = tree-lined/parks, 0.0 = bare concrete
    infrastructure_score: float # 1.0 = wide sidewalk/crosswalks, 0.0 = no infrastructure
    crowd_score: float          # 1.0 = low crowding, 0.0 = extremely crowded
    
    # Confidence and freshness
    shade_confidence: float     # How accurate is the shadow calc (0.0-1.0)
    data_freshness_minutes: int # Age of the oldest data layer used
    
    # Computed composite
    composite_score: float      # Weighted blend of all layers
    composite_label: str        # "Bright", "Decent", "Rough", "Harsh"
    
    # Human-readable summaries per layer
    shade_label: str            # "Fully Shaded", "Mostly Shaded", "Partial Sun", "Full Sun"
    safety_label: str
    noise_label: str
    air_quality_label: str
```

Define the weighting formula. The default weights must be user-adjustable (stored per user profile). Default weights for a hot sunny day vs. a cool overcast day should be different — implement time-of-day and weather-conditional weight adjustment.

Default weight sets:
- **Hot/Sunny** (temp > 85°F, clear sky): shade=0.40, safety=0.25, noise=0.10, air_quality=0.10, green=0.05, infrastructure=0.05, crowd=0.05
- **Cool/Overcast** (temp < 70°F or cloudy): shade=0.10, safety=0.35, noise=0.20, air_quality=0.15, green=0.10, infrastructure=0.05, crowd=0.05
- **User Custom**: fully user-defined sliders stored in their profile

---

## SECTION 2 — THE SHADE ENGINE (Core Differentiator)

This is BrightMaps' #1 competitive advantage. The shade calculation must be real-time, astronomically accurate, and geometrically correct. No static satellite image lookups — the shadow positions must shift as the sun moves across the sky.

### 2.1 — Solar Position Calculator

Implement a pure Python solar position calculator using the NREL Solar Position Algorithm (SPA). Do NOT use a black-box library — implement it directly so it can be called with sub-second latency for any lat/lng/datetime combination:

```python
class SolarPositionCalculator:
    """
    Implements NREL Solar Position Algorithm (SPA) for precise sun positioning.
    Accuracy: azimuth/elevation within 0.0003° for dates between 2000-2050.
    """
    
    def calculate(
        self, 
        lat: float, 
        lng: float, 
        dt: datetime,
        elevation_m: float = 0.0
    ) -> SolarPosition:
        """
        Returns:
            SolarPosition with:
            - azimuth: degrees clockwise from north (0-360)
            - elevation: degrees above horizon (-90 to +90)
            - zenith: degrees from vertical (0-180)
            - is_daylight: bool
            - sun_intensity: 0.0-1.0 (accounts for atmosphere at low angles)
        """
        # Implement full NREL SPA here.
        # Key steps:
        # 1. Julian Day calculation from UTC datetime
        # 2. Earth heliocentric longitude/latitude/radius vector
        # 3. Geocentric longitude and latitude
        # 4. Nutation and aberration corrections
        # 5. Apparent sun longitude
        # 6. Greenwhich mean sidereal time
        # 7. Local hour angle
        # 8. Topocentric sun position
        # 9. Topocentric azimuth and elevation
        # 10. Atmospheric refraction correction for elevations near horizon
```

### 2.2 — Shadow Geometry Engine

Given building footprint polygons (from OpenStreetMap) and tree canopy points (from Urban Tree Canopy data or OSM), compute the actual shadow cast by each object onto the street surface:

```python
class ShadowGeometryEngine:
    """
    Given a solar position and a set of obstructions (buildings, trees),
    computes which portions of each walkable segment are in shadow.
    """
    
    def compute_segment_shade(
        self,
        segment: WalkableSegment,          # LineString geometry
        solar_position: SolarPosition,
        buildings: list[BuildingFootprint], # Polygon geometries with height_m attribute
        trees: list[TreeCanopy],            # Point geometries with height_m and radius_m
        dt: datetime
    ) -> SegmentShadeResult:
        """
        Algorithm:
        1. Project shadow polygons for each building using solar azimuth + elevation:
           shadow_length = building_height / tan(solar_elevation_radians)
           shadow_direction = (solar_azimuth + 180) % 360  # opposite the sun
           
        2. For each building polygon vertex, trace a ray in the shadow direction
           for shadow_length meters to create shadow polygon.
           
        3. For trees: approximate as circle at ground level with radius:
           tree_shadow_radius = tree_canopy_radius + (tree_height / tan(solar_elevation_radians))
           
        4. Union all shadow polygons into a single shadow coverage geometry.
        
        5. Intersect shadow geometry with the walkable segment LineString.
        
        6. Return:
           - shaded_fraction: 0.0-1.0 (what % of this segment is in shadow right now)
           - shade_source: "building" | "tree" | "both" | "none"
           - shadow_polygons: list of shadow geometries for map rendering
           - shade_at_times: dict of {hour: shaded_fraction} for rest of day
        """
```

### 2.3 — Building Height Data Pipeline

OSM `building:height` tags are incomplete. Implement a height resolution pipeline:

```python
class BuildingHeightResolver:
    """
    Resolves building heights using a cascade of data sources:
    1. OSM building:height tag (most accurate, when present)
    2. OSM building:levels * 3.5m (common approximation)
    3. Microsoft Building Footprints dataset (US cities, includes height estimates)
    4. Google Solar API building heights (where available via API)
    5. Statistical fallback: average height for building type in that city
    """
    
    async def resolve_heights_for_bbox(
        self, 
        bbox: BoundingBox,
        city: str
    ) -> list[BuildingFootprint]:
        # Implement full cascade resolution
        # Cache resolved heights in PostgreSQL with PostGIS for fast spatial queries
        # Refresh cache if data is > 30 days old
```

### 2.4 — Time-Aware Shade Forecasting

For route planning (not just current navigation), compute shade coverage across the entire day:

```python
async def compute_daily_shade_forecast(
    segment_id: str,
    date: date,
    lat: float,
    lng: float
) -> DailyShadeForecast:
    """
    For every 15-minute interval from sunrise to sunset:
    - Compute solar position
    - Compute shadow geometry
    - Record shaded_fraction for that time slot
    
    Returns a time-series that the frontend can use to show:
    "This route will be 80% shaded until 2pm, then 40% shaded"
    """
```

---

## SECTION 3 — THE SAFETY SCORING ENGINE

Pedestrian safety is multidimensional. Implement all components.

### 3.1 — Infrastructure Safety (Static, Updated Weekly)

Pull from OpenStreetMap and enrich with city open data:

```python
class InfrastructureSafetyScorer:
    """
    Scores a walkable segment based on physical infrastructure.
    
    Data sources:
    - OSM: sidewalk tags, crossing tags, surface quality, lighting tags
    - City open data portals: sidewalk condition surveys (many US cities publish these)
    - Google Street View API (if budget allows): verify infrastructure with imagery
    """
    
    def score_segment(self, segment: WalkableSegment) -> InfrastructureScore:
        factors = {
            "has_sidewalk": self._check_sidewalk(segment),           # +0.3
            "sidewalk_width": self._score_width(segment),            # 0.0-0.15
            "surface_quality": self._score_surface(segment),         # 0.0-0.15
            "has_crosswalk": self._check_crosswalk(segment),         # +0.1 at intersections
            "has_traffic_signal": self._check_signal(segment),       # +0.1 at crossings
            "has_curb_ramp": self._check_curb_ramp(segment),         # +0.05
            "has_lighting": self._check_lighting(segment),           # +0.1 (night weight)
            "speed_limit": self._score_adjacent_speed(segment),      # -0 to -0.2
            "lane_count": self._score_adjacent_lanes(segment),       # -0 to -0.15
            "is_pedestrian_only": segment.is_pedestrian_only,        # +0.2 bonus
        }
        return InfrastructureScore(
            raw_score=self._weighted_sum(factors),
            factors=factors,
            dominant_risk=self._identify_dominant_risk(factors)
        )
```

### 3.2 — Crime and Incident Safety (Dynamic, Updated Hourly)

Pull from city open data crime APIs. Implement for all cities with open crime data:

```python
class CrimeSafetyScorer:
    """
    Uses city open data crime incident APIs to compute pedestrian-relevant
    crime density per walkable segment.
    
    IMPORTANT: Only use publicly available city-published crime data.
    Scores reflect historical density, not predictions about individuals.
    Only use incident categories relevant to pedestrian safety:
    - Robbery/mugging
    - Assault
    - Vehicle-pedestrian incidents
    - Hit and run
    DO NOT use: burglary, property crime, domestic incidents, drug arrests.
    These do not affect pedestrian safety and introduce bias.
    
    Supported city data sources:
    - Chicago: data.cityofchicago.org (crimes endpoint)
    - NYC: data.cityofnewyork.us (NYPD complaint data)
    - LA: data.lacity.org (crime data)
    - Atlanta: atlantapd.org open data
    - San Francisco: data.sfgov.org
    - Generic fallback: SpotCrime API or CrimeAPI.io
    
    Scoring approach:
    - Use kernel density estimation (KDE) on incident coordinates
    - Weight by recency: incidents in last 30 days > last 90 days > last year
    - Weight by time of day: incidents that occurred at the current hour of day
    - Normalize to 0.0-1.0 scale per city (not globally, since crime rates vary)
    
    BIAS MITIGATION:
    - Do not reduce scores for neighborhoods based on demographics
    - Do not penalize areas without crime data as "unknown = dangerous"
    - Cap the score floor at 0.3 so no segment is marked "unsafe" from data alone
    - Always show confidence interval alongside score
    """
    
    async def score_segment(
        self,
        segment: WalkableSegment,
        current_time: datetime,
        city: str
    ) -> CrimeScore:
        # Fetch incidents within 200m of segment from city API
        # Apply KDE with 150m bandwidth
        # Apply time-of-day weighting
        # Return normalized score + confidence interval
```

### 3.3 — Traffic Danger Scoring (Real-time)

```python
class TrafficDangerScorer:
    """
    Scores pedestrian danger from adjacent vehicle traffic.
    
    Data sources:
    - HERE Traffic API or TomTom Traffic API: real-time traffic flow speed and density
    - OSM: road type, speed limit, lane count, median presence
    - NHTSA pedestrian fatality data: which road types have highest crash rates
    
    The single strongest predictor of pedestrian fatality is:
    vehicle speed × lane count × absence of physical separation.
    
    Score algorithm:
    - Start at 1.0 (safest)
    - Deduct for adjacent road speed limit: 25mph→-0.05, 35mph→-0.15, 45mph→-0.30, 55mph+→-0.50
    - Deduct for lane count: 2lanes→0, 4lanes→-0.10, 6lanes→-0.20
    - Deduct if no physical barrier (median, fence, planters): -0.10
    - Deduct if real-time traffic is heavy (flow_ratio < 0.6): -0.05
    - Add back if pedestrian-only path: +0.40
    - Add back if protected intersection (HAWK signal, raised crossing): +0.15
    """
```

### 3.4 — Lighting Score (Time-Conditional)

```python
class LightingScorer:
    """
    At night, lighting weight in the composite score should increase dramatically.
    
    Data sources:
    - OSM: lit=yes/no/automatic tags
    - City streetlight open data (NYC, Chicago, SF, etc. publish streetlight locations)
    - Sentinel-2 nighttime light satellite data for cities without open data
    
    Key behavior: lighting_weight = 0.05 during daylight,
    increases to 0.30 between sunset and midnight,
    0.15 from midnight to sunrise (less foot traffic, different risk profile)
    """
```

---

## SECTION 4 — THE NOISE SCORING ENGINE

### 4.1 — Static Noise Map (Baseline)

```python
class StaticNoiseMapper:
    """
    Builds a baseline noise map from OSM road classification data.
    
    Based on EU Environmental Noise Directive research correlating
    road type with typical dB levels:
    - Motorway/trunk: ~75 dB at sidewalk
    - Primary road: ~68 dB
    - Secondary road: ~63 dB  
    - Tertiary road: ~58 dB
    - Residential street: ~52 dB
    - Living street: ~46 dB
    - Pedestrian path: ~38 dB (ambient only)
    - Park path: ~35 dB
    
    Apply distance attenuation: dB drops ~6dB per doubling of distance.
    For segments more than 20m from any road, use ambient floor.
    
    Also incorporate:
    - Construction sites (OSM landuse=construction): +15dB penalty
    - Airports: proximity-weighted flight path noise using FAA data (US)
    - Rail lines (OSM railway=*): proximity-weighted train noise
    - Stadiums/event venues: add peak noise during event hours
    """
    
    def score_segment(self, segment: WalkableSegment) -> NoiseScore:
        # Returns: estimated_db, noise_score (0-1), noise_label, noise_sources
```

### 4.2 — Dynamic Noise Adjustment (Real-time)

```python
class DynamicNoiseAdjuster:
    """
    Adjusts the static baseline using real-time data signals.
    
    Data sources:
    1. Traffic flow APIs: heavier traffic = louder roads
       - Scale factor: flow_ratio 1.0→no change, 0.5→+3dB, 0.1→+8dB
    
    2. Event APIs (Ticketmaster, SeatGeek, or city event calendars):
       - Detect if a major event is happening near the route right now
       - Stadiums, concert venues, festival grounds
       - Add noise penalty for pre/during/post-event windows
    
    3. Time-of-day adjustment:
       - 7am-9am rush: roads +5dB over baseline
       - 9am-4pm: baseline
       - 4pm-7pm rush: roads +6dB over baseline
       - 7pm-10pm: baseline
       - 10pm-7am: roads -8dB from baseline (lower traffic volume)
    
    4. Weather adjustment:
       - Rain: +2dB (road noise amplified)
       - Wind > 20mph: +3dB (ambient noise floor rises)
       - Snow: -4dB (snow absorbs sound)
    """
```

---

## SECTION 5 — AIR QUALITY ENGINE

### 5.1 — Real-Time AQI Fetcher

```python
class AirQualityEngine:
    """
    Fetches real-time air quality using OpenAQ v3 API (v1/v2 retired Jan 2025).
    Falls back to WAQI (World Air Quality Index) API for broader coverage.
    
    Relevant pollutants for pedestrian health (outdoor exercise):
    - PM2.5: fine particulate (most dangerous during exertion)
    - PM10: coarse particulate  
    - O3 (ozone): peaks in afternoon heat, especially dangerous during exercise
    - NO2: nitrogen dioxide, concentrated near heavy traffic
    - CO: carbon monoxide, near heavy traffic
    
    Pedestrian-specific note: during physical activity, respiration rate
    increases 4-8x, meaning pollutant intake multiplies accordingly.
    An AQI of 80 at rest becomes effectively 320 during brisk walking.
    Reflect this in the health risk label shown to users.
    """
    
    async def get_segment_aqi(
        self,
        segment: WalkableSegment,
        current_time: datetime
    ) -> AirQualityReading:
        """
        1. Fetch nearest monitoring stations within 5km via OpenAQ v3 API:
           GET https://api.openaq.org/v3/locations?
               coordinates={lat},{lng}&radius=5000&parameters_ids=2,1,10,7,8
           (parameter IDs: PM2.5=2, PM10=1, O3=10, NO2=7, CO=8)
        
        2. Interpolate from multiple stations using inverse distance weighting (IDW):
           value_at_point = sum(value_i / dist_i^2) / sum(1 / dist_i^2)
        
        3. Apply traffic proximity adjustment for NO2 and CO:
           If segment is within 30m of a primary road, multiply NO2 by 1.4
           Based on EPA near-road air quality research.
        
        4. Apply time-of-day ozone adjustment:
           O3 peaks around 2-4pm in urban areas. Apply diurnal curve.
        
        5. Compute pedestrian-specific health risk score:
           base_aqi = calculate_aqi_from_pm25(pm25_ugm3)
           walking_effective_aqi = base_aqi * 2.5  # respiration multiplier
           return AQI labels adjusted for active pedestrian
        """
```

---

## SECTION 6 — GREEN & CANOPY SCORE

```python
class GreenSpaceScorer:
    """
    Scores a route for vegetation coverage, park access, and biophilic quality.
    
    Why it matters: tree canopy provides shade (captured separately in shade score),
    but green space also provides psychological restoration, noise buffering,
    and PM reduction (trees filter particulates). These are captured here.
    
    Data sources:
    - OSM: natural=tree (individual street trees), landuse=forest/park/grass,
           leisure=park/garden/nature_reserve, natural=wood
    - NLCD (National Land Cover Database) tree canopy percentage rasters (US)
    - i-Tree Canopy data where available
    - Urban Tree Canopy open datasets (many US cities publish these)
    
    Score components:
    - street_tree_density: trees per 100m of segment
    - park_proximity: distance to nearest park boundary (closer = better)
    - canopy_coverage_percent: from NLCD raster at segment location
    - green_continuity: length of uninterrupted green corridor accessible
    
    Output: green_score (0-1) + green_label + canopy_percent + nearest_park_name
    """
```

---

## SECTION 7 — THE ROUTING ENGINE

### 7.1 — Weighted Graph Construction

The routing graph is the heart of BrightMaps. Build it as a weighted directed graph where every edge weight is derived from the Composite Pedestrian Comfort Score.

```python
class BrightMapsRoutingGraph:
    """
    Wraps a GraphHopper instance (or NetworkX for flexibility mode) 
    with custom edge weights derived from the CPCS.
    
    Graph structure:
    - Nodes: OSM intersections and pedestrian-accessible points
    - Edges: walkable segments (sidewalks, paths, pedestrian streets)
    - Edge weight: composite routing cost (not distance)
    
    Routing cost formula for each edge:
        cost = base_distance_m * discomfort_multiplier
        
        discomfort_multiplier = 1.0 + (1.0 - composite_score) * max_penalty
        
        Where:
        - composite_score: 0.0-1.0 (higher = more comfortable)
        - max_penalty: how much longer a user is willing to walk for comfort
          Default: 1.5 (user will walk up to 50% further for a perfect route)
          User-configurable: 1.0 (distance only) to 3.0 (comfort above all)
        
    Example:
        A 100m segment with composite_score=0.9 has cost = 100 * 1.1 = 110
        A 100m segment with composite_score=0.2 has cost = 100 * 1.8 = 180
        So the router will prefer the comfortable segment even if 64% longer
    """
    
    def build_graph(self, bbox: BoundingBox, current_time: datetime) -> RoutingGraph:
        # 1. Fetch OSM pedestrian network for bbox via Overpass API
        # 2. Fetch all CPCS scores for edges (from cache or compute fresh)
        # 3. Build NetworkX directed graph with weighted edges
        # 4. Cache graph for 15 minutes (scores refresh that often)
        
    def route(
        self,
        origin: LatLng,
        destination: LatLng,
        mode: RoutingMode,        # SHADIEST | SAFEST | QUIETEST | FRESHEST_AIR | BALANCED | FASTEST
        user_preferences: UserPreferences,
        current_time: datetime
    ) -> list[RouteAlternative]:
        """
        Always return 3 alternatives:
        1. BrightMaps Recommended (weighted composite per user preferences)
        2. Fastest (distance-only Dijkstra)
        3. Mode-specific extreme (e.g., if mode=SHADIEST, return shadiest possible route)
        
        For each alternative, compute full RouteAnalytics (see Section 8).
        """
```

### 7.2 — Multi-Modal Routing

```python
class MultiModalRouter:
    """
    BrightMaps routes for walking, cycling, and transit+walk combinations.
    For transit, integrate with GTFS data (many US cities publish real-time GTFS feeds).
    
    Walking → standard CPCS routing
    Cycling → modified CPCS: shade weight -0.2, safety weight +0.2 (traffic danger
              is higher on a bike), noise less relevant, infrastructure score uses
              bike lane presence instead of sidewalk presence
    Transit+Walk → use CPCS for walk legs, GTFS for transit legs,
                   score waiting environments (is the bus stop shaded? sheltered? safe?)
    """
```

---

## SECTION 8 — ROUTE ANALYTICS PIPELINE

Every route returned must be accompanied by full analytics that power the frontend displays.

```python
@dataclass
class RouteAnalytics:
    # Core metrics
    total_distance_m: float
    estimated_duration_minutes: float
    vs_fastest_extra_minutes: float      # How much longer than the direct route
    vs_fastest_extra_meters: float
    
    # Shade analytics
    total_shaded_meters: float
    shaded_percentage: float
    longest_unshaded_stretch_m: float    # Key: worst case sun exposure
    best_shaded_window: TimeWindow       # What time today gives best shade
    shade_timeline: list[TimedShadeReading]  # Per-15-minute shade forecast for this route
    
    # Safety analytics
    avg_safety_score: float
    safest_segment: SegmentRef
    riskiest_segment: SegmentRef
    major_crossings_count: int
    signalized_crossings_count: int
    dangerous_crossings_count: int       # Crossings at high-speed roads without signals
    
    # Environmental analytics
    avg_noise_db: float
    max_noise_db: float
    avg_aqi: float
    aqi_health_label: str                # "Good for exercise", "Acceptable", "Caution"
    
    # Comfort summary
    composite_comfort_grade: str         # "A+", "A", "B", "C", "D"
    comfort_narrative: str               # 1-sentence human-readable summary
    # e.g., "85% shaded with quiet side streets — ideal for today's heat"
    
    # Turn-by-turn with per-segment scores
    steps: list[NavigationStep]
    
    # Comparison
    vs_fastest_shade_gain: float         # How much more shade vs. fastest route
    vs_fastest_safety_gain: float
```

---

## SECTION 9 — FASTAPI BACKEND ENDPOINTS

Implement the complete FastAPI application. Every endpoint must be async, include proper Pydantic models, and have comprehensive error handling.

### Core Endpoints to Implement:

```python
# Route calculation
POST /v1/routes
    Body: {origin, destination, mode, departure_time, user_preferences}
    Returns: {routes: [RouteAlternative x3], map_overlays: ShadowMapData}
    SLA: < 2 seconds for urban areas < 5km

# Real-time segment scores (used for live map coloring as user walks)
GET /v1/segments/scores
    Query: bbox (lat1,lng1,lat2,lng2), layers (shade,safety,noise,aqi)
    Returns: {segments: [{id, geometry, scores}], generated_at}
    SLA: < 500ms (cached, 15-minute TTL)

# Shadow overlay for map rendering
GET /v1/shadows
    Query: lat, lng, radius_m, time (ISO8601)
    Returns: {shadow_polygons: [GeoJSON features], solar_position, coverage_percent}
    SLA: < 1 second

# Comfort timeline for a location (used in "Best time to walk" feature)
GET /v1/comfort-timeline
    Query: lat, lng, date
    Returns: {hourly: [{hour, shade_pct, temp, aqi, composite_score}]}

# Turn-by-turn navigation (streaming, updates every 10 seconds)
GET /v1/navigate (WebSocket or SSE)
    Query: route_id, current_position
    Returns stream of: {next_step, upcoming_shade_alert, aqi_alert, reroute_suggestion}

# Segment detail (tap a segment on map)
GET /v1/segments/{segment_id}/detail
    Returns: full SegmentCompositeScore + contributing data + data sources

# City coverage status
GET /v1/coverage
    Query: lat, lng
    Returns: {is_covered, data_quality, layers_available, last_updated}
```

### Caching Architecture:

```python
"""
Redis caching strategy:
- Shadow polygons: cache per (bbox_tile, datetime_15min_bucket) → TTL 15 min
- CPCS segment scores: cache per (segment_id, date_hour) → TTL 1 hour
- Building heights: cache per (bbox_tile) → TTL 30 days
- Crime scores: cache per (segment_id, date) → TTL 24 hours (crime APIs rate-limited)
- AQI readings: cache per (station_id) → TTL 1 hour (OpenAQ updates hourly)
- Route results: cache per (origin_rounded, dest_rounded, mode, hour) → TTL 30 min

Use Redis GEORADIUS for spatial station lookups.
Use PostGIS for all persistent spatial data (building heights, OSM segments).
"""
```

### Database Schema (PostgreSQL + PostGIS):

```sql
-- Core tables to implement

CREATE TABLE walkable_segments (
    segment_id TEXT PRIMARY KEY,
    geometry GEOMETRY(LINESTRING, 4326),
    osm_id BIGINT,
    segment_type TEXT,  -- sidewalk, path, pedestrian, footway, etc.
    surface TEXT,
    width_m FLOAT,
    has_lighting BOOLEAN,
    adjacent_road_type TEXT,
    adjacent_speed_limit_mph INT,
    is_shaded_static BOOLEAN,  -- From satellite imagery, rough baseline
    created_at TIMESTAMP,
    updated_at TIMESTAMP
);
CREATE INDEX ON walkable_segments USING GIST(geometry);

CREATE TABLE building_footprints (
    building_id TEXT PRIMARY KEY,
    geometry GEOMETRY(POLYGON, 4326),
    height_m FLOAT,
    height_source TEXT,  -- osm_tag | osm_levels | microsoft | statistical
    height_confidence FLOAT,
    osm_id BIGINT,
    building_type TEXT,
    updated_at TIMESTAMP
);
CREATE INDEX ON building_footprints USING GIST(geometry);

CREATE TABLE segment_scores_hourly (
    segment_id TEXT REFERENCES walkable_segments(segment_id),
    score_hour TIMESTAMP,  -- Rounded to nearest hour
    shade_score FLOAT,
    safety_score FLOAT,
    noise_score FLOAT,
    air_quality_score FLOAT,
    green_score FLOAT,
    infrastructure_score FLOAT,
    composite_score FLOAT,
    PRIMARY KEY (segment_id, score_hour)
);

CREATE TABLE crime_incidents (
    incident_id TEXT PRIMARY KEY,
    city TEXT,
    location GEOMETRY(POINT, 4326),
    incident_type TEXT,
    incident_datetime TIMESTAMP,
    source TEXT
);
CREATE INDEX ON crime_incidents USING GIST(location);
CREATE INDEX ON crime_incidents (incident_datetime);

CREATE TABLE tree_canopy (
    tree_id TEXT PRIMARY KEY,
    location GEOMETRY(POINT, 4326),
    height_m FLOAT,
    canopy_radius_m FLOAT,
    species TEXT,
    source TEXT  -- osm | city_open_data | nlcd
);
CREATE INDEX ON tree_canopy USING GIST(location);
```

---

## SECTION 10 — BACKGROUND DATA PIPELINE (Celery Tasks)

```python
"""
Scheduled tasks that keep all data fresh:

Every 15 minutes:
- update_shadow_cache(active_cities)  # Recompute shadows for active user locations
- fetch_aqi_updates(cities)           # Pull latest OpenAQ v3 readings

Every hour:
- recompute_segment_scores(bbox)      # Refresh CPCS for all segments in active areas
- update_traffic_noise(cities)        # Refresh traffic-based noise adjustments

Every 6 hours:
- sync_crime_incidents(cities)        # Pull latest incidents from city APIs
- update_event_noise_schedule()       # Fetch event schedules from venue APIs

Daily at 2am:
- refresh_osm_pedestrian_network()    # Pull OSM updates via Overpass API
- update_weather_baselines()          # Refresh hourly weather forecasts for weight adjustment

Weekly:
- validate_building_heights(cities)   # Spot-check and update building height data
- refresh_tree_canopy_data()          # Update urban tree data

Each task must:
- Log start/end time and record count processed
- Gracefully handle API failures (exponential backoff, fallback to stale cache)
- Record data freshness timestamps used by the confidence scoring
"""
```

---

## SECTION 11 — iOS FRONTEND: FULL DATA INTEGRATION

This is the second half of the overhaul. Every data point computed by the backend must be surfaced in the iOS frontend. Use SwiftUI and MapKit. The instruction is simple: **if the backend computes it, the user sees it.** The map, the route cards, the navigation view, the segment taps — all of it must reflect the real data richness.

### 11.1 — The Map Layer System

The main map must support dynamically colored segment overlays. Implement a `BrightMapsMapView` that renders:

```swift
struct BrightMapsMapView: View {
    @StateObject var mapViewModel: MapViewModel
    @Binding var activeLayer: MapLayer  // .composite | .shade | .safety | .noise | .airQuality | .green
    
    // The map should show:
    // 1. Colored street segments (gradient from red=bad to green=good) based on activeLayer score
    // 2. Shadow polygon overlays (semi-transparent dark polygons showing real shadows right now)
    // 3. Real-time shadow animation: as time passes, shadows slowly shift on the map
    // 4. A "sun position indicator" — subtle arc or dot showing where the sun is in the sky
    // 5. Segment tap → opens SegmentDetailSheet
    // 6. Route overlays when a route is active
    
    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $mapViewModel.cameraPosition) {
                // Shadow polygon overlay
                ForEach(mapViewModel.shadowPolygons) { polygon in
                    MapPolygon(coordinates: polygon.coordinates)
                        .foregroundStyle(.black.opacity(0.35))
                        .stroke(.clear, lineWidth: 0)
                }
                
                // Colored segment overlays
                ForEach(mapViewModel.scoredSegments) { segment in
                    MapPolyline(coordinates: segment.coordinates)
                        .stroke(
                            segment.colorForLayer(activeLayer),
                            lineWidth: 4
                        )
                }
                
                // Active route overlay
                if let route = mapViewModel.activeRoute {
                    RouteOverlay(route: route)
                }
                
                // User location with comfort halo
                UserAnnotation()
            }
            
            // Layer selector chips
            LayerSelectorView(activeLayer: $activeLayer)
                .padding(.horizontal)
            
            // Ambient data bar: temp, AQI, shade % at current location
            AmbientConditionsBar(conditions: mapViewModel.currentLocationConditions)
                .padding()
        }
    }
}
```

### 11.2 — Shadow Layer Animation

This is BrightMaps' most visually distinctive feature. Implement a shadow overlay that:

```swift
class ShadowOverlayController: ObservableObject {
    """
    - Fetches shadow polygons from /v1/shadows for current time
    - Re-fetches every 10 minutes to show shadow movement
    - Optionally: user can scrub a time slider to see shadows at any time today
    - Shows a subtle "shadow creep" animation as polygons update
    - In "Shadow Preview" mode, plays a timelapse of shadow movement from now to sunset
    """
    
    @Published var shadowPolygons: [ShadowPolygon] = []
    @Published var previewTime: Date = Date()
    @Published var isPlayingTimelapse: Bool = false
    
    func startTimelapse() async {
        // Animate through hourly shadow positions from current time to sunset
        // Each frame = 0.3 seconds
        // Shadow polygons smoothly morph between positions
        // Show current time in the UI as it advances
    }
}
```

### 11.3 — Route Comparison Cards

When the user requests a route, show three side-by-side cards before they start navigation. Each card must display the full richness of the route analytics:

```swift
struct RouteComparisonCard: View {
    let route: RouteAlternative
    let isRecommended: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                RouteTypeBadge(type: route.type)  // "BrightMaps Pick" | "Fastest" | "Shadiest"
                Spacer()
                ComfortGradeBadge(grade: route.analytics.composite_comfort_grade)
            }
            
            // Primary metrics row
            HStack(spacing: 20) {
                MetricPill(icon: "clock", value: route.analytics.estimated_duration_string)
                MetricPill(icon: "figure.walk", value: route.analytics.distance_string)
                if route.analytics.vs_fastest_extra_minutes > 0 {
                    MetricPill(
                        icon: "plus",
                        value: "+\(route.analytics.vs_fastest_extra_minutes)min",
                        color: .secondary
                    )
                }
            }
            
            // Layer score bar — visual breakdown of what makes this route good/bad
            LayerScoreBar(
                shade: route.analytics.avg_shade_score,
                safety: route.analytics.avg_safety_score,
                noise: route.analytics.avg_noise_score,
                airQuality: route.analytics.avg_aqi_score,
                green: route.analytics.avg_green_score
            )
            
            // Shade-specific highlight
            ShadeHighlightRow(
                shadedPercent: route.analytics.shaded_percentage,
                longestSunStretch: route.analytics.longest_unshaded_stretch_m
            )
            
            // Key callouts (show the 2 most notable facts about this route)
            RouteCallouts(analytics: route.analytics)
            // e.g., "🌳 85% tree-shaded" "⚠️ 1 unprotected crossing at Main & 5th"
            
            // Mini shade timeline chart
            ShadeTimelineSparkline(
                timeline: route.analytics.shade_timeline,
                routeDuration: route.analytics.estimated_duration_minutes
            )
        }
        .padding()
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isRecommended ? Color.accentColor : .clear, lineWidth: 2)
        )
    }
}
```

### 11.4 — Navigation View (Turn-by-Turn)

During active navigation, the screen must display live comfort data, not just turn instructions:

```swift
struct ActiveNavigationView: View {
    @StateObject var navViewModel: NavigationViewModel
    
    var body: some View {
        VStack(spacing: 0) {
            // Top: Next turn instruction (standard)
            NextTurnBanner(step: navViewModel.currentStep)
            
            // Map with live shadow overlay
            NavigationMapView(navViewModel: navViewModel)
                .frame(maxHeight: .infinity)
            
            // Bottom drawer: live comfort data
            NavigationComfortDrawer {
                
                // Live shade status for current stretch
                ShadeStatusBanner(
                    currentShadeScore: navViewModel.currentSegmentShade,
                    metersUntilSunExposure: navViewModel.metersUntilSunExposure
                )
                // e.g., "☀️ You'll hit full sun in 80m — short but unavoidable"
                
                // Live AQI indicator
                AQILiveIndicator(
                    aqi: navViewModel.currentAQI,
                    label: navViewModel.currentAQILabel
                )
                
                // Upcoming segment preview — what's coming in the next 3 steps
                UpcomingSegmentStrip(steps: navViewModel.upcomingSteps)
                
                // Alert banner (shown when something important is detected)
                if let alert = navViewModel.activeAlert {
                    NavigationAlertBanner(alert: alert)
                    // Types: SUN_EXPOSURE_AHEAD | AQI_SPIKE | REROUTE_AVAILABLE | CONSTRUCTION | DARK_AHEAD
                }
            }
        }
    }
}
```

### 11.5 — Proactive Navigation Alerts

The backend WebSocket feeds real-time alerts during navigation. Implement the full alert system:

```swift
enum NavigationAlert {
    case sunExposureAhead(meters: Int, duration_seconds: Int)
    // "Full sun in 40m for about 3 minutes"
    
    case aqiSpike(newAQI: Int, cause: String)
    // "Air quality dropped — you're approaching a construction zone"
    
    case shadierRouteAvailable(savesMinutesInSun: Double, addedWalkMinutes: Double)
    // "A slightly longer route saves you 8 minutes in full sun. Reroute?"
    
    case noisyAreaAhead(estimatedDB: Int, meters: Int)
    // "Loud area ahead (est. 75dB) — Times Square crossing in 200m"
    
    case darkStreetAhead(lightingScore: Float)
    // Only shown at night: "Poorly lit section in 150m"
    
    case congratulations(shadePercent: Int)
    // At route completion: "Great walk! You stayed in shade for 78% of the route"
}
```

### 11.6 — Segment Detail Sheet

When a user taps any street segment on the map, show a full data breakdown:

```swift
struct SegmentDetailSheet: View {
    let segment: ScoredSegment
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                
                // Header: street name + composite grade
                SegmentDetailHeader(segment: segment)
                
                // Shade section
                SegmentShadeDetail(
                    currentShadePercent: segment.scores.shade_score,
                    shadeSource: segment.scores.shade_source,  // "Building shadow" | "Tree canopy" | "Both"
                    dailyShadeChart: segment.dailyShadeForecast // Bar chart: shade% per hour today
                )
                
                // Safety section
                SegmentSafetyDetail(
                    overallScore: segment.scores.safety_score,
                    infrastructureFactors: segment.scores.infrastructure_factors,
                    trafficContext: segment.scores.traffic_context
                )
                
                // Noise section
                SegmentNoiseDetail(
                    estimatedDB: segment.scores.estimated_db,
                    noiseLabel: segment.scores.noise_label,
                    noiseSources: segment.scores.noise_sources
                )
                
                // Air quality section
                SegmentAQIDetail(
                    pm25: segment.scores.pm25,
                    aqi: segment.scores.aqi,
                    pedestrianRiskLabel: segment.scores.pedestrian_aqi_label
                )
                
                // Data freshness footer
                DataFreshnessRow(scores: segment.scores)
                // "Shadow calculated 4 min ago · AQI from 23 min ago · Safety from today"
            }
            .padding()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
```

### 11.7 — "Best Time to Walk" Feature

A unique BrightMaps feature: given a destination, show the user the optimal time to walk today:

```swift
struct BestTimeToWalkView: View {
    @StateObject var viewModel: ComfortTimelineViewModel
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Best time to walk today")
                .font(.title2.bold())
            
            // Hourly comfort chart
            HourlyComfortChart(
                data: viewModel.hourlyComfort,
                routeDuration: viewModel.estimatedWalkMinutes
            )
            // X-axis: hours of day (6am - 10pm)
            // Y-axis: composite comfort score
            // Highlight band: the departure window that captures best conditions
            // Shade band overlaid separately
            
            // Recommendation callout
            if let best = viewModel.bestDepartureWindow {
                BestTimeCallout(
                    time: best.departureTime,
                    reason: best.reason
                    // e.g., "Leaving at 7:30am gives you 91% shade and mild temps.
                    //        By noon, the main stretch loses tree cover."
                )
            }
            
            // Quick-schedule button: "Set a reminder for 7:30am"
        }
    }
}
```

### 11.8 — Home Screen Ambient Conditions Widget

The home/search screen should greet the user with current outdoor conditions:

```swift
struct AmbientConditionsWidget: View {
    let conditions: LocalConditions
    
    var body: some View {
        HStack(spacing: 16) {
            // Shade availability right now
            ConditionPill(
                icon: conditions.shadeIcon,
                value: "\(conditions.nearbyShadePercent)% shaded nearby",
                color: conditions.shadeColor
            )
            
            // AQI
            ConditionPill(
                icon: "wind",
                value: conditions.aqiLabel,
                color: conditions.aqiColor
            )
            
            // Temperature + "feels like" for walkers
            ConditionPill(
                icon: "thermometer",
                value: "\(conditions.temp)° · \(conditions.walkerFeelsLike)° walking",
                color: .secondary
            )
        }
        .padding(.horizontal)
    }
}
// Note: "walker feels like" accounts for sun exposure — a 90°F day in full sun
// feels like 105°F to a walker. In shade, it feels like 90°F.
// This is a BrightMaps-specific metric. Compute using Wet Bulb Globe Temperature approximation.
```

### 11.9 — User Preference Sliders (Routing Customization)

```swift
struct RoutingPreferencesView: View {
    @Binding var preferences: UserRoutingPreferences
    
    var body: some View {
        Form {
            Section("What matters most to you?") {
                // Shade importance slider
                PreferenceSlider(
                    label: "Shade Priority",
                    icon: "sun.max.fill",
                    value: $preferences.shadeWeight,
                    range: 0...1,
                    description: "How much longer will you walk to stay cool?"
                )
                
                PreferenceSlider(label: "Safety Priority", icon: "shield.fill", value: $preferences.safetyWeight, range: 0...1)
                PreferenceSlider(label: "Quiet Paths", icon: "speaker.slash.fill", value: $preferences.noiseWeight, range: 0...1)
                PreferenceSlider(label: "Clean Air", icon: "wind", value: $preferences.aqiWeight, range: 0...1)
                PreferenceSlider(label: "Green Routes", icon: "leaf.fill", value: $preferences.greenWeight, range: 0...1)
            }
            
            Section("Willingness to Detour") {
                // How much longer will you walk for a better route?
                DetourTolerancePicker(value: $preferences.maxDetourMultiplier)
                // Options: "None (fastest only)", "A little (+10%)", "Some (+25%)", "A lot (+50%)", "Whatever it takes"
            }
            
            Section("Conditions-Based Auto-Adjust") {
                Toggle("Boost shade weight when hot", isOn: $preferences.autoBoostShadeInHeat)
                Toggle("Boost safety weight at night", isOn: $preferences.autoBoostSafetyAtNight)
                Toggle("Boost AQI weight on high-pollution days", isOn: $preferences.autoBoostAQIOnBadAirDays)
            }
        }
    }
}
```

### 11.10 — Post-Walk Summary Screen

After completing a navigation session, show a beautiful summary:

```swift
struct PostWalkSummaryView: View {
    let walkSummary: CompletedWalkSummary
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Hero metric: overall comfort grade for this walk
                ComfortGradeHero(grade: walkSummary.overallGrade)
                
                // Key stats grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                    StatCard(icon: "sun.max", label: "Time in Shade", value: walkSummary.shadedTimeString)
                    StatCard(icon: "figure.walk", label: "Distance", value: walkSummary.distanceString)
                    StatCard(icon: "lungs.fill", label: "Avg AQI", value: "\(walkSummary.avgAQI) · \(walkSummary.aqiLabel)")
                    StatCard(icon: "shield.fill", label: "Safety Score", value: walkSummary.safetyGrade)
                }
                
                // Route replay mini-map with color-coded comfort by segment
                RouteReplayMap(route: walkSummary.routeGeometry, scores: walkSummary.segmentScores)
                
                // "Compared to the fastest route" comparison
                VSFastestComparison(
                    addedTime: walkSummary.addedMinutes,
                    shadeGained: walkSummary.vsDirectShadeGain,
                    noiseReduced: walkSummary.vsDirectNoiseReduction
                )
                
                // Streak / gamification (light touch)
                WalkingStreakCard(streak: walkSummary.brightWalkStreak)
                // "3 bright walks in a row! You've stayed in shade for 74% of your total walk time this week."
            }
            .padding()
        }
    }
}
```

---

## SECTION 12 — DATA QUALITY & COVERAGE TRANSPARENCY

BrightMaps must be honest with users about where data is good and where it's limited.

```swift
struct CoverageTransparencySystem {
    """
    Implement across the entire app:
    
    1. Coverage badge on map: when viewing an area, show data quality
       - "🟢 Full coverage" — all 5 layers active, fresh data
       - "🟡 Partial coverage" — 3-4 layers active
       - "🔴 Basic coverage" — shade + infrastructure only
    
    2. Per-score confidence indicators: shown in segment detail and on route cards
       - Each score shows a confidence level and the data age
       - "Shadow: calculated 6 min ago (high confidence)"
       - "Safety: based on 6-month crime data (medium confidence)"
    
    3. Onboarding explanation: simple one-screen explainer of what each color means
       on the map — shown once, accessible from settings
    
    4. "Improve coverage" CTA: in low-coverage areas, invite users to
       contribute via OSM notes (link to OSM app) or submit feedback
    """
}
```

---

## SECTION 13 — PERFORMANCE REQUIREMENTS

All implementations must meet these targets:

| Operation | Target Latency | Caching Strategy |
|---|---|---|
| Route calculation (< 5km urban) | < 2 seconds | 30-min cache |
| Map segment scores (bbox load) | < 500ms | 15-min tile cache |
| Shadow polygon fetch | < 800ms | 15-min per-tile cache |
| Navigation step update (WebSocket) | < 200ms | Real-time, no cache |
| Segment detail tap | < 300ms | 1-hour segment cache |
| iOS map layer switch | < 100ms | Already in memory |
| App cold launch to interactive map | < 3 seconds | Progressive load |

---

## OUTPUT DELIVERABLES

For each section above, produce complete, runnable code in this order:

1. **Section 1-10 (Backend):** Python files organized as a proper FastAPI project (`/app/routers/`, `/app/services/`, `/app/models/`, `/app/tasks/`, `/app/db/`). Include `requirements.txt`, `docker-compose.yml` (FastAPI + PostgreSQL/PostGIS + Redis + Celery), and a `README.md` with setup instructions.

2. **Section 11-13 (Frontend):** Swift files organized as proper SwiftUI targets. Each view in its own file. Include full `ViewModel` implementations connecting each view to the backend API. Include `BrightMapsAPIClient.swift` — a complete async/await Swift networking layer covering every endpoint.

3. **One complete vertical slice first:** Before building everything, implement the full shade feature end-to-end — from `SolarPositionCalculator` → `ShadowGeometryEngine` → `/v1/shadows` endpoint → `ShadowOverlayController` → shadow rendering on the iOS map. This proves the hardest part works before proceeding.

4. **After the vertical slice:** Work through remaining sections in order. Do not skip a section. If a section depends on a third-party API that requires a key, implement the integration fully and mark the required env var with a comment.

5. **Integration test:** At the end, provide a complete integration test that simulates a route request from origin to destination in Atlanta, GA on a hot summer afternoon, and validates that all five CPCS layer scores are populated, the shadow polygons are geometrically correct, and the iOS frontend would receive all necessary data to render the full route comparison screen.

The goal is a system so accurate and so beautifully surfaced in the frontend that a user feels — for the first time — that their navigation app truly understands what it means to be a human walking outside.
