import CryptoKit
import Darwin
import Foundation
import IOKit
import Metal
import SwiftUI

let missing = "Нет данных"
func unit(_ value: Double?, _ suffix: String, _ digits: Int = 0) -> String {
  guard let value, value.isFinite else { return "—" }
  return String(format: "%.*f", digits, value) + " " + suffix
}
func gib(_ bytes: Double?) -> String { unit(bytes.map { $0 / 1_073_741_824 }, "GiB", 1) }
func sys(_ name: String) -> String? {
  var size = 0
  guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
  var data = [CChar](repeating: 0, count: size)
  guard sysctlbyname(name, &data, &size, nil, 0) == 0 else { return nil }
  return String(cString: data)
}
func run(_ path: String, _ args: [String]) -> Data? {
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: path)
  p.arguments = args
  p.standardOutput = pipe
  p.standardError = FileHandle.nullDevice
  do { try p.run() } catch { return nil }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  return p.terminationStatus == 0 ? data : nil
}
func properties(_ type: String, keys: [String]) -> [[String: Any]] {
  var it: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(type), &it) == KERN_SUCCESS
  else { return [] }
  defer { IOObjectRelease(it) }
  var result = [[String: Any]]()
  while true {
    let item = IOIteratorNext(it)
    if item == 0 { break }
    var row = [String: Any]()
    for k in keys {
      if let v = IORegistryEntryCreateCFProperty(item, k as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue()
      {
        row[k] = v
      }
    }
    if type == "IOBlockStorageDriver" || type == "IOMedia" {
      for k in ["Protocol Characteristics", "Device Characteristics"] where row[k] == nil {
        if let v = IORegistryEntrySearchCFProperty(
          item, kIOServicePlane, k as CFString, kCFAllocatorDefault,
          IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively))
        {
          row[k] = v
        }
      }
    }
    IOObjectRelease(item)
    result.append(row)
  }
  return result
}
struct ModelSpec: Codable, Identifiable {
  let name: String, ids: [String], url: String, fields: [String: String]
  let configurations: [NotebookChip]?
  var id: String { ids.joined(separator: " ") }
}
struct Chip: Codable, Hashable, Identifiable {
  let name: String, cpu: Int, gpu: Int, ghz: Double?, score: Int?, multi: Int?, device: String?,
    url: String?
  var id: String { "\(name) · \(cpu) CPU / \(gpu) GPU" }
}
struct Peer: Codable, Identifiable {
  let name: String, score: Int
  var id: String { name }
}
struct Catalog: Codable {
  let models: [ModelSpec], chips: [Chip], cpuPeers: [Peer], gpuPeers: [Peer], multiPeers: [Peer],
    mobileGPU: [Peer]
  static let shared: Catalog = {
    guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
      let data = try? Data(contentsOf: url),
      let c = try? JSONDecoder().decode(Catalog.self, from: data)
    else {
      return Catalog(
        models: [], chips: [], cpuPeers: [], gpuPeers: [], multiPeers: [], mobileGPU: [])
    }
    return c
  }()
}
struct Machine {
  var model = sys("hw.model") ?? "", chip = sys("machdep.cpu.brand_string") ?? "",
    cpu = ProcessInfo.processInfo.processorCount, gpu: Int?
  var ram = Double(ProcessInfo.processInfo.physicalMemory)
  var disk: String?, capacity: Double?
  var health = [String: String]()
  var batteryHistory = "Нет локальных наблюдений"
  var spec: ModelSpec? { Catalog.shared.models.first { $0.ids.contains(model) } }
  var config: Chip? {
    Catalog.shared.chips.first { "Apple " + $0.name == chip && $0.cpu == cpu && $0.gpu == gpu }
  }
  mutating func detect() {
    if !CommandLine.arguments.contains("--check"),
      let machine = properties("IOPlatformExpertDevice", keys: ["IOPlatformUUID"]).first?[
        "IOPlatformUUID"] as? String,
      let serial = properties("AppleSmartBattery", keys: ["Serial"]).first?["Serial"] as? String,
      !machine.isEmpty, !serial.isEmpty
    {
      func hash(_ v: String) -> String {
        SHA256.hash(data: Data(v.utf8)).map { String(format: "%02x", $0) }.joined()
      }
      let key = "battery." + hash(machine)
      let previous = UserDefaults.standard.string(forKey: key)
      let observed = hash(serial)
      if let previous, previous != observed {
        UserDefaults.standard.set(Date(), forKey: key + ".changed")
      }
      if previous != observed { UserDefaults.standard.set(observed, forKey: key) }
      if let date = UserDefaults.standard.object(forKey: key + ".changed") as? Date {
        batteryHistory =
          "Идентификатор изменился · " + date.formatted(date: .numeric, time: .omitted)
      } else {
        batteryHistory =
          previous == nil ? "Первое наблюдение MMM" : "С первого наблюдения идентификатор тот же"
      }
    }

    for medium in properties("IOMedia", keys: ["Whole", "Size"])
    where medium["Whole"] as? Bool == true {
      let proto = medium["Protocol Characteristics"] as? [String: Any]
      let dev = medium["Device Characteristics"] as? [String: Any]
      if proto?["Physical Interconnect Location"] as? String == "Internal",
        let name = dev?["Product Name"] as? String, name.hasPrefix("APPLE SSD"),
        let size = medium["Size"] as? NSNumber
      {
        capacity = max(capacity ?? 0, size.doubleValue)
        disk = name
      }
    }
    if let data = run(
      "/usr/sbin/system_profiler",
      ["SPHardwareDataType", "SPDisplaysDataType", "SPNVMeDataType", "SPPowerDataType", "-json"]),
      let p = (try? JSONSerialization.jsonObject(with: data)) as? [String: [[String: Any]]]
    {
      if let h = p["SPHardwareDataType"]?.first {
        model = h["machine_model"] as? String ?? model
        chip = h["chip_type"] as? String ?? chip
      }
      if let h = p["SPPowerDataType"]?.compactMap({
        $0["sppower_battery_health_info"] as? [String: Any]
      }).first {
        if let v = h["sppower_battery_health"] as? String {
          health["Состояние macOS"] = v == "Good" ? "Нормальное" : v
        }
        if let v = h["sppower_battery_health_maximum_capacity"] as? String {
          health["Макс. ёмкость по macOS"] = v
        }
      }
      let display =
        p["SPDisplaysDataType"]?.first { $0["sppci_model"] as? String == chip }
        ?? p["SPDisplaysDataType"]?.first
      if let g = display?["sppci_cores"] { gpu = Int(String(describing: g)) }
      for group in p["SPNVMeDataType"] ?? [] {
        for dev in group["_items"] as? [[String: Any]] ?? []
        where (dev["_name"] as? String)?.hasPrefix("APPLE SSD") == true {
          disk = dev["_name"] as? String
          capacity = (dev["size_in_bytes"] as? NSNumber)?.doubleValue ?? capacity
        }
      }
    }
  }
}
struct ProcRow: Identifiable {
  let id: Int, name: String, executable: String, cpu: Double?, rss: Double
}
struct Temp: Identifiable {
  let id: String
  var now: Double, peak: Double, sum: Double, count: Int
  var group: String? {
    if id == "Аккумулятор" || id.hasPrefix("TB") { return "Аккумулятор" }
    if id.hasPrefix("Tp") { return "Процессор" }
    if id.hasPrefix("Tg") { return "Графика" }
    if id.hasPrefix("Tm") { return "Память" }
    return nil
  }
  var name: String {
    if id == "Аккумулятор" { return id }
    if let group { return "\(group) · \(id)" }
    if id.hasPrefix("HID · PMU") {
      return id.replacingOccurrences(of: "HID · PMU", with: "Контроллер питания ·")
    }
    return "Датчик · " + id
  }
  var average: Double { sum / Double(count) }
}
struct Sample {
  var cpu: Double?, gpu: Double?, used: Double?, gpuBytes: Double?, read: Double?, write: Double?
  var cached: Double?, swap: Double?
  var fans = [String: String](), battery = [String: String](), temps = [Temp](),
    processes = [ProcRow]()
}
func smcKey(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
func finite(_ n: Double) -> Double? { n.isFinite ? n : nil }
// Each Collector is confined to its owning serial queue or the synchronous self-check.
final class Collector: @unchecked Sendable {
  var previous: [String: (Double, Double)] = [:], lastTime: Double?, temperatures = [String: Temp]()
  private var processBaseline: [Int: (start: Int64, time: Double)] = [:]
  private var processTimestamp: Double?
  private var processNames: [String: String] = [:]
  func sample() -> Sample {
    var s = Sample()
    s.cpu = finite(mmm_cpu())
    s.used = finite(mmm_memory())
    s.cached = finite(mmm_memory_cached())
    s.swap = finite(mmm_swap_used())
    let gpu = properties("IOAccelerator", keys: ["PerformanceStatistics"]).compactMap {
      $0["PerformanceStatistics"] as? [String: Any]
    }.first
    s.gpu = (gpu?["Device Utilization %"] as? NSNumber)?.doubleValue
    s.gpuBytes = (gpu?["In use system memory"] as? NSNumber)?.doubleValue
    let now = ProcessInfo.processInfo.systemUptime
    // Only the internal physical storage driver. Each sample uses the same service identity.
    let drivers = properties(
      "IOBlockStorageDriver",
      keys: ["Statistics", "Protocol Characteristics", "Device Characteristics"])
    var counters = [String: (Double, Double)]()
    for d in drivers {
      let proto = d["Protocol Characteristics"] as? [String: Any]
      let device = d["Device Characteristics"] as? [String: Any]
      guard proto?["Physical Interconnect Location"] as? String == "Internal",
        let stats = d["Statistics"] as? [String: Any], let r = stats["Bytes (Read)"] as? NSNumber,
        let w = stats["Bytes (Write)"] as? NSNumber
      else { continue }
      let id = (device?["Product Name"] as? String) ?? "Internal"
      counters[id] = (r.doubleValue, w.doubleValue)
    }
    if let lastTime, now > lastTime, !counters.isEmpty,
      counters.keys.sorted() == previous.keys.sorted()
    {
      var r = 0.0
      var w = 0.0
      var valid = true
      for (k, v) in counters {
        if let p = previous[k] {
          valid = valid && v.0 >= p.0 && v.1 >= p.1
          r += v.0 - p.0
          w += v.1 - p.1
        }
      }
      if valid {
        s.read = r / (now - lastTime) / 1e6
        s.write = w / (now - lastTime) / 1e6
      }
    }
    previous = counters
    lastTime = now
    let keys = [
      "CycleCount", "Temperature", "DesignCapacity", "AppleRawMaxCapacity",
      "AppleRawCurrentCapacity", "MaxCapacity", "CurrentCapacity", "Voltage", "Amperage",
      "IsCharging", "ExternalConnected", "BatteryHealthMetric",
    ]
    if let b = properties("AppleSmartBattery", keys: keys).first {
      for (k, label, u) in [
        ("CycleCount", "Циклы", ""), ("DesignCapacity", "Проектная ёмкость", "mAh"),
        ("AppleRawMaxCapacity", "Полная ёмкость", "mAh"),
        ("AppleRawCurrentCapacity", "Остаток", "mAh"), ("Voltage", "Напряжение", "mV"),
        ("Amperage", "Ток", "mA"),
      ] {
        if let n = b[k] as? NSNumber { s.battery[label] = "\(n.int64Value) \(u)" }
      }
      if let cur = b["CurrentCapacity"] as? NSNumber, let max = b["MaxCapacity"] as? NSNumber,
        max.doubleValue > 0
      {
        s.battery["Заряд"] = unit(100 * cur.doubleValue / max.doubleValue, "%")
      }
      if let full = b["AppleRawMaxCapacity"] as? NSNumber,
        let design = b["DesignCapacity"] as? NSNumber, design.doubleValue > 0
      {
        s.battery["Полная / проектная"] = unit(full.doubleValue / design.doubleValue * 100, "%")
      }
      if let v = b["IsCharging"] as? Bool { s.battery["Заряжается"] = v ? "Да" : "Нет" }
      if let v = b["ExternalConnected"] as? Bool {
        s.battery["Адаптер подключён"] = v ? "Да" : "Нет"
      }
      if let t = b["Temperature"] as? NSNumber { record("Аккумулятор", t.doubleValue / 100, &s) }
    }
    if let readings = mmm_hid_temperatures() as? [String: Double] {
      for (key, value) in readings { record("HID · " + key, value, &s) }
    }
    for i in 0..<mmm_sensor_count() {
      let key = mmm_sensor_key(i)
      let v = mmm_smc(key)
      let bytes = (0..<4).map { UInt8(truncatingIfNeeded: key >> (24 - $0 * 8)) }
      if let name = String(bytes: bytes, encoding: .ascii) { record(name, v, &s) }
    }
    let fans = mmm_smc(smcKey("FNum"))
    if fans.isFinite && fans >= 0 && fans <= 10 {
      for i in 0..<Int(fans) {
        let v = finite(mmm_smc(smcKey("F\(i)Ac")))
        let max = finite(mmm_smc(smcKey("F\(i)Mx")))
        s.fans["Вентилятор \(i+1)"] = unit(v, "RPM") + " · макс. " + unit(max, "RPM")
      }
    }
    s.temps.sort { $0.now > $1.now }
    s.processes = readProcesses(at: now)
    return s
  }
  private func readProcesses(at now: Double) -> [ProcRow] {
    guard let rows = mmm_processes() as? [[Any]] else { return [] }
    let elapsed = processTimestamp.map { now - $0 } ?? 0
    var next: [Int: (start: Int64, time: Double)] = [:]
    let result: [ProcRow] = rows.compactMap { row in
      guard row.count == 5, let path = row[0] as? String, !path.isEmpty,
        let pid = (row[1] as? NSNumber)?.intValue, let rss = (row[2] as? NSNumber)?.doubleValue,
        let time = (row[3] as? NSNumber)?.doubleValue, let start = (row[4] as? NSNumber)?.int64Value
      else { return nil }
      next[pid] = (start, time)
      var cpu: Double?
      if let previous = processBaseline[pid], previous.start == start, elapsed > 0,
        time >= previous.time
      {
        cpu = (time - previous.time) / (elapsed * 1e9) * 100
      }
      let executable = URL(fileURLWithPath: path).lastPathComponent
      return ProcRow(
        id: pid, name: displayName(path: path, executable: executable), executable: executable,
        cpu: cpu, rss: rss)
    }
    processBaseline = next
    processTimestamp = now
    return result.sorted { ($0.cpu ?? -1, $0.rss) > ($1.cpu ?? -1, $1.rss) }
  }
  private func displayName(path: String, executable: String) -> String {
    if let name = processNames[path] { return name }
    let systemNames = [
      "WindowServer": "Графическая подсистема macOS", "kernel_task": "Ядро macOS",
      "launchd": "Запуск системных служб", "mds": "Индексация Spotlight",
      "mdworker_shared": "Индексация файлов Spotlight",
      "coreaudiod": "Служба звука", "cloudd": "Синхронизация iCloud", "bird": "iCloud Drive",
    ]
    var name = systemNames[executable] ?? executable
    if let range = path.range(of: ".app/Contents/", options: .backwards) {
      let appURL = URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
      let bundle = Bundle(url: appURL)
      name =
        bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        ?? appURL.deletingPathExtension().lastPathComponent
    }
    if processNames.count >= 4096 { processNames.removeAll(keepingCapacity: true) }
    processNames[path] = name
    return name
  }
  func record(_ key: String, _ v: Double, _ s: inout Sample) {
    guard v.isFinite, v > 0, v < 150 else { return }
    var t = temperatures[key] ?? Temp(id: key, now: v, peak: v, sum: 0, count: 0)
    t.now = v
    t.peak = max(t.peak, v)
    t.sum += v
    t.count += 1
    temperatures[key] = t
    s.temps.append(t)
  }
}
@MainActor final class StateModel: ObservableObject {
  @Published var mac = Machine()
  @Published var sample = Sample()
  @Published var history = [[Double?]]()
  @Published var loaded = false
  private let queue = DispatchQueue(label: "MMM.telemetry", qos: .utility), reader = Collector()
  private var timer: Timer?, busy = false
  func start() {
    guard timer == nil else { return }
    queue.async {
      var info = Machine()
      info.detect()
      let machine = info
      DispatchQueue.main.async {
        self.mac = machine
        self.loaded = true
      }
    }
    tick()
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
      Task { @MainActor in self.tick() }
    }
  }
  func tick() {
    guard !busy else { return }
    busy = true
    let collector = reader
    queue.async {
      let s = collector.sample()
      DispatchQueue.main.async {
        self.sample = s
        self.history.append([s.cpu, s.gpu, s.used.map { $0 / self.mac.ram * 100 }, s.read, s.write])
        if self.history.count > 90 { self.history.removeFirst() }
        self.busy = false
      }
    }
  }
}
