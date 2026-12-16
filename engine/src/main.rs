//! Jolt Pixel engine (native Rust sampler).
//!
//! Prints one JSON snapshot of the machine's energy state on stdout and exits:
//! battery level, charging state, power draw, voltage, runtime estimate, drain
//! rate, temperature, health and cycles; CPU load per core, frequency, package
//! temperature and load averages; memory use; and the processes with the
//! biggest energy impact.
//!
//! Everything is read from /sys and /proc, so it needs no dependencies and
//! never touches the network. `--watch` keeps printing a snapshot every N
//! seconds and `--process-interval` throttles the more expensive /proc scan.
//!
//! Mirrors bin/jolt-engine.py; the Python engine stays as a fallback for
//! machines where the bundled binary cannot run.

use std::cmp::Ordering;
use std::collections::HashMap;
use std::env;
use std::fmt::Write as FmtWrite;
use std::fs;
use std::io::{self, Read, Write as IoWrite};
use std::path::Path;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const SAMPLE_SECONDS: f64 = 0.35;
const TOP_PROCESSES: usize = 8;

extern "C" {
    fn sysconf(name: i32) -> i64;
}

// glibc Linux sysconf names.
const SC_CLK_TCK: i32 = 2;
const SC_PAGESIZE: i32 = 30;
const SC_NPROCESSORS_ONLN: i32 = 84;

fn sc_clk_tck() -> f64 {
    let value = unsafe { sysconf(SC_CLK_TCK) };
    if value > 0 {
        value as f64
    } else {
        100.0
    }
}

fn page_size() -> i64 {
    let value = unsafe { sysconf(SC_PAGESIZE) };
    if value > 0 {
        value
    } else {
        4096
    }
}

fn cpu_count() -> usize {
    let value = unsafe { sysconf(SC_NPROCESSORS_ONLN) };
    if value > 0 {
        value as usize
    } else {
        thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(1)
    }
}

fn read_text<P: AsRef<Path>>(path: P) -> Option<String> {
    fs::read(path)
        .ok()
        .map(|bytes| String::from_utf8_lossy(&bytes).trim().to_string())
}

fn as_float(value: &str) -> Option<f64> {
    match value.trim().parse::<f64>() {
        Ok(parsed) if parsed.is_finite() => Some(parsed),
        _ => None,
    }
}

fn round_to(value: f64, decimals: i32) -> f64 {
    if !value.is_finite() {
        return 0.0;
    }
    let factor = 10f64.powi(decimals);
    let rounded = (value * factor).round() / factor;
    if rounded == 0.0 {
        0.0
    } else {
        rounded
    }
}

fn dir_names(path: &str) -> Vec<String> {
    let mut names = Vec::new();
    if let Ok(entries) = fs::read_dir(path) {
        for entry in entries.flatten() {
            if let Some(name) = entry.file_name().to_str() {
                names.push(name.to_string());
            }
        }
    }
    names.sort();
    names
}

fn aliased(name: &str) -> &str {
    match name {
        "chrome" => "chrome",
        "chromium" => "chromium",
        "firefox" => "firefox",
        "brave" => "brave",
        "code" => "code",
        "code-insiders" => "code",
        "codium" => "code",
        "electron" => "electron",
        "discord" => "discord",
        "spotify" => "spotify",
        "slack" => "slack",
        "obs" => "obs",
        "obsidian" => "obsidian",
        "kitty" => "kitty",
        "alacritty" => "alacritty",
        "foot" => "foot",
        "ghostty" => "ghostty",
        "konsole" => "konsole",
        "tmux" => "tmux",
        "node" => "node",
        "python3" => "python",
        "python" => "python",
        "java" => "java",
        "docker" => "docker",
        "systemd" => "systemd",
        "gnome-shell" => "gnome-shell",
        "Hyprland" => "hyprland",
        "hyprland" => "hyprland",
        "quickshell" => "quickshell",
        "Xwayland" => "xwayland",
        "pipewire" => "pipewire",
        "wireplumber" => "wireplumber",
        "mpv" => "mpv",
        "vlc" => "vlc",
        "steam" => "steam",
        "gamescope" => "gamescope",
        other => other,
    }
}

