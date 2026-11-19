"""SQLAlchemy ORM models for BrightMaps PostGIS spatial tables."""
from __future__ import annotations

from geoalchemy2 import Geometry
from sqlalchemy import BigInteger, Boolean, Column, DateTime, Float, Identity, Index, Integer, SmallInteger, Text, func, text
from sqlalchemy.dialects.postgresql import JSONB

from backend.db import Base


class OsmWay(Base):
    __tablename__ = "osm_ways"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("LINESTRING", srid=4326), nullable=False)
    highway = Column(Text, nullable=True)
    surface = Column(Text, nullable=True)
    bicycle = Column(Text, nullable=True)
    footway = Column(Text, nullable=True)
    access = Column(Text, nullable=True)
    maxspeed = Column(Text, nullable=True)
    lanes = Column(Integer, nullable=True)
    traffic_calming = Column(Text, nullable=True)
    width = Column(Text, nullable=True)
    name = Column(Text, nullable=True)
    lit = Column(Text, nullable=True)
    smoothness = Column(Text, nullable=True)
    segregated = Column(Text, nullable=True)
    cycleway = Column(Text, nullable=True)
    osm_tags = Column(JSONB, nullable=True)
    avg_canopy_pct = Column(Float, nullable=True)
    canopy_computed_at = Column(DateTime(timezone=True), nullable=True)
    city = Column(Text, nullable=False)
    ingested_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

    __table_args__ = (
        Index("idx_osm_ways_geom", "geom", postgresql_using="gist"),
        Index("idx_osm_ways_highway", "highway"),
        Index("idx_osm_ways_city", "city"),
        Index("idx_osm_ways_surface", "surface"),
        Index("idx_osm_ways_avg_canopy", "city", "avg_canopy_pct"),
    )


class ParkPolygon(Base):
    __tablename__ = "park_polygons"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("MULTIPOLYGON", srid=4326), nullable=False)
    name = Column(Text, nullable=True)
    leisure = Column(Text, nullable=True)
    boundary = Column(Text, nullable=True)
    access = Column(Text, nullable=True)
    area_m2 = Column(Float, nullable=True)
    city = Column(Text, nullable=False)
    ingested_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_park_polygons_geom", "geom", postgresql_using="gist"),
        Index("idx_park_polygons_city", "city"),
        Index("idx_park_polygons_leisure", "leisure"),
    )


class Waterway(Base):
    __tablename__ = "waterways"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("GEOMETRY", srid=4326), nullable=False)
    name = Column(Text, nullable=True)
    waterway = Column(Text, nullable=True)
    natural_type = Column(Text, nullable=True)
    water = Column(Text, nullable=True)
    width_m = Column(Float, nullable=True)
    area_m2 = Column(Float, nullable=True)
    city = Column(Text, nullable=False)
    ingested_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_waterways_geom", "geom", postgresql_using="gist"),
        Index("idx_waterways_city", "city"),
    )


class Building(Base):
    __tablename__ = "buildings"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("POLYGON", srid=4326), nullable=False)
    height_m = Column(Float, nullable=True)
    confidence = Column(Float, server_default=text("1.0"))
    source = Column(Text, nullable=False, server_default=text("'osm'"))
    building = Column(Text, nullable=True)
    osm_tags = Column(JSONB, nullable=True)
    city = Column(Text, nullable=False)
    updated_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_buildings_geom", "geom", postgresql_using="gist"),
        Index("idx_buildings_city", "city"),
        Index("idx_buildings_height", "height_m", postgresql_where=text("height_m IS NOT NULL AND height_m > 1.0")),
    )


class CanopyGrid(Base):
    __tablename__ = "canopy_grid"

    # Current BrightMaps canopy architecture is point-sampled NLCD TCC. This is
    # intentionally not a PostGIS raster table; canopy_grid already stores the
    # queryable coverage points used by the shade pipeline.
    id = Column(BigInteger, Identity(), primary_key=True)
    geom = Column(Geometry("POINT", srid=4326), nullable=False)
    tcc_percent = Column(SmallInteger, nullable=False)
    source = Column(Text, nullable=False, server_default=text("'nlcd_base_2021'"))
    city = Column(Text, nullable=False)

    __table_args__ = (
        Index("idx_canopy_grid_geom", "geom", postgresql_using="gist"),
        Index("idx_canopy_grid_city", "city"),
        Index("uq_canopy_grid_city_snapped_geom", "city", text("ST_SnapToGrid(geom, 0.0001)"), unique=True),
    )


class OsmTree(Base):
    __tablename__ = "osm_trees"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("POINT", srid=4326), nullable=False)
    crown_radius_m = Column(Float, nullable=False, server_default=text("4.5"))
    height_m = Column(Float, nullable=True)
    leaf_type = Column(Text, nullable=True)
    is_deciduous = Column(Boolean, nullable=True)
    osm_tags = Column(JSONB, nullable=True)
    city = Column(Text, nullable=False)
    updated_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_osm_trees_geom", "geom", postgresql_using="gist"),
        Index("idx_osm_trees_city", "city"),
    )


class HeritagePoi(Base):
    __tablename__ = "heritage_pois"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("POINT", srid=4326), nullable=False)
    name = Column(Text, nullable=True)
    historic = Column(Text, nullable=True)
    tourism = Column(Text, nullable=True)
    amenity = Column(Text, nullable=True)
    heritage = Column(Text, nullable=True)
    city = Column(Text, nullable=False)
    ingested_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_heritage_pois_geom", "geom", postgresql_using="gist"),
        Index("idx_heritage_pois_city", "city"),
    )


class Poi(Base):
    __tablename__ = "pois"

    id = Column(BigInteger, primary_key=True)
    geom = Column(Geometry("POINT", srid=4326), nullable=False)
    name = Column(Text, nullable=True)
    amenity = Column(Text, nullable=True)
    tourism = Column(Text, nullable=True)
    historic = Column(Text, nullable=True)
    city = Column(Text, nullable=False)
    osm_tags = Column(JSONB, nullable=True)
    ingested_at = Column(DateTime(timezone=True), server_default=func.now())

    __table_args__ = (
        Index("idx_pois_geom", "geom", postgresql_using="gist"),
        Index("idx_pois_city", "city"),
        Index("idx_pois_amenity", "amenity"),
        Index("idx_pois_tourism", "tourism"),
    )


class ShadeCache(Base):
    __tablename__ = "shade_cache"

    cache_key = Column(Text, primary_key=True)
    result_json = Column(JSONB, nullable=False)
    computed_at = Column(DateTime(timezone=True), server_default=func.now())
    expires_at = Column(DateTime(timezone=True), nullable=False)

    __table_args__ = (Index("idx_shade_cache_expires", "expires_at"),)
