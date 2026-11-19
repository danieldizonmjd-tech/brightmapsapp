#!/bin/bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps"
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps"
export DATABASE_DIRECT_URL="${DATABASE_DIRECT_URL:?Set DATABASE_DIRECT_URL before running this script}"
NLCD="/Users/ilyessmoudden/Downloads/nlcd_tcc_CONUS_2023_v2023-5_wgs84/nlcd_tcc_conus_wgs84_v2023-5_20230101_20231231.tif"
PY="/Library/Frameworks/Python.framework/Versions/3.10/bin/python3"

for city in miami tampa new_orleans nashville charlotte birmingham savannah charleston houston dallas austin nyc boston philadelphia washington_dc chicago phoenix denver salt_lake_city los_angeles san_francisco seattle portland san_diego; do
    echo "Starting $city..."
    $PY -m backend.data.ingest.ingest_nlcd --city "$city" --nlcd "$NLCD" --source-label nlcd_tcc_2023
    if [ $? -eq 0 ]; then
        echo "$city complete"
    else
        echo "$city FAILED — stopping"
        exit 1
    fi
done

echo "All 24 cities complete"