fn power_supply_paths(supply_type: &str) -> Vec<String> {
    let mut paths = Vec::new();
    for name in dir_names("/sys/class/power_supply") {
        let path = format!("/sys/class/power_supply/{}", name);
        let kind = read_text(format!("{}/type", path))
            .unwrap_or_default()
            .to_lowercase();
        if kind == supply_type {
            paths.push(path);
        }
    }
    paths.sort();
    paths
}

fn battery_temperature(path: &str) -> Option<f64> {
    if let Some(raw) = read_text(format!("{}/temp", path)).and_then(|v| as_float(&v)) {
        // The power-supply class reports tenths of a degree.
        return Some(if raw.abs() > 200.0 {
            round_to(raw / 10.0, 1)
        } else {
            round_to(raw, 1)
        });
    }
    // Some laptops only expose it through the battery's own hwmon node.
    let name = Path::new(path).file_name()?.to_str()?.to_string();
    let hwmons: Vec<String> = dir_names("/sys/class/hwmon")
        .into_iter()
        .filter(|n| n.starts_with("hwmon"))
        .collect();
    for hwmon in hwmons {
        let base = format!("/sys/class/hwmon/{}", hwmon);
        if read_text(format!("{}/name", base)).as_deref() != Some(name.as_str()) {
            continue;
        }
        let sensors: Vec<String> = dir_names(&base)
            .into_iter()
            .filter(|n| n.starts_with("temp") && n.ends_with("_input"))
            .collect();
        for sensor in sensors {
            if let Some(value) =
                read_text(format!("{}/{}", base, sensor)).and_then(|v| as_float(&v))
            {
                return Some(round_to(value / 1000.0, 1));
            }
        }
    }
    None
}

/// Turn UPower's "1.5 hours" / "35.0 minutes" into hours.
fn parse_upower_time(text: &str) -> Option<f64> {
    let bytes = text.as_bytes();
    let mut hours = 0.0;
    let mut found = false;
    for (keyword, scale) in [
        ("hour", 1.0),
        ("minute", 1.0 / 60.0),
        ("second", 1.0 / 3600.0),
    ] {
        let mut search_from = 0usize;
        while let Some(relative) = text.get(search_from..).and_then(|s| s.find(keyword)) {
            let index = search_from + relative;
            let mut end = index;
            while end > 0 && bytes[end - 1].is_ascii_whitespace() {
                end -= 1;
            }
            let mut start = end;
            while start > 0 && (bytes[start - 1].is_ascii_digit() || bytes[start - 1] == b'.') {
                start -= 1;
            }
            if start != end {
                if let Some(parsed) = text.get(start..end).and_then(|s| s.parse::<f64>().ok()) {
                    hours += parsed * scale;
                    found = true;
                    break;
                }
            }
            search_from = index + keyword.len();
        }
    }
    if found {
        Some(hours)
    } else {
        None
    }
}

fn run_with_timeout(program: &str, args: &[&str], timeout_ms: u64) -> Option<String> {
    let mut child = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let stdout = child.stdout.take()?;
    let reader = thread::spawn(move || {
        let mut handle = stdout;
        let mut buf = Vec::new();
        let _ = handle.read_to_end(&mut buf);
        buf
    });
    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    let mut timed_out = false;
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    timed_out = true;
                    break;
                }
                thread::sleep(Duration::from_millis(5));
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                timed_out = true;
                break;
            }
        }
    }
    if timed_out {
        let _ = reader.join();
        return None;
    }
    let bytes = reader.join().unwrap_or_default();
    Some(String::from_utf8_lossy(&bytes).to_string())
}

/// Power rate from UPower for firmware that hides sysfs current/power.
fn upower_battery() -> Option<(f64, Option<f64>)> {
    let devices = run_with_timeout("upower", &["-e"], 1500)?;
    for device in devices.lines() {
        if !device.contains("battery") {
            continue;
        }
        let Some(info) = run_with_timeout("upower", &["-i", device], 1500) else {
            continue;
        };
        let mut rate: Option<f64> = None;
        let mut hours: Option<f64> = None;
        for line in info.lines() {
            let trimmed = line.trim();
            let Some((key, value)) = trimmed.split_once(':') else {
                continue;
            };
            let value = value.trim();
            if key == "energy-rate" && !value.is_empty() {
                if let Some(parsed) = value.split_whitespace().next().and_then(as_float) {
                    if parsed > 0.0 {
                        rate = Some(parsed);
                    }
                }
            } else if (key == "time to empty" || key == "time to full") && !value.is_empty() {
                hours = parse_upower_time(value);
            }
        }
        if let Some(watts) = rate {
            return Some((watts, hours));
        }
    }
    None
}

