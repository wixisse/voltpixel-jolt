#!/usr/bin/env python3
"""Jolt Pixel engine (Python fallback).

The native Rust engine (bin/jolt-engine-native) is used when it can run on
this machine; this script keeps the same JSON contract as a fallback for
other architectures or systems where the binary cannot execute.

Prints one JSON snapshot of the machine's energy state on stdout and exits:
battery level, charging state, power draw, voltage, runtime estimate, drain
rate, temperature, health and cycles; CPU load per core, frequency, package
temperature and load averages; memory use; and the processes with the biggest
energy impact.

Everything is read from /sys and /proc, so it needs no dependencies and never
touches the network. `--watch` keeps printing a snapshot every N seconds and
`--process-interval` throttles the more expensive /proc process scan.
"""

import glob
import json
import os
import re
import subprocess
import sys
import time

CLK_TCK = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else 100
SAMPLE_SECONDS = 0.35
TOP_PROCESSES = 8

# Common process names we care about, folded to one readable label so the
# hundred helper processes behind a browser are not a hundred rows.
ALIASES = {
    "chrome": "chrome",
    "chromium": "chromium",
    "firefox": "firefox",
    "brave": "brave",
    "code": "code",
    "code-insiders": "code",
    "codium": "code",
    "electron": "electron",
    "discord": "discord",
    "spotify": "spotify",
    "slack": "slack",
    "obs": "obs",
    "obsidian": "obsidian",
    "kitty": "kitty",
    "alacritty": "alacritty",
    "foot": "foot",
    "ghostty": "ghostty",
    "konsole": "konsole",
    "tmux": "tmux",
    "node": "node",
    "python3": "python",
    "python": "python",
    "java": "java",
    "docker": "docker",
    "systemd": "systemd",
    "gnome-shell": "gnome-shell",
    "Hyprland": "hyprland",
    "hyprland": "hyprland",
    "quickshell": "quickshell",
    "Xwayland": "xwayland",
    "pipewire": "pipewire",
    "wireplumber": "wireplumber",
    "mpv": "mpv",
    "vlc": "vlc",
    "steam": "steam",
    "gamescope": "gamescope",
}


def read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            return handle.read().strip()
    except OSError:
        return None


