"""Python version of salinity_data.m, temp_data.m and salinity_and_temp_mean.m,
run on two date ranges, plus plots comparing the ranges.

Needs: pip install numpy matplotlib netCDF4 scipy
Run:   python salinity_and_temp.py
Output goes to sal_temp_output/. The original .mat files are not touched.
"""
from pathlib import Path

import matplotlib
matplotlib.use("Agg")  # write PNG files, no window
import matplotlib.dates as mdates
import matplotlib.pyplot as plt
import numpy as np
from netCDF4 import Dataset, num2date
from scipy.io import savemat

HERE = Path(__file__).resolve().parent
OUT = HERE / "sal_temp_output"

# Input files, one pair per date range
RANGES = {
    "2021-2022": {
        "sal": "cmems_mod_med_phy-sal_my_4.2km_P1D-m_1797446343480.nc",
        "temp": "cmems_mod_med_phy-temp_my_4.2km_P1D-m_1797446409439.nc",
    },
    "2025-2026": {
        "sal": "cmems_mod_med_phy-sal_my_4.2km_P1D-m_1788964958643.nc",
        "temp": "cmems_mod_med_phy-temp_my_4.2km_P1D-m_1788964996647.nc",
    },
}

TEMP_LABEL = "Temperature (°C)"
SAL_LABEL = "Salinity (psu)"
RANGE_COLORS = {"2021-2022": "#eb6834", "2025-2026": "#4a3aa7"}


def read_surface(filename, variable):
    """salinity_data.m / temp_data.m: dates and surface layer (lon x lat x time)."""
    with Dataset(HERE / filename) as nc:
        t = nc["time"]
        dates = num2date(t[:], t.units, only_use_cftime_datetimes=False,
                         only_use_python_datetimes=True)
        values = nc[variable][:, 0, :, :]  # time x lat x lon, first depth
    surface = np.ma.filled(values.astype(float), np.nan).transpose(2, 1, 0)
    return np.array(dates, dtype="datetime64[D]"), surface


def daily_mean(surface):
    """salinity_and_temp_mean.m: mean over all sea cells per day (land is NaN)."""
    return np.nanmean(surface.reshape(-1, surface.shape[2]), axis=0)


def load_range(name, files):
    dates, T_surf = read_surface(files["temp"], "thetao")
    dates_sal, S_surf = read_surface(files["sal"], "so")
    if not np.array_equal(dates, dates_sal):
        raise ValueError(f"{name}: temperature and salinity dates differ")
    data = {"dates": dates, "T": daily_mean(T_surf), "S": daily_mean(S_surf)}
    savemat(OUT / f"salinity_and_temp_{name.replace('-', '_')}.mat", {
        "T_surf": T_surf, "S_surf": S_surf,
        "T_daily_mean": data["T"], "S_daily_mean": data["S"],
        "dates_str": dates.astype(str),  # in MATLAB: datetime(dates_str)
    })
    return data


def padded_limits(data, key):
    """Same y-limits for both ranges, so separate plots can be compared."""
    values = np.concatenate([d[key] for d in data.values()])
    pad = 0.05 * np.ptp(values)
    return values.min() - pad, values.max() + pad


def finish(fig, ax, filename, date_format="%b %Y", xlabel="Date"):
    ax.set_xlabel(xlabel)
    ax.xaxis.set_major_locator(mdates.MonthLocator(interval=2))
    ax.xaxis.set_major_formatter(mdates.DateFormatter(date_format))
    ax.grid(True, alpha=0.3)
    fig.tight_layout()
    fig.savefig(OUT / filename, dpi=200)
    plt.close(fig)


def plot_both(name, d, t_lim, s_lim):
    """The original figure: temperature on the left axis, salinity on the right."""
    fig, left = plt.subplots(figsize=(9, 5))
    right = left.twinx()
    t_line, = left.plot(d["dates"], d["T"], "b-", lw=1.5, label="Temperature")
    s_line, = right.plot(d["dates"], d["S"], "r-", lw=1.5, label="Salinity")
    left.set_ylabel(TEMP_LABEL, color="b")
    right.set_ylabel(SAL_LABEL, color="r")
    left.set_ylim(t_lim)
    right.set_ylim(s_lim)
    left.set_title(f"Temperature and salinity, {name}")
    left.legend(handles=[t_line, s_line], loc="lower center",
                bbox_to_anchor=(0.5, -0.27), ncol=2, frameon=False)
    finish(fig, left, f"both_{name}.png")


def plot_single(name, d, key, label, color, limits, filename):
    fig, ax = plt.subplots(figsize=(9, 5))
    ax.plot(d["dates"], d[key], color=color, lw=1.5)
    ax.set_ylabel(label)
    ax.set_ylim(limits)
    ax.set_title(f"{label.split(' (')[0]}, {name}")
    finish(fig, ax, filename)


def plot_comparison(data, key, label, limits, filename):
    """Overlay the ranges, each shifted to start on the same day."""
    fig, ax = plt.subplots(figsize=(9, 5))
    start = next(iter(data.values()))["dates"][0]
    for name, d in data.items():
        if str(d["dates"][0])[5:] != str(start)[5:]:
            raise ValueError("ranges must start on the same calendar day")
        ax.plot(start + (d["dates"] - d["dates"][0]), d[key],
                color=RANGE_COLORS[name], lw=1.5, label=name)
    ax.set_ylabel(label)
    ax.set_ylim(limits)
    names = " vs ".join(data)
    ax.set_title(f"{label.split(' (')[0]}, {names}")
    ax.legend()
    finish(fig, ax, filename, date_format="%d %b", xlabel="Day of year")


def main():
    OUT.mkdir(exist_ok=True)
    data = {name: load_range(name, files) for name, files in RANGES.items()}
    t_lim, s_lim = padded_limits(data, "T"), padded_limits(data, "S")

    for name, d in data.items():
        plot_both(name, d, t_lim, s_lim)
        plot_single(name, d, "S", SAL_LABEL, "r", s_lim, f"salinity_{name}.png")
        plot_single(name, d, "T", TEMP_LABEL, "b", t_lim, f"temperature_{name}.png")
    plot_comparison(data, "S", SAL_LABEL, s_lim, "salinity_comparison.png")
    plot_comparison(data, "T", TEMP_LABEL, t_lim, "temperature_comparison.png")

    for name, d in data.items():
        print(f"{name}: {d['dates'][0]} to {d['dates'][-1]}, {len(d['dates'])} days")
        for key, label in (("T", TEMP_LABEL), ("S", SAL_LABEL)):
            v = d[key]
            print(f"  {label}: mean {v.mean():.2f}, min {v.min():.2f} on "
                  f"{d['dates'][v.argmin()]}, max {v.max():.2f} on {d['dates'][v.argmax()]}")


if __name__ == "__main__":
    main()