struct Adapter {
    online: bool,
    name: String,
}

fn adapter_info() -> Adapter {
    let mut paths = power_supply_paths("mains");
    paths.extend(power_supply_paths("usb"));
    for path in paths {
        let Some(online) = read_text(format!("{}/online", path)) else {
            continue;
        };
        let name = read_text(format!("{}/model_name", path))
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| {
                Path::new(&path)
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or("")
                    .to_string()
            });
        return Adapter {
            online: online == "1",
            name,
        };
    }
    Adapter {
        online: false,
        name: String::new(),
    }
}

struct Battery {
    present: bool,
    percent: f64,
    charging: bool,
    status: String,
    watts: f64,
    volts: f64,
    amps: f64,
    hours_left: Option<f64>,
    hours_to_full: Option<f64>,
    drain_per_hour: Option<f64>,
    cycles: i64,
    health: Option<f64>,
    temperature: Option<f64>,
    adapter: Adapter,
}

fn read_battery() -> Battery {
    let batteries = power_supply_paths("battery");
    let adapter = adapter_info();
    if batteries.is_empty() {
        return Battery {
            present: false,
            percent: 0.0,
            charging: false,
            status: "no battery".to_string(),
            watts: 0.0,
            volts: 0.0,
            amps: 0.0,
            hours_left: None,
            hours_to_full: None,
            drain_per_hour: None,
            cycles: 0,
            health: None,
            temperature: None,
            adapter,
        };
    }

    let mut percent = 0.0f64;
    let mut watts = 0.0f64;
    let mut volts = 0.0f64;
    let mut amps = 0.0f64;
    let mut energy = 0.0f64;
    let mut energy_full = 0.0f64;
    let mut energy_design = 0.0f64;
    let mut charging = false;
    let mut status = "unknown".to_string();
    let mut cycles = 0i64;
    let mut temperature: Option<f64> = None;

    for path in &batteries {
        let capacity = read_text(format!("{}/capacity", path)).and_then(|v| as_float(&v));
        if let Some(capacity) = capacity {
            percent = percent.max(capacity);
        }

        let state = read_text(format!("{}/status", path))
            .unwrap_or_default()
            .to_lowercase();
        if state == "charging" || state == "full" {
            charging = true;
        }
        if !state.is_empty() {
            status = state;
        }

        let voltage = read_text(format!("{}/voltage_now", path))
            .and_then(|v| as_float(&v))
            .unwrap_or(0.0);
        let power_now = read_text(format!("{}/power_now", path)).and_then(|v| as_float(&v));
        let current_now = read_text(format!("{}/current_now", path)).and_then(|v| as_float(&v));
        if voltage != 0.0 {
            volts = volts.max(voltage / 1_000_000.0);
        }
        if let Some(current) = current_now {
            amps = current / 1_000_000.0;
        }
        if let Some(power) = power_now {
            watts += power / 1_000_000.0;
        } else if let Some(current) = current_now {
            watts += current.abs() * voltage / 1_000_000_000_000.0;
        }

        let charge_now =
            read_text(format!("{}/charge_now", path)).and_then(|v| as_float(&v));
        let charge_full =
            read_text(format!("{}/charge_full", path)).and_then(|v| as_float(&v));
        let charge_design =
            read_text(format!("{}/charge_full_design", path)).and_then(|v| as_float(&v));
        let energy_now =
            read_text(format!("{}/energy_now", path)).and_then(|v| as_float(&v));
        let energy_max =
            read_text(format!("{}/energy_full", path)).and_then(|v| as_float(&v));
        let energy_design_max =
            read_text(format!("{}/energy_full_design", path)).and_then(|v| as_float(&v));

        if let Some(now) = charge_now {
            if voltage != 0.0 {
                energy += now * voltage / 1_000_000_000_000.0;
            } else if let Some(now) = energy_now {
                energy += now / 1_000_000.0;
            }
        } else if let Some(now) = energy_now {
            energy += now / 1_000_000.0;
        }
        if let Some(full) = charge_full {
            if voltage != 0.0 {
                energy_full += full * voltage / 1_000_000_000_000.0;
            } else if let Some(full) = energy_max {
                energy_full += full / 1_000_000.0;
            }
        } else if let Some(full) = energy_max {
            energy_full += full / 1_000_000.0;
        }
        if let Some(design) = charge_design {
            if voltage != 0.0 {
                energy_design += design * voltage / 1_000_000_000_000.0;
            } else if let Some(design) = energy_design_max {
                energy_design += design / 1_000_000.0;
            }
        } else if let Some(design) = energy_design_max {
            energy_design += design / 1_000_000.0;
        }

        if let Some(count) = read_text(format!("{}/cycle_count", path)).and_then(|v| as_float(&v))
        {
            if count != 0.0 {
                cycles = cycles.max(count as i64);
            }
        }

        if temperature.is_none() {
            temperature = battery_temperature(path);
        }
    }

    // Firmware that hides current_now/power_now can still report the rate via
    // UPower; fall back to it so power draw and runtime are not stuck at zero.
    let mut upower_hours: Option<f64> = None;
    if watts <= 0.01 {
        if let Some((fallback_watts, fallback_hours)) = upower_battery() {
            watts = fallback_watts;
            upower_hours = fallback_hours;
        }
    }
    if amps <= 0.0 && volts > 0.0 && watts > 0.0 {
        amps = watts / volts;
    }

    let mut hours_left: Option<f64> = None;
    let mut hours_to_full: Option<f64> = None;
    let mut drain_per_hour: Option<f64> = None;
    if watts > 0.2 {
        if charging {
            if energy_full > energy {
                hours_to_full = Some((energy_full - energy) / watts);
            }
        } else {
            if energy > 0.0 {
                hours_left = Some(energy / watts);
            }
            if energy_full > 0.0 {
                drain_per_hour = Some(watts / energy_full * 100.0);
            }
        }
    }
    if let Some(hours) = upower_hours.filter(|h| *h != 0.0) {
        if charging && hours_to_full.is_none() {
            hours_to_full = Some(hours);
        } else if !charging && hours_left.is_none() {
            hours_left = Some(hours);
        }
    }

    let health = if energy_design > 0.0 && energy_full > 0.0 {
        let ratio = (energy_full / energy_design).min(1.0);
        if ratio != 0.0 {
            Some(round_to(ratio, 3))
        } else {
            None
        }
    } else {
        None
    };

    let rounded_value = |value: Option<f64>, decimals: i32| -> Option<f64> {
        value.and_then(|v| {
            if v != 0.0 && v.is_finite() {
                Some(round_to(v, decimals))
            } else {
                None
            }
        })
    };

    Battery {
        present: true,
        percent: round_to(percent, 1),
        charging,
        status,
        watts: round_to(watts, 1),
        volts: round_to(volts, 2),
        amps: round_to(amps, 2),
        hours_left: rounded_value(hours_left, 2),
        hours_to_full: rounded_value(hours_to_full, 2),
        drain_per_hour: rounded_value(drain_per_hour, 1),
        cycles,
        health: rounded_value(health, 3),
        temperature,
        adapter,
    }
}