def as_float(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def power_supply_paths(supply_type):
    """Every supply of a kind, by the `type` file rather than by its name."""
    paths = []
    for path in glob.glob("/sys/class/power_supply/*"):
        if (read_text(path + "/type") or "").lower() == supply_type:
            paths.append(path)
    return sorted(paths)


def battery_temperature(path):
    raw = as_float(read_text(path + "/temp"))
    if raw is not None:
        # The power-supply class reports tenths of a degree.
        return round(raw / 10.0, 1) if abs(raw) > 200 else round(raw, 1)
    # Some laptops only expose it through the battery's own hwmon node.
    name = os.path.basename(path)
    for hwmon in glob.glob("/sys/class/hwmon/hwmon*"):
        if read_text(hwmon + "/name") != name:
            continue
        for sensor in sorted(glob.glob(hwmon + "/temp*_input")):
            value = as_float(read_text(sensor))
            if value is not None:
                return round(value / 1000.0, 1)
    return None


def parse_upower_time(text):
    """Turn UPower's '1.5 hours' / '35.0 minutes' into hours."""
    hours = 0.0
    found = False
    for pattern, scale in ((r"([0-9]+(?:\.[0-9]+)?)\s*hour", 1.0),
                           (r"([0-9]+(?:\.[0-9]+)?)\s*minute", 1.0 / 60.0),
                           (r"([0-9]+(?:\.[0-9]+)?)\s*second", 1.0 / 3600.0)):
        match = re.search(pattern, text or "")
        if match:
            hours += float(match.group(1)) * scale
            found = True
    return hours if found else None


def upower_battery():
    """Power rate from UPower for firmware that hides sysfs current/power.

    Some laptop ECs (HP in particular) return ENODEV for current_now and
    power_now even though UPower tracks the rate itself, so use UPower as a
    last-resort fallback when sysfs has no reading.
    """
    try:
        devices = subprocess.run(["upower", "-e"], capture_output=True,
                                 text=True, timeout=1.5).stdout.splitlines()
    except (OSError, subprocess.SubprocessError):
        return None
    for device in devices:
        if "battery" not in device:
            continue
        try:
            info = subprocess.run(["upower", "-i", device], capture_output=True,
                                  text=True, timeout=1.5).stdout
        except (OSError, subprocess.SubprocessError):
            continue
        rate = None
        hours = None
        for line in info.splitlines():
            key, _, value = line.strip().partition(":")
            value = value.strip()
            if key == "energy-rate" and value:
                parsed = as_float(value.split()[0])
                if parsed and parsed > 0:
                    rate = parsed
            elif key in ("time to empty", "time to full") and value:
                hours = parse_upower_time(value)
        if rate is not None:
            return {"watts": rate, "hours": hours}
    return None


def adapter_info():
    for path in power_supply_paths("mains") + power_supply_paths("usb"):
        online = read_text(path + "/online")
        if online is None:
            continue
        return {
            "online": online == "1",
            "name": read_text(path + "/model_name") or os.path.basename(path),
        }
    return {"online": False, "name": ""}


def read_battery():
    batteries = power_supply_paths("battery")
    adapter = adapter_info()
    if not batteries:
        return {
            "present": False,
            "percent": 0.0,
            "charging": False,
            "status": "no battery",
            "watts": 0.0,
            "volts": 0.0,
            "amps": 0.0,
            "hours_left": None,
            "hours_to_full": None,
            "drain_per_hour": None,
            "cycles": 0,
            "health": None,
            "temperature": None,
            "adapter": adapter,
        }

    percent = 0.0
    watts = 0.0
    volts = 0.0
    amps = 0.0
    energy = 0.0
    energy_full = 0.0
    energy_design = 0.0
    charging = False
    status = "unknown"
    cycles = 0
    temperature = None

    for path in batteries:
        capacity = as_float(read_text(path + "/capacity"))
        if capacity is not None:
            percent = max(percent, capacity)

        state = (read_text(path + "/status") or "").lower()
        if state in ("charging", "full"):
            charging = True
        if state:
            status = state

        voltage = as_float(read_text(path + "/voltage_now")) or 0.0  # microvolts
        power_now = as_float(read_text(path + "/power_now"))  # microwatts
        current_now = as_float(read_text(path + "/current_now"))  # microamps
        if voltage:
            volts = max(volts, voltage / 1e6)
        if current_now is not None:
            amps = current_now / 1e6
        if power_now is not None:
            watts += power_now / 1e6
        elif current_now is not None:
            watts += abs(current_now) * voltage / 1e12

        charge_now = as_float(read_text(path + "/charge_now"))
        charge_full = as_float(read_text(path + "/charge_full"))
        charge_design = as_float(read_text(path + "/charge_full_design"))
        energy_now = as_float(read_text(path + "/energy_now"))
        energy_max = as_float(read_text(path + "/energy_full"))
        energy_design_max = as_float(read_text(path + "/energy_full_design"))

        if charge_now is not None and voltage:
            energy += charge_now * voltage / 1e12
        elif energy_now is not None:
            energy += energy_now / 1e6
        if charge_full is not None and voltage:
            energy_full += charge_full * voltage / 1e12
        elif energy_max is not None:
            energy_full += energy_max / 1e6
        if charge_design is not None and voltage:
            energy_design += charge_design * voltage / 1e12
        elif energy_design_max is not None:
            energy_design += energy_design_max / 1e6

        cycle_count = as_float(read_text(path + "/cycle_count"))
        if cycle_count:
            cycles = max(cycles, int(cycle_count))

        if temperature is None:
            temperature = battery_temperature(path)

    # Firmware that hides current_now/power_now can still report the rate via
    # UPower; fall back to it so power draw and runtime are not stuck at zero.
    upower_hours = None
    if watts <= 0.01:
        fallback = upower_battery()
        if fallback:
            watts = fallback["watts"]
            upower_hours = fallback["hours"]
    if amps <= 0.0 and volts > 0 and watts > 0:
        amps = watts / volts

    hours_left = None
    hours_to_full = None
    drain_per_hour = None
    if watts > 0.2:
        if charging:
            if energy_full > energy:
                hours_to_full = (energy_full - energy) / watts
        else:
            if energy > 0:
                hours_left = energy / watts
            if energy_full > 0:
                drain_per_hour = watts / energy_full * 100.0
    if upower_hours:
        if charging and hours_to_full is None:
            hours_to_full = upower_hours
        elif not charging and hours_left is None:
            hours_left = upower_hours

    health = None
    if energy_design > 0 and energy_full > 0:
        health = min(1.0, energy_full / energy_design)

    return {
        "present": True,
        "percent": round(percent, 1),
        "charging": charging,
        "status": status,
        "watts": round(watts, 1),
        "volts": round(volts, 2),
        "amps": round(amps, 2),
        "hours_left": round(hours_left, 2) if hours_left else None,
        "hours_to_full": round(hours_to_full, 2) if hours_to_full else None,
        "drain_per_hour": round(drain_per_hour, 1) if drain_per_hour else None,
        "cycles": cycles,
        "health": round(health, 3) if health else None,
        "temperature": temperature,
        "adapter": adapter,
    }


def parse_cpu_line(line):
    parts = line.split()
    if len(parts) < 5:
        return None
    try:
        values = [int(v) for v in parts[1:]]
    except ValueError:
        return None
    idle = values[3] + (values[4] if len(values) > 4 else 0)
    return sum(values), idle


def cpu_snapshot():
    total = None
    cores = []
    for line in (read_text("/proc/stat") or "").splitlines():
        key = line.split(" ", 1)[0]
        if key == "cpu":
            total = parse_cpu_line(line)
        elif key.startswith("cpu") and key[3:].isdigit():
            parsed = parse_cpu_line(line)
            if parsed:
                cores.append(parsed)
    return total, cores


def busy_percent(first, second):
    if not first or not second:
        return 0.0
    total = second[0] - first[0]
    idle = second[1] - first[1]
    if total <= 0:
        return 0.0
    return max(0.0, min(100.0, (1.0 - idle / total) * 100.0))


def cpu_frequency():
    samples = []
    for path in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"):
        value = as_float(read_text(path))
        if value:
            samples.append(value / 1000.0)
    if not samples:
        average = as_float(read_text("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_avg_freq"))
        if average:
            samples.append(average / 1000.0)
    if not samples:
        return None, None
    maximum = as_float(read_text("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq"))
    return round(sum(samples) / len(samples)), (round(maximum / 1000.0) if maximum else None)


def cpu_temperature():
    # The package sensor is the number a laptop user means by "CPU temp".
    for hwmon in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        if read_text(hwmon + "/name") not in ("coretemp", "k10temp", "zenpower", "cpu_thermal"):
            continue
        for label_path in sorted(glob.glob(hwmon + "/temp*_label")):
            if "package" in (read_text(label_path) or "").lower():
                value = as_float(read_text(label_path.replace("_label", "_input")))
                if value is not None:
                    return round(value / 1000.0, 1)
        value = as_float(read_text(hwmon + "/temp1_input"))
        if value is not None:
            return round(value / 1000.0, 1)
    for zone in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
        if read_text(zone + "/type") in ("x86_pkg_temp", "cpu-thermal"):
            value = as_float(read_text(zone + "/temp"))
            if value is not None:
                return round(value / 1000.0, 1) if value > 1000 else round(value, 1)
    return None


def cpu_model():
    for line in (read_text("/proc/cpuinfo") or "").splitlines():
        if line.startswith("model name"):
            return line.split(":", 1)[1].strip()
    return ""


def process_sample():
    """One pass over /proc: cpu ticks and resident pages per process."""
    out = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        stat = read_text("/proc/%d/stat" % pid)
        if not stat:
            continue
        # comm may hold spaces and parentheses; the state follows the last ')'.
        close = stat.rfind(")")
        open_paren = stat.find("(")
        if close < 0 or open_paren < 0:
            continue
        comm = stat[open_paren + 1:close]
        if not comm or comm.startswith("["):
            continue
        fields = stat[close + 2:].split()
        if len(fields) < 22:
            continue
        try:
            ticks = int(fields[11]) + int(fields[12])
        except (ValueError, IndexError):
            continue
        statm = read_text("/proc/%d/statm" % pid)
        rss_pages = 0
        if statm:
            parts = statm.split()
            if len(parts) > 1:
                try:
                    rss_pages = int(parts[1])
                except ValueError:
                    rss_pages = 0
        out[pid] = (comm, ticks, rss_pages)
    return out


def read_processes():
    first = process_sample()
    time.sleep(SAMPLE_SECONDS)
    second = process_sample()

    page_size = os.sysconf("SC_PAGE_SIZE") if hasattr(os, "sysconf") else 4096
    cores = os.cpu_count() or 1
    window = SAMPLE_SECONDS * CLK_TCK

    grouped = {}
    for pid, (comm, ticks, rss) in second.items():
        before = first.get(pid)
        delta = ticks - before[1] if before else 0
        cpu = max(0.0, delta / window * 100.0)
        name = ALIASES.get(comm, comm)
        bucket = grouped.get(name)
        if bucket is None:
            bucket = {"name": name, "cpu": 0.0, "memory": 0.0, "pids": 0}
            grouped[name] = bucket
        bucket["cpu"] += cpu
        bucket["memory"] += rss * page_size
        bucket["pids"] += 1

    rows = list(grouped.values())
    for row in rows:
        row["cpu"] = round(min(100.0 * cores, row["cpu"]), 1)
        row["memory"] = round(row["memory"] / (1024 * 1024), 1)
        row["impact"] = round(row["cpu"] + row["memory"] * 0.05, 1)

    rows.sort(key=lambda r: (r["impact"], r["cpu"], r["memory"]), reverse=True)
    rows = [r for r in rows if r["impact"] > 0.05][:TOP_PROCESSES]

    peak = max([r["impact"] for r in rows] or [1.0])
    for row in rows:
        row["share"] = round(row["impact"] / peak, 3)
    return rows


def read_memory():
    data = {}
    for line in (read_text("/proc/meminfo") or "").splitlines():
        key, _, rest = line.partition(":")
        value = as_float(rest.strip().split(" ")[0]) if rest else None
        if value is not None:
            data[key] = value
    total = data.get("MemTotal", 0.0)
    available = data.get("MemAvailable", 0.0)
    if not total:
        return {"used": 0.0, "total": 0.0, "percent": 0.0}
    used = max(0.0, (total - available) / 1024.0 / 1024.0)
    total_gb = total / 1024.0 / 1024.0
    return {
        "used": round(used, 1),
        "total": round(total_gb, 1),
        "percent": round((total - available) / total * 100.0, 1),
    }


def snapshot(processes=None, scan_processes=True):
    first_total, first_cores = cpu_snapshot()
    if scan_processes:
        processes = read_processes()
    else:
        # Keep the CPU sampling window the same when the process list is
        # skipped, so load readings stay comparable between ticks.
        time.sleep(SAMPLE_SECONDS)
    second_total, second_cores = cpu_snapshot()

    per_core = [round(busy_percent(first_cores[i] if i < len(first_cores) else None,
                                   second_cores[i] if i < len(second_cores) else None), 1)
                for i in range(len(second_cores))]
    frequency, max_frequency = cpu_frequency()
    load = (read_text("/proc/loadavg") or "").split()

    return {
        "battery": read_battery(),
        "cpu": {
            "percent": round(busy_percent(first_total, second_total), 1),
            "per_core": per_core,
            "cores": len(per_core) or (os.cpu_count() or 1),
            "freq_mhz": frequency,
            "max_mhz": max_frequency,
            "temperature": cpu_temperature(),
            "model": cpu_model(),
            "one": as_float(load[0]) if len(load) > 0 else 0.0,
            "five": as_float(load[1]) if len(load) > 1 else 0.0,
            "fifteen": as_float(load[2]) if len(load) > 2 else 0.0,
        },
        "memory": read_memory(),
        "processes": processes,
        "timestamp": int(time.time()),
    }


def main():
    watch = "--watch" in sys.argv
    interval = 5
    process_interval = 3
    for arg in sys.argv[1:]:
        if arg.startswith("--interval="):
            try:
                interval = max(1, int(arg.split("=", 1)[1]))
            except ValueError:
                interval = 5
        elif arg.startswith("--process-interval="):
            try:
                process_interval = max(1, int(arg.split("=", 1)[1]))
            except ValueError:
                process_interval = 3

    processes = []
    last_process_scan = 0.0
    while True:
        try:
            now = time.monotonic()
            scan_processes = (now - last_process_scan) >= process_interval
            if scan_processes:
                last_process_scan = now
            data = snapshot(processes, scan_processes)
            processes = data.get("processes", processes)
            sys.stdout.write(json.dumps(data) + "\n")
            sys.stdout.flush()
        except Exception as error:  # never leave the widget without data
            sys.stdout.write(json.dumps({"error": str(error)}) + "\n")
            sys.stdout.flush()
        if not watch:
            return 0
        time.sleep(interval)


if __name__ == "__main__":
    sys.exit(main())
