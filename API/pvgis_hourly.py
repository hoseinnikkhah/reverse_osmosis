"""Download one year of hourly PVGIS 6 data in the PVGIS 5 "Timeseries" CSV format.

Location, slope, azimuth and file layout are all read from an existing
PVGIS 5 CSV (the template), so the new file can be used next to the old ones.

    pip install requests
    python pvgis_hourly.py                  # uses YEAR below
    python pvgis_hourly.py 2024             # another year (2014-2025)
    python pvgis_hourly.py 2021 some/folder # another year and output folder
"""
import csv
import io
import math
import re
import sys
from datetime import datetime, timedelta
from pathlib import Path

import requests

# ---------------------------- settings ----------------------------
PROJECT = Path(__file__).resolve().parent.parent
TEMPLATE = PROJECT / "Timeseries_37.477_15.082_SA3_35deg_0deg_2021_2022.csv"
YEAR = 2025
OUTPUT_DIR = PROJECT
# ------------------------------------------------------------------

API = "https://photovoltaic-geographic-information-system.ec.europa.eu/api/v6"
COLUMNS = "time,G(i),H_sun,T2m,WS10m,Int"

# PVGIS 5's G(i) does not include reflection losses, hence "Before Reflectivity".
IRRADIANCE = "Global Inclined Irradiance Before Reflectivity"


def read_template(path):
    """Return the site settings plus the header and footer lines of a PVGIS 5 CSV."""
    lines = path.read_bytes().decode("latin-1").split("\r\n")
    start = lines.index(COLUMNS)
    end = start + 1
    while re.match(r"\d{8}:", lines[end]):
        end += 1
    header, footer = lines[:start], lines[end:]

    def value(label):
        line = next(text for text in header if text.startswith(label))
        return float(re.search(r"-?\d+(\.\d+)?", line.split(":", 1)[1]).group())

    site = {
        "latitude": value("Latitude"),
        "longitude": value("Longitude"),
        "slope": value("Slope"),
        "azimuth": value("Azimuth"),
    }
    return site, header, footer


def get(endpoint, params):
    response = requests.get(f"{API}/{endpoint}", params=params, timeout=300)
    response.raise_for_status()
    return response


def get_series(endpoint, site, year):
    """Return {hour: row} for the year, after checking that no hour is missing."""
    text = get(endpoint, {
        "latitude": site["latitude"],
        "longitude": site["longitude"],
        "surface_tilt": site["slope"],
        # PVGIS 5 measures azimuth from south, PVGIS 6 from north.
        "surface_orientation": (site["azimuth"] + 180) % 360,
        "start_time": f"{year}-01-01 00:00:00",
        "end_time": f"{year}-12-31 23:59:59",
        "frequency": "Hourly",
        "timezone": "UTC",
        "irradiance_source": "SARAH-3",
        "angle_output_units": "Degrees",
        "verbose": 9,          # needed to get every column
        "csv": "series.csv",   # the JSON output has no temperature or wind
    }).text

    series, count = {}, 0
    for row in csv.DictReader(io.StringIO(text)):
        row["Time"] = datetime.fromisoformat(row["Time"])
        series[row["Time"].replace(minute=0, second=0, microsecond=0)] = row
        count += 1

    first = datetime(year, 1, 1)
    n_hours = (datetime(year + 1, 1, 1) - first) // timedelta(hours=1)
    expected = {first + timedelta(hours=h) for h in range(n_hours)}
    if count != n_hours or set(series) != expected:
        sys.exit(f"{endpoint}: {year} is not fully available hourly "
                 f"({count} rows received, {n_hours} expected).")
    return series


def number(text):
    """Convert to float; empty or NaN becomes None."""
    value = float(text) if text else math.nan
    return value if math.isfinite(value) else None


def fill_gaps(irradiance, sun_height):
    """Fill missing irradiance: 0 at night, linear interpolation by day.

    Returns the filled list and the set of interpolated positions.
    """
    filled = [0.0 if g is None and h <= 0 else g
              for g, h in zip(irradiance, sun_height)]
    known = [i for i, g in enumerate(filled) if g is not None]
    gaps = {i for i, g in enumerate(filled) if g is None}
    for i in gaps:
        # Midnight is always dark, so a daytime gap has known hours on both sides.
        a = max(k for k in known if k < i)
        b = min(k for k in known if k > i)
        filled[i] = filled[a] + (filled[b] - filled[a]) * (i - a) / (b - a)
    return filled, gaps


def main():
    year = int(sys.argv[1]) if len(sys.argv) > 1 else YEAR
    output_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else OUTPUT_DIR

    site, header, footer = read_template(TEMPLATE)
    print("Site from template:", site)

    power = get_series("power/series", site, year)
    sun = get_series("solar-position/series", site, year)
    elevation = get("topography/elevation", {
        "latitude": site["latitude"], "longitude": site["longitude"],
    }).json()["elevation"]
    print(f"{year} is available: {len(power)} hourly rows")

    hours = sorted(power)
    sun_height = [number(sun[h]["Altitude"]) for h in hours]
    irradiance, gaps = fill_gaps(
        [number(power[h][IRRADIANCE]) for h in hours], sun_height)
    for i in sorted(gaps):
        print(f"  interpolated G(i) at {hours[i]:%Y-%m-%d %H}h UTC: {irradiance[i]:.2f}")

    rows = []
    for i, hour in enumerate(hours):
        row = power[hour]
        values = [irradiance[i], max(sun_height[i], 0.0), number(row["Temperature"]),
                  number(row["Wind Speed"]), 1.0 if i in gaps else 0.0]
        if None in values:
            sys.exit(f"Missing temperature or wind at {hour}")
        # "+ 0.0" turns -0.0 into 0.0
        rows.append(f"{row['Time']:%Y%m%d:%H%M},"
                    + ",".join(str(round(v, 2) + 0.0) for v in values))

    header = [f"Elevation (m):\t{elevation:.0f}" if line.startswith("Elevation") else line
              for line in header]

    name = re.sub(r"\d{4}_\d{4}$", f"{year}_{year}", TEMPLATE.stem) + ".csv"
    output = output_dir / name
    output.write_bytes(
        "\r\n".join(header + [COLUMNS] + rows + footer).encode("latin-1"))
    print("Saved", output)


if __name__ == "__main__":
    main()