#[derive(Clone, Copy)]
struct CpuTimes {
    total: i128,
    idle: i128,
}

fn parse_cpu_line(line: &str) -> Option<CpuTimes> {
    let parts: Vec<&str> = line.split_whitespace().collect();
    if parts.len() < 5 {
        return None;
    }
    let mut values = Vec::with_capacity(parts.len() - 1);
    for part in &parts[1..] {
        values.push(part.parse::<i128>().ok()?);
    }
    let idle = values[3] + values.get(4).copied().unwrap_or(0);
    let total = values.iter().sum();
    Some(CpuTimes { total, idle })
}

fn cpu_snapshot() -> (Option<CpuTimes>, Vec<CpuTimes>) {
    let mut total = None;
    let mut cores = Vec::new();
    if let Some(stat) = read_text("/proc/stat") {
        for line in stat.lines() {
            let Some(key) = line.split_whitespace().next() else {
                continue;
            };
            if key == "cpu" {
                total = parse_cpu_line(line);
            } else if let Some(rest) = key.strip_prefix("cpu") {
                if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
                    if let Some(parsed) = parse_cpu_line(line) {
                        cores.push(parsed);
                    }
                }
            }
        }
    }
    (total, cores)
}

fn busy_percent(first: Option<CpuTimes>, second: Option<CpuTimes>) -> f64 {
    let (Some(first), Some(second)) = (first, second) else {
        return 0.0;
    };
    let total = second.total - first.total;
    let idle = second.idle - first.idle;
    if total <= 0 {
        return 0.0;
    }
    ((1.0 - idle as f64 / total as f64) * 100.0).clamp(0.0, 100.0)
}

fn cpu_frequency() -> (Option<i64>, Option<i64>) {
    let mut samples: Vec<f64> = Vec::new();
    let cpus: Vec<String> = dir_names("/sys/devices/system/cpu")
        .into_iter()
        .filter(|name| {
            name.strip_prefix("cpu")
                .and_then(|rest| rest.as_bytes().first().copied())
                .map(|b| b.is_ascii_digit())
                .unwrap_or(false)
        })
        .collect();
    for cpu in cpus {
        let path = format!(
            "/sys/devices/system/cpu/{}/cpufreq/scaling_cur_freq",
            cpu
        );
        if let Some(value) = read_text(path).and_then(|v| as_float(&v)) {
            if value != 0.0 {
                samples.push(value / 1000.0);
            }
        }
    }
    if samples.is_empty() {
        if let Some(average) =
            read_text("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_avg_freq")
                .and_then(|v| as_float(&v))
        {
            if average != 0.0 {
                samples.push(average / 1000.0);
            }
        }
    }
    if samples.is_empty() {
        return (None, None);
    }
    let frequency = (samples.iter().sum::<f64>() / samples.len() as f64).round() as i64;
    let maximum = read_text("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")
        .and_then(|v| as_float(&v))
        .filter(|v| *v != 0.0)
        .map(|v| (v / 1000.0).round() as i64);
    (Some(frequency), maximum)
}

fn cpu_temperature() -> Option<f64> {
    // The package sensor is the number a laptop user means by "CPU temp".
    let hwmons: Vec<String> = dir_names("/sys/class/hwmon")
        .into_iter()
        .filter(|n| n.starts_with("hwmon"))
        .collect();
    for hwmon in hwmons {
        let base = format!("/sys/class/hwmon/{}", hwmon);
        let name = read_text(format!("{}/name", base)).unwrap_or_default();
        if !matches!(
            name.as_str(),
            "coretemp" | "k10temp" | "zenpower" | "cpu_thermal"
        ) {
            continue;
        }
        let labels: Vec<String> = dir_names(&base)
            .into_iter()
            .filter(|n| n.starts_with("temp") && n.ends_with("_label"))
            .collect();
        for label in labels {
            let label_text = read_text(format!("{}/{}", base, label))
                .unwrap_or_default()
                .to_lowercase();
            if label_text.contains("package") {
                let input = label.replace("_label", "_input");
                if let Some(value) =
                    read_text(format!("{}/{}", base, input)).and_then(|v| as_float(&v))
                {
                    return Some(round_to(value / 1000.0, 1));
                }
            }
        }
        if let Some(value) = read_text(format!("{}/temp1_input", base)).and_then(|v| as_float(&v))
        {
            return Some(round_to(value / 1000.0, 1));
        }
    }
    let zones: Vec<String> = dir_names("/sys/class/thermal")
        .into_iter()
        .filter(|n| n.starts_with("thermal_zone"))
        .collect();
    for zone in zones {
        let base = format!("/sys/class/thermal/{}", zone);
        let kind = read_text(format!("{}/type", base)).unwrap_or_default();
        if kind == "x86_pkg_temp" || kind == "cpu-thermal" {
            if let Some(value) = read_text(format!("{}/temp", base)).and_then(|v| as_float(&v)) {
                return Some(if value > 1000.0 {
                    round_to(value / 1000.0, 1)
                } else {
                    round_to(value, 1)
                });
            }
        }
    }
    None
}

fn cpu_model() -> String {
    if let Some(info) = read_text("/proc/cpuinfo") {
        for line in info.lines() {
            if line.starts_with("model name") {
                if let Some((_, value)) = line.split_once(':') {
                    return value.trim().to_string();
                }
            }
        }
    }
    String::new()
}

/// One process row from /proc: name, CPU ticks and resident pages.
struct ProcSample {
    comm: String,
    ticks: i64,
    rss_pages: i64,
}

fn process_sample() -> HashMap<u32, ProcSample> {
    let mut out = HashMap::new();
    let Ok(entries) = fs::read_dir("/proc") else {
        return out;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        if !name.chars().all(|c| c.is_ascii_digit()) {
            continue;
        }
        let Ok(pid) = name.parse::<u32>() else {
            continue;
        };
        let Some(stat) = read_text(format!("/proc/{}/stat", pid)) else {
            continue;
        };
        let Some(close) = stat.rfind(')') else {
            continue;
        };
        let Some(open) = stat.find('(') else {
            continue;
        };
        if close <= open {
            continue;
        }
        let Some(comm) = stat.get(open + 1..close) else {
            continue;
        };
        if comm.is_empty() || comm.starts_with('[') {
            continue;
        }
        // comm may hold spaces and parentheses; everything after the last ")"
        // is the fixed field list. Field 24 (rss, resident pages) sits at
        // index 21 after the state field (field 3), so it needs no statm read.
        let rest = stat.get(close + 2..).unwrap_or("");
        let fields: Vec<&str> = rest.split_whitespace().collect();
        if fields.len() < 22 {
            continue;
        }
        let (Ok(utime), Ok(stime)) = (
            fields[11].parse::<i64>(),
            fields[12].parse::<i64>(),
        ) else {
            continue;
        };
        let rss_pages = fields[21].parse::<i64>().unwrap_or(0);
        out.insert(
            pid,
            ProcSample {
                comm: comm.to_string(),
                ticks: utime + stime,
                rss_pages,
            },
        );
    }
    out
}

#[derive(Clone)]
struct ProcRow {
    name: String,
    cpu: f64,
    memory: f64,
    pids: u32,
    impact: f64,
    share: f64,
}

struct ProcBucket {
    cpu: f64,
    memory: f64,
    pids: u32,
}

fn read_processes() -> Vec<ProcRow> {
    let first = process_sample();
    thread::sleep(Duration::from_secs_f64(SAMPLE_SECONDS));
    let second = process_sample();

    let page_size = page_size() as f64;
    let cores = cpu_count() as f64;
    let window = SAMPLE_SECONDS * sc_clk_tck();

    let mut grouped: HashMap<String, ProcBucket> = HashMap::new();
    for (pid, sample) in &second {
        let delta = first
            .get(pid)
            .map(|before| sample.ticks - before.ticks)
            .unwrap_or(0);
        let cpu = 0.0f64.max(delta as f64 / window * 100.0);
        let name = aliased(&sample.comm).to_string();
        let bucket = grouped.entry(name).or_insert(ProcBucket {
            cpu: 0.0,
            memory: 0.0,
            pids: 0,
        });
        bucket.cpu += cpu;
        bucket.memory += sample.rss_pages as f64 * page_size;
        bucket.pids += 1;
    }

    let mut rows: Vec<ProcRow> = grouped
        .into_iter()
        .map(|(name, bucket)| {
            let cpu = round_to((100.0 * cores).min(bucket.cpu), 1);
            let memory = round_to(bucket.memory / (1024.0 * 1024.0), 1);
            let impact = round_to(cpu + memory * 0.05, 1);
            ProcRow {
                name,
                cpu,
                memory,
                pids: bucket.pids,
                impact,
                share: 0.0,
            }
        })
        .collect();

    rows.sort_by(|a, b| {
        b.impact
            .partial_cmp(&a.impact)
            .unwrap_or(Ordering::Equal)
            .then_with(|| b.cpu.partial_cmp(&a.cpu).unwrap_or(Ordering::Equal))
            .then_with(|| b.memory.partial_cmp(&a.memory).unwrap_or(Ordering::Equal))
            .then_with(|| a.name.cmp(&b.name))
    });
    rows.retain(|r| r.impact > 0.05);
    rows.truncate(TOP_PROCESSES);

    let peak = rows
        .iter()
        .map(|r| r.impact)
        .reduce(|a, b| if b > a { b } else { a })
        .unwrap_or(1.0);
    for row in &mut rows {
        row.share = round_to(row.impact / peak, 3);
    }
    rows
}

struct Memory {
    used: f64,
    total: f64,
    percent: f64,
}

fn read_memory() -> Memory {
    let mut data: HashMap<String, f64> = HashMap::new();
    if let Some(meminfo) = read_text("/proc/meminfo") {
        for line in meminfo.lines() {
            let Some((key, rest)) = line.split_once(':') else {
                continue;
            };
            let value = if rest.is_empty() {
                None
            } else {
                rest.trim().split(' ').next().and_then(as_float)
            };
            if let Some(value) = value {
                data.insert(key.to_string(), value);
            }
        }
    }
    let total = data.get("MemTotal").copied().unwrap_or(0.0);
    let available = data.get("MemAvailable").copied().unwrap_or(0.0);
    if total == 0.0 {
        return Memory {
            used: 0.0,
            total: 0.0,
            percent: 0.0,
        };
    }
    let used = ((total - available) / 1024.0 / 1024.0).max(0.0);
    let total_gb = total / 1024.0 / 1024.0;
    Memory {
        used: round_to(used, 1),
        total: round_to(total_gb, 1),
        percent: round_to((total - available) / total * 100.0, 1),
    }
}

fn fmt_float(value: f64) -> String {
    if !value.is_finite() {
        return "null".to_string();
    }
    let mut text = format!("{}", value);
    if !text.contains('.') && !text.contains('e') && !text.contains('E') {
        text.push_str(".0");
    }
    text
}

fn fmt_opt(value: Option<f64>) -> String {
    match value {
        Some(v) => fmt_float(v),
        None => "null".to_string(),
    }
}

fn fmt_int_opt(value: Option<i64>) -> String {
    match value {
        Some(v) => v.to_string(),
        None => "null".to_string(),
    }
}

fn json_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for ch in text.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

impl Battery {
    fn write_json(&self, out: &mut String) {
        let _ = write!(
            out,
            "{{\"present\":{},\"percent\":{},\"charging\":{},\"status\":{},\"watts\":{},\"volts\":{},\"amps\":{},\"hours_left\":{},\"hours_to_full\":{},\"drain_per_hour\":{},\"cycles\":{},\"health\":{},\"temperature\":{},\"adapter\":{{\"online\":{},\"name\":{}}}}}",
            self.present,
            fmt_float(self.percent),
            self.charging,
            json_escape(&self.status),
            fmt_float(self.watts),
            fmt_float(self.volts),
            fmt_float(self.amps),
            fmt_opt(self.hours_left),
            fmt_opt(self.hours_to_full),
            fmt_opt(self.drain_per_hour),
            self.cycles,
            fmt_opt(self.health),
            fmt_opt(self.temperature),
            self.adapter.online,
            json_escape(&self.adapter.name)
        );
    }
}

struct Snapshot {
    battery: Battery,
    cpu_percent: f64,
    per_core: Vec<f64>,
    cores: usize,
    freq_mhz: Option<i64>,
    max_mhz: Option<i64>,
    temperature: Option<f64>,
    model: String,
    one: Option<f64>,
    five: Option<f64>,
    fifteen: Option<f64>,
    memory: Memory,
    processes: Vec<ProcRow>,
    timestamp: i64,
}

impl Snapshot {
    fn to_json(&self) -> String {
        let mut out = String::with_capacity(1024);
        out.push('{');
        out.push_str("\"battery\":");
        self.battery.write_json(&mut out);

        out.push_str(",\"cpu\":{");
        let _ = write!(out, "\"percent\":{},", fmt_float(self.cpu_percent));
        out.push_str("\"per_core\":[");
        for (i, value) in self.per_core.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str(&fmt_float(*value));
        }
        let _ = write!(
            out,
            "],\"cores\":{},\"freq_mhz\":{},\"max_mhz\":{},\"temperature\":{},\"model\":{},\"one\":{},\"five\":{},\"fifteen\":{}}}",
            self.cores,
            fmt_int_opt(self.freq_mhz),
            fmt_int_opt(self.max_mhz),
            fmt_opt(self.temperature),
            json_escape(&self.model),
            fmt_opt(self.one),
            fmt_opt(self.five),
            fmt_opt(self.fifteen)
        );

        out.push_str(",\"memory\":");
        let _ = write!(
            out,
            "{{\"used\":{},\"total\":{},\"percent\":{}}}",
            fmt_float(self.memory.used),
            fmt_float(self.memory.total),
            fmt_float(self.memory.percent)
        );

        out.push_str(",\"processes\":[");
        for (i, row) in self.processes.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push('{');
            let _ = write!(
                out,
                "\"name\":{},\"cpu\":{},\"memory\":{},\"pids\":{},\"impact\":{},\"share\":{}",
                json_escape(&row.name),
                fmt_float(row.cpu),
                fmt_float(row.memory),
                row.pids,
                fmt_float(row.impact),
                fmt_float(row.share)
            );
            out.push('}');
        }
        out.push(']');

        out.push_str(",\"timestamp\":");
        out.push_str(&self.timestamp.to_string());
        out.push('}');
        out
    }
}

fn snapshot(previous_processes: &[ProcRow], scan_processes: bool) -> Snapshot {
    let (first_total, first_cores) = cpu_snapshot();
    let processes = if scan_processes {
        read_processes()
    } else {
        // Keep the CPU sampling window the same when the process list is
        // skipped, so load readings stay comparable between ticks.
        thread::sleep(Duration::from_secs_f64(SAMPLE_SECONDS));
        previous_processes.to_vec()
    };
    let (second_total, second_cores) = cpu_snapshot();

    let per_core: Vec<f64> = (0..second_cores.len())
        .map(|i| {
            round_to(
                busy_percent(
                    first_cores.get(i).copied(),
                    second_cores.get(i).copied(),
                ),
                1,
            )
        })
        .collect();
    let (freq_mhz, max_mhz) = cpu_frequency();
    let load: Vec<String> = read_text("/proc/loadavg")
        .unwrap_or_default()
        .split_whitespace()
        .map(|s| s.to_string())
        .collect();
    let load_value = |i: usize| -> Option<f64> {
        if i < load.len() {
            as_float(&load[i])
        } else {
            Some(0.0)
        }
    };

    let cpu_percent = round_to(busy_percent(first_total, second_total), 1);
    let cores = if per_core.is_empty() {
        cpu_count()
    } else {
        per_core.len()
    };
    let temperature = cpu_temperature();
    let model = cpu_model();
    let one = load_value(0);
    let five = load_value(1);
    let fifteen = load_value(2);

    let battery = read_battery();
    let memory = read_memory();
    let timestamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);

    Snapshot {
        battery,
        cpu_percent,
        per_core,
        cores,
        freq_mhz,
        max_mhz,
        temperature,
        model,
        one,
        five,
        fifteen,
        memory,
        processes,
        timestamp,
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.iter().skip(1).any(|a| a == "--probe") {
        return;
    }

    let mut watch = false;
    let mut interval: i64 = 5;
    let mut process_interval: i64 = 3;
    for arg in &args[1..] {
        if arg == "--watch" {
            watch = true;
        } else if let Some(value) = arg.strip_prefix("--interval=") {
            match value.parse::<i64>() {
                Ok(parsed) => interval = parsed.max(1),
                Err(_) => interval = 5,
            }
        } else if let Some(value) = arg.strip_prefix("--process-interval=") {
            match value.parse::<i64>() {
                Ok(parsed) => process_interval = parsed.max(1),
                Err(_) => process_interval = 3,
            }
        }
    }

    let mut processes: Vec<ProcRow> = Vec::new();
    let mut last_process_scan: Option<Instant> = None;
    loop {
        let now = Instant::now();
        let scan_processes = match last_process_scan {
            None => true,
            Some(last) => now.duration_since(last) >= Duration::from_secs(process_interval as u64),
        };
        if scan_processes {
            last_process_scan = Some(now);
        }
        let data = snapshot(&processes, scan_processes);
        processes = data.processes.clone();
        let line = data.to_json();
        {
            let stdout = io::stdout();
            let mut lock = stdout.lock();
            if writeln!(lock, "{}", line).is_err() || lock.flush().is_err() {
                return;
            }
        }
        if !watch {
            return;
        }
        thread::sleep(Duration::from_secs(interval as u64));
    }
}
